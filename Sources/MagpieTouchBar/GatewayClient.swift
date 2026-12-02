import Foundation
import MagpieStatus

enum GatewayError: LocalizedError {
    case invalidAddress
    case http(Int)
    var errorDescription: String? {
        switch self {
        case .invalidAddress: return "网关地址须为本机 HTTP 地址"
        case .http(let status):
            if status == 404 { return "Magpie 版本尚未提供路由状态接口" }
            if status == 403 { return "Magpie 拒绝读取本机路由状态" }
            return "网关返回 HTTP \(status)"
        }
    }
}

enum GatewayAddress {
    static func resolve(options: Options) throws -> URL {
        let env = ProcessInfo.processInfo.environment
        let configured = options.gatewayURL.flatMap { $0 == "auto" || $0.isEmpty ? nil : $0 }
        let root = env["XDG_CONFIG_HOME"]
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config").path
        var address = env["MAGPIE_ADDR"] ?? "127.0.0.1:3425"
        if configured == nil, env["MAGPIE_ADDR"] == nil,
           let data = try? Data(contentsOf: URL(fileURLWithPath: root).appendingPathComponent("magpie/gateway.json")),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let addr = object["addr"] as? String {
            address = addr
        }
        if configured == nil {
            if address.hasPrefix("0.0.0.0:") { address = "127.0.0.1:" + address.dropFirst("0.0.0.0:".count) }
            if address.hasPrefix(":") { address = "127.0.0.1" + address }
            if address.hasPrefix("[::]:") { address = "[::1]:" + address.dropFirst("[::]:".count) }
        }
        guard let url = URL(string: configured ?? "http://\(address)"),
              url.scheme == "http", let host = url.host,
              ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host),
              url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/" else { throw GatewayError.invalidAddress }
        return url
    }
}

// Refuse redirects so a local address cannot forward route data to another host.
final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class GatewayClient {
    var onTrace: ((Trace, Bool) -> Void)?
    var onError: ((String) -> Void)?
    private var work: Task<Void, Never>?
    private let redirectDelegate = NoRedirects()
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 32
        config.timeoutIntervalForResource = 35
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config, delegate: redirectDelegate, delegateQueue: nil)
    }()

    func start(options: Options) {
        work?.cancel()
        work = Task { [weak self] in
            guard let self else { return }
            var sequence: Int64 = 0
            var previousURL: URL?
            var previousOwner: String?
            var failures = 0
            while !Task.isCancelled {
                do {
                    let base = try GatewayAddress.resolve(options: options)
                    let changed = previousURL != base
                    if changed { sequence = 0; previousURL = base }
                    var components = URLComponents(url: base.appendingPathComponent("v1/magpie/trace"),
                                                   resolvingAgainstBaseURL: false)!
                    components.queryItems = [URLQueryItem(name: "after", value: "\(sequence)")]
                    if sequence > 0 { components.queryItems?.append(URLQueryItem(name: "wait", value: "1")) }
                    let (data, response) = try await session.data(from: components.url!)
                    try Task.checkCancellation()
                    guard let http = response as? HTTPURLResponse else { throw TraceError.invalidResponse }
                    guard http.statusCode == 200 else { throw GatewayError.http(http.statusCode) }
                    let trace = try Trace.decode(data)
                    let owner = "\(trace.pid):\(trace.serves ?? "")"
                    if sequence > 0, let previousOwner, previousOwner != owner {
                        // A new owner may have already advanced beyond our old
                        // cursor. Re-read all its rows rather than a partial delta.
                        sequence = 0
                        self.onError?("网关已重启，正在同步会话…")
                        continue
                    }
                    previousOwner = owner
                    onTrace?(trace, changed)
                    sequence = trace.seq
                    failures = 0
                    // Some versions answer immediately with seq=0 when idle.
                    try await Task.sleep(nanoseconds: 250_000_000)
                } catch {
                    if Task.isCancelled { return }
                    failures += 1
                    onError?((error as? GatewayError)?.errorDescription ?? "无法连接 Magpie，正在重连…")
                    // Retry a full snapshot after reconnecting, including when
                    // the owner restarts with a sequence larger than the old one.
                    sequence = 0
                    let seconds = min(5, failures)
                    try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
                }
            }
        }
    }

    func stop() {
        work?.cancel()
        work = nil
        session.invalidateAndCancel()
    }
}
