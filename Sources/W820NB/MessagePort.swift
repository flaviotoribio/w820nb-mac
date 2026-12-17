import Foundation

/// Named local Mach port for one-way messages between the CLI and the menu bar app
@MainActor
final class MessagePort {
    private let handler: @MainActor (Data) -> Void
    private var port: CFMessagePort?

    /// Nil when another process already uses the name
    init?(name: String, handler: @escaping @MainActor (Data) -> Void) {
        self.handler = handler
        var context = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: CFMessagePortCallBack = { _, _, data, info in
            guard let info, let data else { return nil }
            let port = Unmanaged<MessagePort>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { port.handler(data as Data) }
            return nil
        }
        guard let port = CFMessagePortCreateLocal(nil, name as CFString, callback, &context, nil) else { return nil }
        self.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMessagePortCreateRunLoopSource(nil, port, 0), .commonModes)
    }

    /// False when nobody listens on the name
    static func send(_ data: Data, to name: String) -> Bool {
        guard let remote = CFMessagePortCreateRemote(nil, name as CFString) else { return false }
        defer { CFMessagePortInvalidate(remote) }
        return CFMessagePortSendRequest(remote, 0, data as CFData, 2, 0, nil, nil) == kCFMessagePortSuccess
    }
}
