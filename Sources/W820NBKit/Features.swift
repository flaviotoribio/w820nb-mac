/// What the headset reports it supports in its D8 reply, decoded like Edifier Connect's D8Bean
public struct Features: Equatable, Sendable {
    public var noiseModes: [NoiseMode] = []
    public var ambientLevel = false
    public var battery = false
    public var name = false
    /// Max name length in UTF-8 bytes, nil when renaming is not supported
    public var maxNameLength: Int?
    public var mac = false
    public var firmware = false
    /// Minutes offered by Edifier Connect, empty when the timer is not supported
    public var shutdownTimerPresets: [Int] = []
    public var eq = false
    public var modeButton = false
    public var promptVolume = false
    public var gameMode = false

    public init() {}

    public init(payload: [UInt8]) {
        func byte(_ index: Int) -> UInt8 { index < payload.count ? payload[index] : 0 }

        switch byte(0) & 0x0F {
        case 1: noiseModes = [.noiseCancellation, .ambientSound]
        case 3: (noiseModes, ambientLevel) = ([.noiseCancellation, .ambientSound], true)
        case 12, 13: (noiseModes, ambientLevel) = (NoiseMode.allCases, true)
        default: break
        }
        battery = byte(1) != 0
        name = byte(2) == 1
        maxNameLength = [1: 24, 2: 30, 3: 29, 4: 35, 5: 30, 6: 24][byte(3)]
        mac = byte(4) == 1
        firmware = byte(5) == 1
        shutdownTimerPresets = [1: [10, 20, 30, 60, 90], 2: [5, 15, 30, 60, 180]][byte(9)] ?? []
        eq = byte(13) == 1
        modeButton = byte(16) == 0x0F
        promptVolume = byte(17) & (1 << 4) != 0
        gameMode = byte(17) & (1 << 6) != 0
    }

    /// Used when the headset does not answer D8, matches the W820NB Plus
    public static let fallback = Features(payload: [0x0C, 1, 1, 2, 1, 1, 1, 1, 0, 2, 1, 1, 0, 1, 0, 0, 0x0F, 0x70])
}
