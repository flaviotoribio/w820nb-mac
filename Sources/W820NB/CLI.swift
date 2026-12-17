import AppKit
import W820NBKit

/// Run through `open --args` so the app bundle's Bluetooth permission applies.
/// When the menu bar app is open, commands run through its connection
@MainActor
enum CLI {
    typealias Action = (W820NBHeadset, HeadsetModel?) async throws -> String

    struct Request: Codable {
        let arguments: [String]
        let replyPort: String
    }

    struct Reply: Codable {
        let output: String
        let code: Int32
    }

    static let usage = """
        usage: W820NB <command>
          status                  includes the name, firmware and MAC address
          version
          name <new name>         the headphones restart to apply it
          timer off|<1..180>      auto shutdown in minutes
          noise off|anc|ambient
          ambient <-3..3>
          button all|<modes>      modes: comma-separated off,anc,ambient (at least two)
          eq classic|pop|classical|rock
          game on|off
          prompt <0..15>
        """

    private static let connectTimeout: Duration = .seconds(25)
    private static let replyTimeout: Duration = .seconds(60)
    private static var portName: String? { Bundle.main.bundleIdentifier.map { "\($0).cli" } }
    private static let noiseModeNames: [String: NoiseMode] = [
        "off": .off, "anc": .noiseCancellation, "ambient": .ambientSound,
    ]

    enum Failure: Error, CustomStringConvertible {
        case unsupported

        var description: String { "not supported by these headphones" }
    }

    static func run(_ arguments: [String]) -> Never {
        if arguments == ["version"] { exit(message: Version.current, code: 0) }
        guard parse(arguments) != nil else { exit(message: usage, code: 64) }
        forwardToMenuBarApp(arguments)
        // An older menu bar app without the port would leave this one without replies
        if isMenuBarAppRunning {
            exit(message: "error: quit the W820NB Settings menu bar app first", code: 4)
        }

        let link = W820NBBluetoothLink()
        let headset = W820NBHeadset(transport: link)
        headset.identify(link)
        Task {
            try? await Task.sleep(for: connectTimeout)
            exit(message: "error: headphones not found (are they connected to this Mac for audio?)", code: 2)
        }
        link.onStateChange = { state in
            switch state {
            case .ready:
                Task {
                    let reply = await respond(to: arguments, link: link, headset: headset)
                    exit(message: reply.output, code: reply.code)
                }
            case .bluetoothOff: exit(message: "error: Bluetooth is off", code: 3)
            case .unauthorized: exit(message: "error: Bluetooth access denied", code: 3)
            default: break
            }
        }
        link.start()
        RunLoop.main.run()
        exit(message: "", code: 1)
    }

    /// Menu bar app side, runs CLI commands on its own connection
    static func serve(link: W820NBBluetoothLink, headset: W820NBHeadset, onChange: @escaping () -> Void) -> MessagePort? {
        guard let portName else { return nil }
        return MessagePort(name: portName) { data in
            guard let request = try? JSONDecoder().decode(Request.self, from: data) else { return }
            Task {
                let reply = await respond(to: request.arguments, link: link, headset: headset)
                if let data = try? JSONEncoder().encode(reply) { _ = MessagePort.send(data, to: request.replyPort) }
                onChange()
            }
        }
    }

