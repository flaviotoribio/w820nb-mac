import Foundation
import Testing
@testable import W820NBPlusKit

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
struct W820NBPlusHeadsetTests {
    private let transport = FakeTransport()
    private let headset: W820NBPlusHeadset

    init() {
        headset = W820NBPlusHeadset(transport: transport, timeout: .milliseconds(50))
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

    @Test func reportsPushedNoiseState() {
        var received: NoiseState?
        headset.onNoiseStateChange = { received = $0 }
        transport.push(Packet(command: 0xCC, payload: [0x02, 0x06]))
        #expect(received == NoiseState(mode: .noiseCancellation, ambientLevel: 0))
    }

    @Test func readsFullStatus() async throws {
        let replies: [UInt8: [UInt8]] = [
            0xD0: [0x49], 0xCC: [0x01, 0x06], 0xF0: [0x0A, 0x07], 0xD5: [0x02], 0x08: [0x01], 0x05: [0x07],
        ]
        transport.responder = { Packet(command: $0.command, payload: replies[$0.command] ?? []) }
        let status = try await headset.status()
        #expect(status == HeadsetStatus(
            batteryPercent: 73, noise: NoiseState(mode: .off, ambientLevel: 0), buttonModes: .all,
            eqPreset: .classical, gameMode: true, promptVolume: 7
        ))
    }
}
