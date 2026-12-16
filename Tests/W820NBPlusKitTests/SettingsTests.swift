import Testing
@testable import W820NBPlusKit

struct SettingsTests {
    @Test func decodesNoiseState() {
        #expect(NoiseState(payload: [0x01, 0x06]) == NoiseState(mode: .off, ambientLevel: 0))
        #expect(NoiseState(payload: [0x03, 0x08]) == NoiseState(mode: .ambientSound, ambientLevel: 2))
        #expect(NoiseState(payload: [0x03, 0x03]) == NoiseState(mode: .ambientSound, ambientLevel: -3))
    }

    @Test func rejectsMalformedNoiseState() {
        #expect(NoiseState(payload: [0x01]) == nil)
        #expect(NoiseState(payload: [0x07, 0x06]) == nil)
    }

    @Test func mapsAmbientLevelToRawValue() {
        #expect(NoiseState.rawAmbientLevel(-3) == 3)
        #expect(NoiseState.rawAmbientLevel(3) == 9)
    }

    @Test func buttonModeBitsFollowNoiseModeOrder() {
        #expect(ButtonModes(.off).rawValue == 0x01)
        #expect(ButtonModes(.noiseCancellation).rawValue == 0x02)
        #expect(ButtonModes(.ambientSound).rawValue == 0x04)
        #expect(ButtonModes(rawValue: 0x06).modes == [.noiseCancellation, .ambientSound])
    }

    @Test(arguments: [(UInt8(0x03), true), (0x05, true), (0x06, true), (0x07, true), (0x01, false), (0x00, false), (0x0F, false)])
    func requiresAtLeastTwoKnownModes(raw: UInt8, valid: Bool) {
        #expect(ButtonModes(rawValue: raw).isValid == valid)
    }
}
