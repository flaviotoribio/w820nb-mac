import Foundation

/// Framed as AA LEN CMD PAYLOAD CRC16, responses start with BB or CC
public struct Packet: Equatable, Sendable {
    public let command: UInt8
    public let payload: [UInt8]

    public init(command: UInt8, payload: [UInt8] = []) {
        self.command = command
        self.payload = payload
    }

    static let requestHeader: UInt8 = 0xAA
    static let responseHeaders: Set<UInt8> = [0xBB, 0xCC]
    private static let checksumSeed = 0x2019

    public func encoded() -> Data {
        let body = [Self.requestHeader, UInt8(payload.count + 1), command] + payload
        return Data(body + Self.checksum(of: body))
    }

    static func checksum(of bytes: [UInt8]) -> [UInt8] {
        let sum = bytes.reduce(checksumSeed) { $0 + Int($1) } & 0xFFFF
        return [UInt8(sum >> 8), UInt8(sum & 0xFF)]
    }
}

/// Reassembles notification chunks into packets, dropping corrupt and stalled frames
public struct PacketReader {
    // A frame that stops arriving halfway is dropped after this pause
    static let staleAfter: TimeInterval = 5

    private var buffer: [UInt8] = []
    private var lastFeed = Date.distantPast

    public init() {}

    public mutating func feed(_ data: Data, at now: Date = Date()) -> [Packet] {
        if now.timeIntervalSince(lastFeed) > Self.staleAfter { buffer.removeAll() }
        lastFeed = now
        buffer += data
        var packets: [Packet] = []
        while let header = buffer.first {
            guard Packet.responseHeaders.contains(header) else {
                buffer.removeFirst()
                continue
            }
            guard buffer.count >= 2 else { break }
            let frameLength = Int(buffer[1]) + 4
            guard buffer.count >= frameLength else { break }
            let frame = Array(buffer.prefix(frameLength))
            buffer.removeFirst(frameLength)
            if let packet = Self.decode(frame) { packets.append(packet) }
        }
        return packets
    }

    private static func decode(_ frame: [UInt8]) -> Packet? {
        guard frame.count >= 5, frame[1] >= 1 else { return nil }
        let body = Array(frame.dropLast(2))
        guard Packet.checksum(of: body) == Array(frame.suffix(2)) else { return nil }
        return Packet(command: frame[2], payload: Array(body.dropFirst(3)))
    }
}
