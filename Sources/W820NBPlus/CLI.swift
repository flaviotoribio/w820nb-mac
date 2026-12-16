import Foundation
import W820NBPlusKit

/// Run through `open --args` so the app bundle's Bluetooth permission applies
@MainActor
enum CLI {
    typealias Action = (W820NBPlusHeadset) async throws -> String

    static let usage = """
        usage: W820NBPlus <command>
          status
          version
          noise off|anc|ambient
          ambient <-3..3>
          button all|<modes>      modes: comma-separated off,anc,ambient (at least two)
          eq classic|pop|classical|rock
          game on|off
          prompt <0..15>
        """

    private static let connectTimeout: Duration = .seconds(25)
    private static let noiseModeNames: [String: NoiseMode] = [
        "off": .off, "anc": .noiseCancellation, "ambient": .ambientSound,
    ]

    static func run(_ arguments: [String]) -> Never {
        if arguments == ["version"] { exit(message: Version.current, code: 0) }
        guard let action = parse(arguments) else { exit(message: usage, code: 64) }

        let link = W820NBPlusBluetoothLink()
        let headset = W820NBPlusHeadset(transport: link)
        Task {
            try? await Task.sleep(for: connectTimeout)
            exit(message: "error: W820NB Plus not found (is it connected to this Mac for audio?)", code: 2)
        }
        link.onStateChange = { state in
            switch state {
            case .ready:
                Task {
                    do { exit(message: try await action(headset), code: 0) }
                    catch { exit(message: "error: \(error)", code: 1) }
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

    static func parse(_ arguments: [String]) -> Action? {
        guard let command = arguments.first else { return nil }
        let value = arguments.dropFirst().first
        switch (command, value) {
        case ("status", nil):
            return { describe(try await $0.status()) }
        case ("noise", let name?):
            guard let mode = noiseModeNames[name] else { return nil }
            return { "noise: \(try await $0.setNoiseMode(mode).mode.title)" }
        case ("ambient", let level?):
            guard let level = Int(level), NoiseState.ambientLevels.contains(level) else { return nil }
            return { "ambient level: \(try await $0.setAmbientLevel(level).ambientLevel)" }
        case ("button", let list?):
            guard let modes = parseButtonModes(list), modes.isValid else { return nil }
            return { headset in
                try await headset.setButtonModes(modes)
                return "mode button: \(titles(try await headset.buttonModes()))"
            }
        case ("eq", let name?):
            guard let preset = EQPreset.allCases.first(where: { $0.title.lowercased() == name }) else { return nil }
            return { try await $0.setEQPreset(preset); return "eq: \(preset.title)" }
        case ("game", let toggle?) where toggle == "on" || toggle == "off":
            return { try await $0.setGameMode(toggle == "on"); return "game mode: \(toggle)" }
        case ("prompt", let volume?):
            guard let volume = Int(volume), PromptVolume.range.contains(volume) else { return nil }
            return { try await $0.setPromptVolume(volume); return "prompt volume: \(volume)" }
        default:
            return nil
        }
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

    private static func describe(_ status: HeadsetStatus) -> String {
        """
        battery:       \(status.batteryPercent)%
        noise:         \(status.noise.mode.title)
        ambient level: \(status.noise.ambientLevel)
        mode button:   \(titles(status.buttonModes))
        eq:            \(status.eqPreset.title)
        game mode:     \(status.gameMode ? "on" : "off")
        prompt volume: \(status.promptVolume)
        """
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
