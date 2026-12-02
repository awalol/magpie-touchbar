import AppKit
import MagpieStatus

enum Configuration {
    static var directory: URL {
        if let root = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"], !root.isEmpty {
            return URL(fileURLWithPath: root, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
    }

    static var optionsURL: URL { directory.appendingPathComponent("magpie-touchbar/config.json") }

    static func loadOptions() throws -> Options {
        do {
            return try JSONDecoder().decode(Options.self, from: Data(contentsOf: optionsURL))
        } catch CocoaError.fileReadNoSuchFile {
            return Options()
        }
    }
}

@main
struct Entry {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        var options: Options
        do {
            options = try Configuration.loadOptions()
        } catch {
            fputs("无法读取配置 \(Configuration.optionsURL.path)：\(error.localizedDescription)\n", stderr)
            exit(1)
        }
        if args.contains("--preview") { options.preview = true }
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
        let controller = AppController(options: options, demo: args.contains("--demo"), snapshot: snapshot,
                                       previewContentWidth: previewWidth)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }

    @MainActor
    private static func runStatusOutput(options: Options, once: Bool) {
        let client = GatewayClient()
        var store = TraceStore()
        var expiration: DispatchWorkItem?
        func emit(_ value: [String: Any]) {
            if let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
               let line = String(data: data, encoding: .utf8) {
                print(line)
                fflush(stdout)
            }
        }
        func publish() {
            expiration?.cancel()
            expiration = nil
            guard let pid = store.pid else { return }
            let now = Date().addingTimeInterval(store.clockOffset)
            let sessions = store.sessions(options: options, now: now)
            emit([
                "connected": true, "seq": store.sequence, "pid": pid,
                "active": sessions.filter { !$0.done }.count,
                "sessions": sessions.map { route -> [String: Any] in
                    ["id": route.id, "agent": route.agent,
                     "provider": route.providerLabel, "model": route.modelLabel,
                     "done": route.done, "quiet": route.quiet(now: now, options: options),
                     "status": route.statusLine(now: now)]
                }
            ])
            if once { exit(0) }
            if let next = sessions.compactMap(\.displayUntil).min() {
                let work = DispatchWorkItem { publish() }
                expiration = work
                DispatchQueue.main.asyncAfter(deadline: .now() + next.timeIntervalSince(now), execute: work)
            }
        }
        client.onTrace = { trace, changed in
            if changed { store.reset() }
            store.apply(trace)
            publish()
        }
        client.onError = { message in
            expiration?.cancel()
            expiration = nil
            emit(["connected": false, "error": message])
            if once { exit(1) }
        }
        client.start(options: options)
        RunLoop.main.run()
        withExtendedLifetime(client) {}
    }
}
