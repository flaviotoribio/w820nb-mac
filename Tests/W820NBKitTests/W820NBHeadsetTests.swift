import Foundation
import Testing
@testable import W820NBKit

@MainActor
private final class FakeTransport: PacketTransport {
    var onReceive: ((Data) -> Void)?
    var responder: (Packet) -> Packet? = { _ in nil }
    private(set) var sent: [Packet] = []

    func send(_ data: Data) {
        let bytes = [UInt8](data)
        let packet = Packet(command: bytes[2], payload: Array(bytes[3..<(bytes.count - 2)]))
        sent.append(packet)
        if let reply = responder(packet) { push(reply) }
    }

    func push(_ packet: Packet) {
        let body = [0xBB, UInt8(packet.payload.count + 1), packet.command] + packet.payload
        onReceive?(Data(body + Packet.checksum(of: body)))
    }
}

@MainActor
struct W820NBHeadsetTests {
    private let transport = FakeTransport()
    private let headset: W820NBHeadset

    init() {
        headset = W820NBHeadset(transport: transport, timeout: .milliseconds(50))
    }

    private func echo(_ packet: Packet) -> Packet { packet }

    @Test func readsButtonModes() async throws {
        transport.responder = { Packet(command: $0.command, payload: [0x0A, 0x06]) }
        #expect(try await headset.buttonModes() == [.noiseCancellation, .ambientSound])
        #expect(transport.sent == [Packet(command: 0xF0, payload: [0x0A])])
    }

    @Test func writesButtonModes() async throws {
        transport.responder = echo
        try await headset.setButtonModes(.all)
        #expect(transport.sent == [Packet(command: 0xF1, payload: [0x0A, 0x07])])
    }

    @Test func refusesInvalidButtonModesWithoutSending() async {
        await #expect(throws: HeadsetError.invalidValue) { try await headset.setButtonModes(.off) }
        #expect(transport.sent.isEmpty)
    }

    @Test func setsAmbientLevel() async throws {
        transport.responder = echo
        let state = try await headset.setAmbientLevel(2)
        #expect(state == NoiseState(mode: .ambientSound, ambientLevel: 2))
        #expect(transport.sent == [Packet(command: 0xC1, payload: [0x03, 0x08])])
    }

    @Test func detectsRejectedSetting() async {
        transport.responder = { Packet(command: $0.command, payload: [0x00]) }
        await #expect(throws: HeadsetError.rejected) { try await headset.setEQPreset(.rock) }
    }

    @Test func retriesOnceAfterTimeout() async throws {
        var calls = 0
        transport.responder = { packet in
            calls += 1
            return calls == 1 ? nil : Packet(command: packet.command, payload: [0x49])
        }
        #expect(try await headset.batteryPercent() == 73)
        #expect(transport.sent.count == 2)
    }

    @Test func throwsTimeoutWhenHeadsetStaysSilent() async {
        await #expect(throws: HeadsetError.timeout) { try await headset.gameMode() }
        #expect(transport.sent.count == 2)
    }

    @Test func sendsOneRequestAtATime() async throws {
        var held: Packet?
        transport.responder = { packet in
            if held == nil { held = packet; return nil }
            return Packet(command: packet.command, payload: [0x01])
        }
        async let first = headset.gameMode()
        async let second = headset.gameMode()
        try await Task.sleep(for: .milliseconds(20))
        #expect(transport.sent.count == 1)
        transport.push(Packet(command: 0x08, payload: [0x00]))
        #expect(try await first == false)
        #expect(try await second == true)
    }

    @Test func reportsPushedNoiseState() {
        var received: NoiseState?
        headset.onNoiseStateChange = { received = $0 }
        transport.push(Packet(command: 0xCC, payload: [0x02, 0x06]))
        #expect(received == NoiseState(mode: .noiseCancellation, ambientLevel: 0))
    }

    @Test func readsFullStatus() async throws {
        let replies: [UInt8: [UInt8]] = [
            0xD8: FeaturesTests.plusReport, 0xC9: Array("EDIFIER W820NB Plus".utf8), 0xD0: [0x49],
            0xCC: [0x01, 0x06], 0xF0: [0x0A, 0x07], 0xD5: [0x02], 0x08: [0x01], 0x05: [0x07], 0xD3: [0x00, 0x1E],
        ]
        transport.responder = { Packet(command: $0.command, payload: replies[$0.command] ?? []) }
        var expected = HeadsetStatus(features: .fallback)
        expected.name = "EDIFIER W820NB Plus"
        expected.batteryPercent = 73
        expected.noise = NoiseState(mode: .off, ambientLevel: 0)
        expected.buttonModes = .all
        expected.eqPreset = .classical
        expected.gameMode = true
        expected.promptVolume = 7
        expected.shutdownTimer = 30
        #expect(try await headset.status() == expected)
    }

    @Test func skipsUnsupportedFeatures() async throws {
        let replies: [UInt8: [UInt8]] = [
            0xD8: FeaturesTests.w820nbReport, 0xC9: Array("EDIFIER W820NB".utf8), 0xD0: [0x40],
            0xCC: [0x02, 0x06], 0x08: [0x00], 0x05: [0x07],
        ]
        transport.responder = { Packet(command: $0.command, payload: replies[$0.command] ?? []) }
        let status = try await headset.status()
        #expect(status.buttonModes == nil && status.eqPreset == nil && status.shutdownTimer == nil)
        #expect(Set(transport.sent.map(\.command)) == Set(replies.keys))
    }

    @Test func renames() async throws {
        transport.responder = { Packet(command: $0.command, payload: [0x01]) }
        try await headset.rename("My W820", maxLength: 30)
        #expect(transport.sent == [Packet(command: 0xCA, payload: Array("My W820".utf8))])
    }

    @Test func refusesTooLongOrEmptyName() async {
        await #expect(throws: HeadsetError.invalidValue) { try await headset.rename(String(repeating: "a", count: 25), maxLength: 24) }
        await #expect(throws: HeadsetError.invalidValue) { try await headset.rename("  ", maxLength: 24) }
        #expect(transport.sent.isEmpty)
    }

    @Test func setsAndCancelsShutdownTimer() async throws {
        transport.responder = { Packet(command: $0.command, payload: [0x01]) }
        try await headset.setShutdownTimer(minutes: 180)
        try await headset.setShutdownTimer(minutes: 0)
        #expect(transport.sent == [Packet(command: 0xD1, payload: [0x00, 0xB4]), Packet(command: 0xD2)])
    }

    @Test func readsFirmwareAndMac() async throws {
        let replies: [UInt8: [UInt8]] = [0xC6: [1, 0, 2], 0xC8: [0x0C, 0xAE, 0xBD, 0xBC, 0x8F, 0xA2]]
        transport.responder = { Packet(command: $0.command, payload: replies[$0.command] ?? []) }
        #expect(try await headset.firmwareVersion() == "1.0.2")
        #expect(try await headset.macAddress() == "0C:AE:BD:BC:8F:A2")
    }
}
