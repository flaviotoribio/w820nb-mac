import Testing
@testable import W820NBKit

struct FeaturesTests {
    // Read from a W820NB Plus
    static let plusReport: [UInt8] = [0x0C, 1, 1, 2, 1, 1, 1, 1, 0, 2, 1, 1, 0, 1, 0, 0, 0x0F, 0x70, 0x04, 0x00, 0x04]
    // Read from a W820NB
    static let w820nbReport: [UInt8] = [0x03, 1, 1, 1, 1, 1, 1, 1, 0, 0, 1, 1, 0, 0, 0, 0, 0, 0x70]
    // Read from a W820NB Classic
    static let classicReport: [UInt8] = [0x03, 1, 1, 2, 1, 1, 1, 1, 0, 2, 1, 1, 0, 0, 0, 0, 0, 0x70]

    @Test func decodesPlusReport() {
        let features = Features(payload: Self.plusReport)
        #expect(features.noiseModes == NoiseMode.allCases)
        #expect(features.ambientLevel)
        #expect(features.maxNameLength == 30)
        #expect(features.shutdownTimerPresets == [5, 15, 30, 60, 180])
        #expect(features.eq && features.modeButton && features.promptVolume && features.gameMode)
        #expect(features.battery && features.name && features.mac && features.firmware)
        #expect(features == .fallback)
    }

    @Test func decodesW820NBReport() {
        let features = Features(payload: Self.w820nbReport)
        #expect(features.noiseModes == NoiseMode.allCases)
        #expect(features.ambientLevel)
        #expect(features.maxNameLength == 24)
        #expect(features.shutdownTimerPresets.isEmpty)
        #expect(!features.eq && !features.modeButton)
        #expect(features.promptVolume && features.gameMode)
    }

    @Test func decodesClassicReport() {
        let features = Features(payload: Self.classicReport)
        #expect(features.noiseModes == NoiseMode.allCases)
        #expect(features.ambientLevel)
        #expect(features.maxNameLength == 30)
        #expect(features.shutdownTimerPresets == [5, 15, 30, 60, 180])
        #expect(!features.eq && !features.modeButton)
        #expect(features.promptVolume && features.gameMode)
    }

    @Test func treatsMissingBytesAsUnsupported() {
        #expect(Features(payload: []) == Features())
    }

    @Test func findsModelByService() {
        #expect(HeadsetModel.withService("4809a501-1a48-11e9-ab14-d663bd873d93")?.name == "W820NB Plus")
        #expect(HeadsetModel.withService("48093801-1A48-11E9-AB14-D663BD873D93")?.name == "W820NB")
        #expect(HeadsetModel.withService("48094E01-1A48-11E9-AB14-D663BD873D93") == nil)
    }
}