    /// Returns only when no menu bar app is listening
    private static func forwardToMenuBarApp(_ arguments: [String]) {
        guard let portName else { return }
        let replyName = "\(portName).\(ProcessInfo.processInfo.processIdentifier)"
        let replyPort = MessagePort(name: replyName) { data in
            guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return }
            exit(message: reply.output, code: reply.code)
        }
        guard replyPort != nil, let request = try? JSONEncoder().encode(Request(arguments: arguments, replyPort: replyName)),
              MessagePort.send(request, to: portName) else { return }
        Task {
            try? await Task.sleep(for: replyTimeout)
            exit(message: "error: the menu bar app did not answer", code: 1)
        }
        withExtendedLifetime(replyPort) { RunLoop.main.run() }
    }

    private static func respond(to arguments: [String], link: W820NBBluetoothLink, headset: W820NBHeadset) async -> Reply {
        guard let action = parse(arguments) else { return Reply(output: usage, code: 64) }
        guard link.state == .ready else { return Reply(output: "error: headphones not connected", code: 2) }
        do {
            return Reply(output: try await action(headset, link.model), code: 0)
        } catch {
            return Reply(output: "error: \(error)", code: 1)
        }
    }

    static func parse(_ arguments: [String]) -> Action? {
        guard let command = arguments.first else { return nil }
        let value = arguments.dropFirst().first
        switch (command, value) {
        case ("status", nil):
            return { headset, model in try await describe(headset, model: model) }
        case ("name", _?):
            let name = arguments.dropFirst().joined(separator: " ")
            return { headset, _ in
                guard let maxLength = try await headset.features().maxNameLength else { throw Failure.unsupported }
                try await headset.rename(name, maxLength: maxLength)
                return "name: \(name) (the headphones restart now)"
            }
        case ("timer", let minutes?):
            guard let minutes = minutes == "off" ? 0 : Int(minutes),
                  minutes == 0 || ShutdownTimer.range.contains(minutes) else { return nil }
            return require({ !$0.shutdownTimerPresets.isEmpty }) {
                try await $0.setShutdownTimer(minutes: minutes)
                return "auto shutdown: \(minutes == 0 ? "off" : "\(minutes) minutes")"
            }
        case ("noise", let name?):
            guard let mode = noiseModeNames[name] else { return nil }
            return require({ $0.noiseModes.contains(mode) }) { "noise: \(try await $0.setNoiseMode(mode).mode.title)" }
        case ("ambient", let level?):
            guard let level = Int(level), NoiseState.ambientLevels.contains(level) else { return nil }
            return require(\.ambientLevel) { "ambient level: \(try await $0.setAmbientLevel(level).ambientLevel)" }
        case ("button", let list?):
            guard let modes = parseButtonModes(list), modes.isValid else { return nil }
            return require(\.modeButton) { headset in
                try await headset.setButtonModes(modes)
                return "mode button: \(titles(try await headset.buttonModes()))"
            }
        case ("eq", let name?):
            guard let preset = EQPreset.allCases.first(where: { $0.title.lowercased() == name }) else { return nil }
            return require(\.eq) { try await $0.setEQPreset(preset); return "eq: \(preset.title)" }
        case ("game", let toggle?) where toggle == "on" || toggle == "off":
            return require(\.gameMode) { try await $0.setGameMode(toggle == "on"); return "game mode: \(toggle)" }
        case ("prompt", let volume?):
            guard let volume = Int(volume), PromptVolume.range.contains(volume) else { return nil }
            return require(\.promptVolume) { try await $0.setPromptVolume(volume); return "prompt volume: \(volume)" }
        default:
            return nil
        }
    }

    private static func require(_ feature: KeyPath<Features, Bool>,
                                _ action: @escaping (W820NBHeadset) async throws -> String) -> Action {
        require({ $0[keyPath: feature] }, action)
    }

    private static func require(_ supported: @escaping (Features) -> Bool,
                                _ action: @escaping (W820NBHeadset) async throws -> String) -> Action {
        { headset, _ in
            guard supported(try await headset.features()) else { throw Failure.unsupported }
            return try await action(headset)
        }
    }

    private static var isMenuBarAppRunning: Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    }

    static func parseButtonModes(_ list: String) -> ButtonModes? {
        if list == "all" { return .all }
        var modes: ButtonModes = []
        for name in list.split(separator: ",") {
            guard let mode = noiseModeNames[String(name)] else { return nil }
            modes.insert(ButtonModes(mode))
        }
        return modes
    }

    private static func describe(_ headset: W820NBHeadset, model: HeadsetModel?) async throws -> String {
        let status = try await headset.status()
        let features = status.features
        let firmware = features.firmware ? try await headset.firmwareVersion() : nil
        let mac = features.mac ? try await headset.macAddress() : nil
        let timer = status.shutdownTimer.map { $0 == 0 ? "off" : "\($0) minutes" }
        let lines: [(String, String?)] = [
            ("model", model?.name),
            ("name", status.name),
            ("firmware", firmware),
            ("mac", mac),
            ("battery", status.batteryPercent.map { "\($0)%" }),
            ("noise", status.noise?.mode.title),
            ("ambient level", features.ambientLevel ? status.noise.map { "\($0.ambientLevel)" } : nil),
            ("mode button", status.buttonModes.map(titles)),
            ("eq", status.eqPreset?.title),
            ("game mode", status.gameMode.map { $0 ? "on" : "off" }),
            ("prompt volume", status.promptVolume.map(String.init)),
            ("auto shutdown", timer),
        ]
        return lines.map { label, value in
            "\("\(label):".padding(toLength: 15, withPad: " ", startingAt: 0))\(value ?? "not supported")"
        }.joined(separator: "\n")
    }

    private static func titles(_ modes: ButtonModes) -> String {
        modes.modes.map(\.title).joined(separator: " + ")
    }

    private static func exit(message: String, code: Int32) -> Never {
        print(message)
        fflush(stdout)
        Foundation.exit(code)
    }
}
