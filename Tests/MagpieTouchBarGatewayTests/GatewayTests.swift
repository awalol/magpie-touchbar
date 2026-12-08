import Foundation
import Network
import XCTest

final class GatewayTests: XCTestCase {
    private var configRoot: URL!

    override func setUpWithError() throws {
        configRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: configRoot, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: configRoot)
    }

    func testWatchMergesDeltasExpiresCompletedSessionsAndResyncsAfterRestart() async throws {
        let nextGatewayRoutes = [route(40, sequence: 1), route(50, sequence: 100)]
        // The listener handles requests serially on its own queue.
        var restarted = false
        let server = try TestHTTPServer { request in
            XCTAssertEqual(request.path, "/v1/magpie/trace")
            let query = request.queryItems ?? []
            let after = query.first { $0.name == "after" }?.value
            XCTAssertEqual(query.first { $0.name == "wait" }?.value, after == "0" ? nil : "1")
            let now = Date()
            switch after {
            case "0" where !restarted:
                return trace(50, routes: [route(1, sequence: 50)], ids: [1], now: now)
            case "50":
                var answering = route(1, sequence: 51)
                answering["bytes"] = 373453
                answering["estTok"] = 2700
                answering["contentAt"] = Int64(now.timeIntervalSince1970 * 1000)
                return trace(51, routes: [answering, route(2, sequence: 51)], ids: [1, 2], now: now)
            case "51":
                var completed = route(1, sequence: 52, time: now.addingTimeInterval(-70))
                completed["done"] = true
                completed["out"] = 2800
                completed["ms"] = 60_000
                return trace(52, routes: [completed], ids: [1], now: now)
            case "52":
                restarted = true
                // Keep the long poll open while the completed session expires locally.
                var response = trace(100, pid: 2, routes: [nextGatewayRoutes[1]], ids: [40, 50], now: now)
                response.delay = 3
                return response
            case "0", "100":
                return trace(100, pid: 2, routes: nextGatewayRoutes, ids: [40, 50], now: now)
            default:
                XCTFail("Unexpected gateway cursor: \(String(describing: after))")
                return .init(status: "400 Bad Request")
            }
        }
        defer { server.stop() }

        let client = try launch(["--watch", "--gateway", server.url])
        defer { client.stop() }

        let initial = try await client.read { $0.seq == 50 }
        XCTAssertEqual(initial.active, 1)
        let answering = try await client.read { $0.seq == 51 }
        XCTAssertEqual(answering.active, 2)
        XCTAssertTrue(try XCTUnwrap(answering.sessions?.first(where: { $0.id == 1 })?.status)
            .contains("回答中… · 364.7 KiB · ≈ 2.7k token"))
        let completed = try await client.read { $0.seq == 52 && $0.sessions?.isEmpty == false }
        XCTAssertEqual(completed.active, 0)
        XCTAssertEqual(completed.sessions?.map(\.status), ["已完成 · 2.8k token"])
        _ = try await client.read { $0.seq == 52 && $0.sessions?.isEmpty == true }
        let resynced = try await client.read { $0.pid == 2 }
        XCTAssertEqual(resynced.sessions?.map(\.id).sorted(), [40, 50])
    }

    func testCheckRejectsRedirectToAnotherServer() async throws {
        let destination = try TestHTTPServer { _ in
            XCTFail("The client followed an HTTP redirect")
            return .init()
        }
        defer { destination.stop() }
        let server = try TestHTTPServer { _ in
            .init(status: "302 Found", headers: ["Location: \(destination.url)/trace"])
        }
        defer { server.stop() }

        let client = try launch(["--check", "--gateway", server.url])
        defer { client.stop() }
        let result = try await client.read()
        XCTAssertFalse(result.connected)
        XCTAssertEqual(result.error, "网关返回 HTTP 302")
        let exitCode = try await client.exitCode()
        XCTAssertEqual(exitCode, 1)
    }

    func testCheckReadsConfigAndAllowsGatewayOverride() async throws {
        let server = try TestHTTPServer { _ in
            trace(2, routes: [route(1, sequence: 1), route(2, sequence: 2, agent: "claude")], ids: [1, 2])
        }
        defer { server.stop() }
        let directory = configRoot.appendingPathComponent("magpie-touchbar")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let config: [String: Any] = ["gatewayURL": server.url, "agents": ["codex"]]
        try JSONSerialization.data(withJSONObject: config).write(to: directory.appendingPathComponent("config.json"))

        let configured = try launch(["--check"])
        defer { configured.stop() }
        let output = try await configured.read()
        XCTAssertEqual(output.sessions?.map(\.agent), ["codex"])
        let configuredExit = try await configured.exitCode()
        XCTAssertEqual(configuredExit, 0)

        let overridden = try launch(["--check", "--gateway", "https://127.0.0.1"])
        defer { overridden.stop() }
        let failure = try await overridden.read()
        XCTAssertFalse(failure.connected)
        XCTAssertEqual(failure.error, "网关地址须为本机 HTTP 地址")
        let overriddenExit = try await overridden.exitCode()
        XCTAssertEqual(overriddenExit, 1)
    }

    private func launch(_ arguments: [String]) throws -> StatusProcess {
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let executable = products.appendingPathComponent("MagpieTouchBar")
        let output = configRoot.appendingPathComponent(UUID().uuidString)
        return try StatusProcess(executable: executable, arguments: arguments, configRoot: configRoot, output: output)
    }
}

