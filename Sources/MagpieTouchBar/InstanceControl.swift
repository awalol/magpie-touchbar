import Foundation
import CoreFoundation
import Darwin

// A local Mach message port lets a second --preview invocation open the
// existing process's window, without another gateway client or Touch Bar.
@MainActor
final class InstanceControl {
    private static var name: CFString { "com.magpie.touchbar.preview.\(getuid())" as CFString }
    private var port: CFMessagePort?
    private var source: CFRunLoopSource?
    private let onRequest: ([String: Any]) -> [String: Any]

    init(onRequest: @escaping ([String: Any]) -> [String: Any]) {
        self.onRequest = onRequest
    }

    func start() {
        var context = CFMessagePortContext(version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        port = CFMessagePortCreateLocal(nil, Self.name, { _, _, data, info in
            guard let data, let info else { return nil }
            let control = Unmanaged<InstanceControl>.fromOpaque(info).takeUnretainedValue()
            return MainActor.assumeIsolated {
                guard let request = try? JSONSerialization.jsonObject(with: data as Data) as? [String: Any],
                      let reply = try? JSONSerialization.data(withJSONObject: control.onRequest(request)) else {
                    return nil
                }
                return Unmanaged.passRetained(reply as CFData)
            }
        }, &context, nil)
        if let port {
            source = CFMessagePortCreateRunLoopSource(nil, port, 0)
            if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        }
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMessagePortInvalidate(port) }
        source = nil
        port = nil
    }

    static func openExistingPreview(snapshot: String?) -> Bool {
        guard let remote = CFMessagePortCreateRemote(nil, name) else { return false }
        var request: [String: Any] = ["preview": true]
        if let snapshot { request["snapshot"] = snapshot }
        guard let data = try? JSONSerialization.data(withJSONObject: request) else { return false }
        var response: Unmanaged<CFData>?
        let result = CFMessagePortSendRequest(remote, 1, data as CFData, 2, 3,
                                              CFRunLoopMode.defaultMode.rawValue, &response)
        guard result == kCFMessagePortSuccess, let data = response?.takeRetainedValue(),
              let reply = try? JSONSerialization.jsonObject(with: data as Data) as? [String: Any] else {
            return false
        }
        return reply["ok"] as? Bool == true && reply["previewVisible"] as? Bool == true
    }
}
