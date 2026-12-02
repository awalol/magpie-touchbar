import Foundation
import XCTest
@testable import MagpieStatus

final class StatusTests: XCTestCase {
    private let epoch: Int64 = 1_796_198_400_000
    private var now: Date { Date(timeIntervalSince1970: Double(epoch) / 1000) }

    private func route(_ extra: [String: Any] = [:]) throws -> Route {
        var fields: [String: Any] = [
            "id": 1, "seq": 1, "time": "2026-12-02T02:00:00Z", "agent": "codex",
            "model": "botcf/gpt-6.2-sol", "provider": "botcf", "done": false, "session": "a"
        ]
        fields.merge(extra) { _, new in new }
        return try JSONDecoder().decode(Route.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    private func trace(seq: Int = 1, pid: Int = 10, serves: String = "owner",
                       routes: [Route], ids: [Int64]) throws -> Trace {
        // Preserve the gateway's real JSON shape, including omitted fields.
        let rows = routes.map { r -> [String: Any] in
            var row: [String: Any] = [
                "id": r.id, "seq": r.seq, "time": r.time, "agent": r.agent,
                "model": r.model, "provider": r.provider, "done": r.done
            ]
            row["session"] = r.session
            row["kind"] = r.kind
            row["bytes"] = r.bytes
            return row
        }
        let object: [String: Any] = [
            "object": "trace", "seq": seq, "pid": pid, "serves": serves,
            "now": "2026-12-02T02:00:00Z", "routes": rows, "ids": ids
        ]
        return try Trace.decode(JSONSerialization.data(withJSONObject: object))
    }

    func testScreenshotStatusAndUnits() throws {
        let r = try route(["bytes": 373453, "estTok": 2700, "contentAt": epoch - 1000])
        XCTAssertEqual(r.statusLine(now: now), "回答中… · 364.7 KiB · ≈ 2.7k token · 1 秒前")
        XCTAssertEqual(StatusFormat.bytes(1_048_576), "1.0 MiB")
        XCTAssertEqual(StatusFormat.bytes(1023), "1023 B")
        XCTAssertEqual(StatusFormat.tokens(1_200_000), "1.2M")
    }

    func testQuietReplyIsStillAnswering() throws {
        let r = try route(["bytes": 10, "contentAt": epoch - 16000])
        XCTAssertTrue(r.quiet(now: now, options: Options()))
        XCTAssertEqual(r.phaseLabel, "回答中…")
        XCTAssertFalse(try route(["done": true, "contentAt": epoch - 16000]).quiet(now: now, options: Options()))
        XCTAssertTrue(r.statusLine(now: now).contains("16 秒前"))
    }

    func testUnknownEstimateIsOmittedAndFutureContentClamped() throws {
        let r = try route(["bytes": 42, "contentAt": epoch + 1000])
        XCTAssertEqual(r.statusLine(now: now), "回答中… · 42 B · 1 秒前")
        XCTAssertFalse(r.statusLine(now: now).contains("≈"))
    }

    func testWaitingQueueMaskingFailureAndCancel() throws {
        XCTAssertEqual(try route(["tries": [["id": "seat", "done": false]]]).phaseLabel, "等待回答…")
        XCTAssertEqual(try route(["phase": "queue"]).phaseLabel, "排队中…")
        XCTAssertEqual(try route(["phase": "redact"]).phaseLabel, "隐私处理…")
        XCTAssertEqual(try route(["done": true, "status": 500]).phaseLabel, "回答失败")
        XCTAssertEqual(try route(["done": true, "status": 200, "error": "stream interrupted"]).phaseLabel, "回答失败")
        XCTAssertEqual(try route(["done": true, "canceled": true]).phaseLabel, "已取消")
        XCTAssertEqual(try route(["done": true, "out": 2700, "estTok": 1900]).statusLine(now: now), "已完成 · 2.7k token")
    }

    func testActualFallbackProviderAndModel() throws {
        let r = try route([
            "tries": [["id": "fallback", "model": "gpt-6.1-sol", "done": false]],
            "order": [
                ["id": "primary", "name": "botcf", "provider": "botcf"],
                ["id": "fallback", "name": "Backup", "provider": "backup"]
            ]
        ])
        XCTAssertEqual(r.providerLabel, "Backup")
        XCTAssertEqual(r.modelLabel, "gpt-6.1-sol")
    }

    func testDeltaMergeAndEvictedActiveRoutes() throws {
        var store = TraceStore()
        try store.apply(trace(routes: [route()], ids: [1]))
        try store.apply(trace(seq: 2, routes: [route(["id": 2, "session": "b"])], ids: [1, 2]))
        XCTAssertEqual(store.routes.count, 2)
        try store.apply(trace(seq: 3, routes: [], ids: [2]))
        XCTAssertNil(store.routes[1], "Evicted unfinished requests must not remain answering forever.")
    }

    func testOwnerRestartEvenWithHigherSequence() throws {
        var store = TraceStore()
        try store.apply(trace(seq: 2, routes: [route()], ids: [1]))
        try store.apply(trace(seq: 100, pid: 11, routes: [], ids: []))
        XCTAssertTrue(store.routes.isEmpty)
        try store.apply(trace(seq: 101, pid: 11, routes: [route()], ids: [1]))
        try store.apply(trace(seq: 102, pid: 11, serves: "new-owner", routes: [], ids: []))
        XCTAssertTrue(store.routes.isEmpty)
    }

    func testConcurrentSessionsAndNewerCompletedRequests() throws {
        var store = TraceStore()
        let rows = try [
            route(["id": 1, "session": "a", "done": false]),
            route(["id": 2, "session": "a", "done": true]),
            route(["id": 3, "session": "b", "done": false]),
            route(["id": 4, "session": "c", "done": true])
        ]
        try store.apply(trace(routes: rows, ids: [1, 2, 3, 4]))
        XCTAssertEqual(store.sessions(options: Options()).map(\.id), [3, 1, 4])
        XCTAssertNotEqual(try route(["client": "computer-a"]).sessionKey,
                          try route(["client": "computer-b"]).sessionKey)
    }

    func testAgentAndAuxiliaryFilters() throws {
        var store = TraceStore()
        let rows = try [route(), route(["id": 2, "kind": "title", "session": "title"]),
                        route(["id": 3, "agent": "claude", "session": "b"])]
        try store.apply(trace(routes: rows, ids: [1, 2, 3]))
        var options = Options()
        XCTAssertEqual(store.sessions(options: options).count, 2)
        options.agents = ["codex"]
        XCTAssertEqual(store.sessions(options: options).map(\.id), [1])
        options.showAuxiliary = true
        XCTAssertEqual(store.sessions(options: options).count, 2)
    }

    func testInvalidObjectRejected() throws {
        let data = Data(#"{"object":"models","seq":0,"pid":1,"now":"","routes":[]}"#.utf8)
        XCTAssertThrowsError(try Trace.decode(data))
    }
}