private func route(_ id: Int, sequence: Int, time: Date = Date(), agent: String = "codex") -> [String: Any] {
    ["id": id, "seq": sequence, "time": time.ISO8601Format(), "agent": agent, "provider": "test",
     "model": "test", "session": "session-\(id)", "done": false]
}

private func trace(_ sequence: Int, pid: Int = 1, routes: [[String: Any]], ids: [Int], now: Date = Date())
    -> TestHTTPServer.Response {
    let payload: [String: Any] = ["object": "trace", "seq": sequence, "pid": pid, "now": now.ISO8601Format(),
                                  "routes": routes, "ids": ids]
    do {
        return .init(headers: ["Content-Type: application/json"], body: try JSONSerialization.data(withJSONObject: payload))
    } catch {
        XCTFail("Invalid trace fixture: \(error)")
        return .init(status: "500 Internal Server Error")
    }
}

private final class StatusProcess {
    struct Output: Decodable {
        struct Session: Decodable {
            let id: Int
            let agent: String
            let status: String
        }
        let connected: Bool
        let seq: Int?
        let pid: Int?
        let active: Int?
        let sessions: [Session]?
        let error: String?
    }

    private let process = Process()
    private let output: URL
    private var offset = 0

    init(executable: URL, arguments: [String], configRoot: URL, output: URL) throws {
        self.output = output
        try Data().write(to: output)
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        process.executableURL = executable
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["XDG_CONFIG_HOME"] = configRoot.path
        process.environment = environment
        process.standardOutput = handle
        try process.run()
    }

    func read(where matches: (Output) -> Bool = { _ in true }) async throws -> Output {
        let deadline = DispatchTime.now() + 5
        while DispatchTime.now() < deadline {
            let data = try Data(contentsOf: output)
            while let newline = data[offset...].firstIndex(of: 0x0A) {
                let entry = try JSONDecoder().decode(Output.self, from: data[offset..<newline])
                offset = newline + 1
                if matches(entry) { return entry }
            }
            if !process.isRunning && offset == data.count {
                // The child can exit between reading the file and checking its state.
                if try Data(contentsOf: output).count == offset { break }
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        throw TestError.missingOutput(try String(contentsOf: output, encoding: .utf8))
    }

    func exitCode() async throws -> Int32 {
        let deadline = DispatchTime.now() + 5
        while process.isRunning {
            guard DispatchTime.now() < deadline else { throw TestError.processDidNotExit }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return process.terminationStatus
    }

    func stop() {
        if process.isRunning { process.terminate() }
    }
}

private enum TestError: Error {
    case listenerDidNotStart
    case missingOutput(String)
    case processDidNotExit
}

private final class TestHTTPServer {
    struct Response {
        var status = "200 OK"
        var headers: [String] = []
        var body = Data()
        var delay: TimeInterval = 0
    }

    let url: String
    private let listener: NWListener

    init(respond: @escaping (URLComponents) -> Response) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "MagpieTouchBarTests.HTTP")
        let settled = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .cancelled: settled.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            Self.receive(connection, on: queue, respond: respond)
        }
        listener.start(queue: queue)
        guard settled.wait(timeout: .now() + 5) == .success, let port = listener.port else {
            listener.cancel()
            throw TestError.listenerDidNotStart
        }
        url = "http://127.0.0.1:\(port.rawValue)"
    }

    func stop() { listener.cancel() }

    private static func receive(_ connection: NWConnection, on queue: DispatchQueue, buffered: Data = Data(),
                                respond: @escaping (URLComponents) -> Response) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, complete, error in
            var request = buffered
            if let data { request.append(data) }
            guard let end = request.range(of: Data("\r\n\r\n".utf8)) else {
                if complete || error != nil {
                    connection.cancel()
                } else {
                    receive(connection, on: queue, buffered: request, respond: respond)
                }
                return
            }
            let header = String(decoding: request[..<end.lowerBound], as: UTF8.self)
            guard let target = header.split(separator: " ").dropFirst().first,
                  let components = URLComponents(string: String(target)) else {
                connection.cancel()
                return
            }
            let response = respond(components)
            let headers = ["HTTP/1.1 \(response.status)", "Connection: close", "Content-Length: \(response.body.count)"]
                + response.headers
            var bytes = Data((headers.joined(separator: "\r\n") + "\r\n\r\n").utf8)
            bytes.append(response.body)
            let payload = bytes
            queue.asyncAfter(deadline: .now() + response.delay) {
                connection.send(content: payload, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }
}
