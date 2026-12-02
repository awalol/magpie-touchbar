import AppKit
import MagpieStatus

@main
struct Entry {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        var options = Options()
        options.preview = args.contains("--preview")
        if let position = args.firstIndex(of: "--gateway"), args.indices.contains(position + 1) {
            options.gatewayURL = args[position + 1]
        }
        let snapshot = args.firstIndex(of: "--snapshot").flatMap {
            args.indices.contains($0 + 1) ? args[$0 + 1] : nil
        }
        let previewWidth = args.firstIndex(of: "--preview-width").flatMap {
            args.indices.contains($0 + 1) ? Double(args[$0 + 1]) : nil
        }.map { $0.isFinite ? min(1200, max(320, $0)) : 685 } ?? 685
        if args.contains("--check") || args.contains("--watch") {
            runStatusOutput(options: options, once: args.contains("--check"))
            return
        }
        let app = NSApplication.shared
        let controller = AppController(options: options, managed: args.contains("--managed"),
                                       demo: args.contains("--demo"), snapshot: snapshot,
                                       previewContentWidth: previewWidth)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }

    @MainActor
    private static func runStatusOutput(options: Options, once: Bool) {
        let client = GatewayClient()
        var store = TraceStore()
        func emit(_ value: [String: Any]) {
            if let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
               let line = String(data: data, encoding: .utf8) {
                print(line)
                fflush(stdout)
            }
        }
        client.onTrace = { trace, changed in
            if changed { store.reset() }
            store.apply(trace)
            let now = Date().addingTimeInterval(store.clockOffset)
            let sessions = store.sessions(options: options)
            emit([
                "connected": true, "seq": store.sequence, "pid": trace.pid,
                "active": sessions.filter { !$0.done }.count,
                "sessions": sessions.map { route -> [String: Any] in
                    ["id": route.id, "agent": route.agent,
                     "provider": route.providerLabel, "model": route.modelLabel,
                     "done": route.done, "quiet": route.quiet(now: now, options: options),
                     "status": route.statusLine(now: now)]
                }
            ])
            if once { exit(0) }
        }
        client.onError = { message in
            emit(["connected": false, "error": message])
            if once { exit(1) }
        }
        client.start(options: options)
        RunLoop.main.run()
        withExtendedLifetime(client) {}
    }
}
