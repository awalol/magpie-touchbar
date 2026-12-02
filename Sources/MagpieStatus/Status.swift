import Foundation

private func traceDate(_ value: String) -> Date? {
    (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
        ?? (try? Date.ISO8601FormatStyle().parse(value))
}

public struct Options: Codable, Sendable {
    public var gatewayURL: String?
    public var agents: [String]?
    public var showAuxiliary: Bool?
    public var quietAfterSeconds: Double?
    public var autoShow: Bool?
    public var preview: Bool?

    public init() {}

    public var quietSeconds: Double {
        let seconds = quietAfterSeconds ?? 15
        return seconds.isFinite ? max(1, seconds) : 15
    }

    public func accepts(_ route: Route) -> Bool {
        if let agents, !agents.isEmpty, !agents.contains(route.agent) { return false }
        if showAuxiliary != true,
           ["title", "classifier", "classify", "auxiliary", "warmup", "probe"].contains(route.kind ?? "") {
            return false
        }
        return true
    }
}

public struct RouteTry: Decodable, Sendable {
    public let id: String
    public let model: String?
    public let done: Bool?
    public let status: Int?
}

public struct RouteSeat: Decodable, Sendable {
    public let id: String
    public let provider: String?
    public let name: String?
    public let model: String?
}

public struct Route: Decodable, Sendable {
    public let id: Int64
    public let seq: Int64
    public let time: String
    public let agent: String
    public let model: String
    public let provider: String
    public let done: Bool
    public let ms: Int64?
    public let session: String?
    public let conv: String?
    public let client: String?
    public let callerKey: String?
    public let kind: String?
    public let phase: String?
    public let bytes: Int64?
    public let estTok: Int?
    public let contentAt: Int64?
    public let status: Int?
    public let error: String?
    public let canceled: Bool?
    public let out: Int?
    public let tokens: Int?
    public let tries: [RouteTry]?
    public let order: [RouteSeat]?

    public var displayUntil: Date? {
        guard done, let started = traceDate(time) else { return nil }
        // Match the linger time on Magpie's live routing stage.
        return started.addingTimeInterval(Double(ms ?? 0) / 1000 + 12)
    }

    public var sessionKey: String {
        // Include the caller and computer: equal session ids from different
        // clients do not belong to the same conversation.
        let identity = session.flatMap { $0.isEmpty ? nil : $0 }
            ?? conv.flatMap { $0.isEmpty ? nil : $0 }
            ?? "request:\(id)"
        return [agent, client ?? "", callerKey ?? "", identity]
            .map { "\($0.utf8.count):\($0)" }.joined()
    }

    public var routedSeat: RouteSeat? {
        guard let attempt = tries?.last else { return order?.first }
        return order?.first { $0.id == attempt.id }
    }

    public var providerLabel: String {
        let seat = routedSeat
        return seat?.name ?? seat?.provider ?? provider
    }

    public var modelLabel: String {
        let name = tries?.last?.model ?? routedSeat?.model ?? model
        let prefix = (routedSeat?.provider ?? provider) + "/"
        return name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : name
    }

    public func quiet(now: Date, options: Options) -> Bool {
        guard !done, let contentAt, contentAt > 0 else { return false }
        return now.timeIntervalSince1970 - Double(contentAt) / 1000 >= options.quietSeconds
    }

    public var phaseLabel: String {
        if canceled == true { return "已取消" }
        if done {
            if (status ?? 0) >= 400 || !(error ?? "").isEmpty { return "回答失败" }
            return "已完成"
        }
        if phase == "redact" { return "隐私处理…" }
        if phase == "queue" { return "排队中…" }
        if (bytes ?? 0) > 0 { return "回答中…" }
        if tries?.last?.done == false { return "等待回答…" }
        return "路由中…"
    }

    public func statusLine(now: Date) -> String {
        var parts = [phaseLabel]
        if (bytes ?? 0) > 0 { parts.append(StatusFormat.bytes(bytes ?? 0)) }
        if done {
            if let out, out > 0 { parts.append("\(StatusFormat.tokens(out)) token") }
            if (status ?? 0) >= 400 { parts.append("HTTP \(status ?? 0)") }
        } else if let estTok, estTok > 0 {
            parts.append("≈ \(StatusFormat.tokens(estTok)) token")
        }
        if !done, let contentAt, contentAt > 0 {
            parts.append(StatusFormat.ago(max(0, now.timeIntervalSince1970 - Double(contentAt) / 1000)))
        }
        return parts.joined(separator: " · ")
    }
}

public enum StatusFormat {
    public static func bytes(_ count: Int64) -> String {
        let n = max(0, count)
        if n >= 1_048_576 { return String(format: "%.1f MiB", Double(n) / 1_048_576) }
        if n >= 1024 { return String(format: "%.1f KiB", Double(n) / 1024) }
        return "\(n) B"
    }

    public static func tokens(_ count: Int) -> String {
        let n = max(0, count)
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
        if n >= 1000 { return String(format: "%.1fk", Double(n) / 1000) }
        return "\(n)"
    }

    public static func ago(_ seconds: Double) -> String {
        let n = max(1, Int(seconds.rounded()))
        if n < 60 { return "\(n) 秒前" }
        let m = Int((Double(n) / 60).rounded())
        if m < 60 { return "\(m) 分钟前" }
        let h = n / 3600
        if h < 48 { return "\(max(1, h)) 小时前" }
        return "\(Int((Double(n) / 86400).rounded())) 天前"
    }
}

public struct Trace: Decodable, Sendable {
    public let object: String
    public let seq: Int64
    public let pid: Int
    public let serves: String?
    public let now: String
    public let routes: [Route]
    public let ids: [Int64]?

    public static func decode(_ data: Data) throws -> Trace {
        let trace = try JSONDecoder().decode(Trace.self, from: data)
        guard trace.object == "trace" else { throw TraceError.invalidResponse }
        return trace
    }
}

public enum TraceError: Error { case invalidResponse }

public struct TraceStore: Sendable {
    public private(set) var routes: [Int64: Route] = [:]
    public private(set) var sequence: Int64 = 0
    public private(set) var pid: Int?
    public private(set) var serves: String?
    public private(set) var clockOffset: TimeInterval = 0

    public init() {}

    public mutating func reset() { self = TraceStore() }

    public mutating func apply(_ trace: Trace, receivedAt: Date = Date()) {
        if trace.seq < sequence || pid != trace.pid || serves != trace.serves {
            routes.removeAll()
        }
        pid = trace.pid
        serves = trace.serves
        sequence = trace.seq
        if let date = traceDate(trace.now) {
            clockOffset = date.timeIntervalSince(receivedAt)
        }
        for route in trace.routes { routes[route.id] = route }
        if let ids = trace.ids {
            let retained = Set(ids)
            routes = routes.filter { retained.contains($0.key) }
        }
    }

    public func sessions(options: Options, now: Date, pinnedSession: String? = nil) -> [Route] {
        var grouped: [String: Route] = [:]
        for route in routes.values where options.accepts(route) {
            let key = route.sessionKey
            if let previous = grouped[key] {
                // A completed helper request must not hide an answering one.
                if previous.done != route.done {
                    if !route.done { grouped[key] = route }
                } else if newer(route, than: previous) { grouped[key] = route }
            } else { grouped[key] = route }
        }
        return grouped.compactMap { key, route -> Route? in
            if !route.done || key == pinnedSession { return route }
            guard let end = route.displayUntil, end > now else { return nil }
            return route
        }.sorted {
            if $0.done != $1.done { return !$0.done }
            return newer($0, than: $1)
        }
    }

    private func newer(_ a: Route, than b: Route) -> Bool {
        // Gateway route ids increase within an owner. RFC3339Nano strings
        // cannot be sorted lexically when fractional precision varies.
        return a.id > b.id
    }
}
