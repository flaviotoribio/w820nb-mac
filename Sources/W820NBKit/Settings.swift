public enum NoiseMode: UInt8, CaseIterable, Sendable {
    case off = 1
    case noiseCancellation = 2
    case ambientSound = 3

    public var title: String {
        switch self {
        case .off: "Noise Cancellation Off"
        case .noiseCancellation: "Noise Cancellation"
        case .ambientSound: "Ambient Sound"
        }
    }
}

public struct NoiseState: Equatable, Sendable {
    public static let ambientLevels = -3...3
    private static let rawAmbientOffset = 6

    public let mode: NoiseMode
    public let ambientLevel: Int

    public init(mode: NoiseMode, ambientLevel: Int) {
        self.mode = mode
        self.ambientLevel = ambientLevel
    }

    init?(payload: [UInt8]) {
        guard payload.count >= 2, let mode = NoiseMode(rawValue: payload[0]) else { return nil }
        self.init(mode: mode, ambientLevel: Int(payload[1]) - Self.rawAmbientOffset)
    }

    static func rawAmbientLevel(_ level: Int) -> UInt8 { UInt8(level + rawAmbientOffset) }
}

/// Modes the physical button cycles through, bit order follows NoiseMode
public struct ButtonModes: OptionSet, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let off = ButtonModes(rawValue: 1 << 0)
    public static let noiseCancellation = ButtonModes(rawValue: 1 << 1)
    public static let ambientSound = ButtonModes(rawValue: 1 << 2)
    public static let all: ButtonModes = [.off, .noiseCancellation, .ambientSound]

    public init(_ mode: NoiseMode) {
        self.init(rawValue: 1 << (mode.rawValue - 1))
    }

    /// The headset requires at least two modes
    public var isValid: Bool { rawValue.nonzeroBitCount >= 2 && ButtonModes.all.isSuperset(of: self) }

    public var modes: [NoiseMode] { NoiseMode.allCases.filter { contains(ButtonModes($0)) } }
}

public enum EQPreset: UInt8, CaseIterable, Sendable {
    case classic = 0, pop, classical, rock

    public var title: String {
        switch self {
        case .classic: "Classic"
        case .pop: "Pop"
        case .classical: "Classical"
        case .rock: "Rock"
        }
    }
}

public enum PromptVolume {
    public static let range = 0...15
}

public enum ShutdownTimer {
    public static let range = 1...180
}

/// Nil fields are features the headset does not support
public struct HeadsetStatus: Equatable, Sendable {
    public var features: Features
    public var name: String?
    public var batteryPercent: Int?
    public var noise: NoiseState?
    public var buttonModes: ButtonModes?
    public var eqPreset: EQPreset?
    public var gameMode: Bool?
    public var promptVolume: Int?
    /// Minutes, 0 when off
    public var shutdownTimer: Int?

    public init(features: Features) {
        self.features = features
    }
}
