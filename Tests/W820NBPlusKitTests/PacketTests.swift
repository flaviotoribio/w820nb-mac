import Foundation
import Testing
@testable import W820NBPlusKit

struct PacketTests {
    @Test func encodesRequestsCapturedFromTheHeadset() {
        #expect(Packet(command: 0xF1, payload: [0x0A, 0x07]).encoded() == Data([0xAA, 0x03, 0xF1, 0x0A, 0x07, 0x21, 0xC8]))
        #expect(Packet(command: 0xCC).encoded() == Data([0xAA, 0x01, 0xCC, 0x21, 0x90]))
    }

    @Test func decodesResponse() {
        var reader = PacketReader()
        #expect(reader.feed(Data([0xBB, 0x03, 0xF0, 0x0A, 0x07, 0x21, 0xD8])) == [Packet(command: 0xF0, payload: [0x0A, 0x07])])
    }

    @Test func decodesAcknowledgementHeader() {
        var reader = PacketReader()
        #expect(reader.feed(Data([0xCC, 0x02, 0xC4, 0x00, 0x21, 0xAB])) == [Packet(command: 0xC4, payload: [0x00])])
    }

    @Test func joinsSplitChunks() {
        var reader = PacketReader()
        #expect(reader.feed(Data([0xBB, 0x03, 0xCC])).isEmpty)
        #expect(reader.feed(Data([0x01, 0x06, 0x21, 0xAA])) == [Packet(command: 0xCC, payload: [0x01, 0x06])])
    }

    @Test func splitsConcatenatedPackets() {
        var reader = PacketReader()
        let packets = reader.feed(Data([0xBB, 0x02, 0xD0, 0x49, 0x21, 0xEF, 0xBB, 0x02, 0x08, 0x00, 0x20, 0xDE]))
        #expect(packets == [Packet(command: 0xD0, payload: [0x49]), Packet(command: 0x08, payload: [0x00])])
    }

    @Test func skipsNoiseAndCorruptFrames() {
        var reader = PacketReader()
        let corrupt: [UInt8] = [0xBB, 0x02, 0xD0, 0x49, 0x00, 0x00]
        let valid: [UInt8] = [0xBB, 0x02, 0xD0, 0x49, 0x21, 0xEF]
        #expect(reader.feed(Data([0x00, 0x12] + corrupt + valid)) == [Packet(command: 0xD0, payload: [0x49])])
    }
}
