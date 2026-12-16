import Foundation

@MainActor
public protocol PacketTransport: AnyObject {
    var onReceive: ((Data) -> Void)? { get set }
    func send(_ data: Data)
}

public enum HeadsetError: Error, Equatable {
    case timeout
    case invalidResponse
    case invalidValue
    case rejected
}

/// Typed settings API on top of any PacketTransport
@MainActor
public final class W820NBPlusHeadset {
    enum Opcode {
        static let promptVolumeQuery: UInt8 = 0x05
        static let promptVolumeSet: UInt8 = 0x06
        static let gameModeQuery: UInt8 = 0x08
        static let gameModeSet: UInt8 = 0x09
        static let noiseSet: UInt8 = 0xC1
        static let eqSet: UInt8 = 0xC4
        static let noiseQuery: UInt8 = 0xCC
        static let battery: UInt8 = 0xD0
        static let eqQuery: UInt8 = 0xD5
        static let controlQuery: UInt8 = 0xF0
        static let controlSet: UInt8 = 0xF1
    }

    static let modeButtonGroup: UInt8 = 0x0A

    /// Also fires for states the headset pushes when its own button is pressed
    public var onNoiseStateChange: ((NoiseState) -> Void)?

    private struct PendingRequest {
        let id: UUID
        let command: UInt8
        let continuation: CheckedContinuation<[UInt8], Error>
    }

    private let transport: PacketTransport
    private let timeout: Duration
    private let attempts: Int
    private var reader = PacketReader()
    private var pending: [PendingRequest] = []

    public init(transport: PacketTransport, timeout: Duration = .seconds(3), attempts: Int = 2) {
        self.transport = transport
        self.timeout = timeout
        self.attempts = attempts
        transport.onReceive = { [weak self] data in self?.receive(data) }
    }

    // MARK: Settings

    public func status() async throws -> HeadsetStatus {
        HeadsetStatus(
            batteryPercent: try await batteryPercent(),
            noise: try await noiseState(),
            buttonModes: try await buttonModes(),
            eqPreset: try await eqPreset(),
            gameMode: try await gameMode(),
            promptVolume: try await promptVolume()
        )
    }

    public func batteryPercent() async throws -> Int {
        Int(try await firstByte(of: Opcode.battery))
    }

    public func noiseState() async throws -> NoiseState {
        try decodeNoiseState(await request(Opcode.noiseQuery))
    }

    @discardableResult
    public func setNoiseMode(_ mode: NoiseMode) async throws -> NoiseState {
        try decodeNoiseState(await request(Opcode.noiseSet, [mode.rawValue]))
    }

    /// Also switches the headset to ambient sound
    @discardableResult
    public func setAmbientLevel(_ level: Int) async throws -> NoiseState {
        guard NoiseState.ambientLevels.contains(level) else { throw HeadsetError.invalidValue }
        let payload = [NoiseMode.ambientSound.rawValue, NoiseState.rawAmbientLevel(level)]
        return try decodeNoiseState(await request(Opcode.noiseSet, payload))
    }

    public func buttonModes() async throws -> ButtonModes {
        let payload = try await request(Opcode.controlQuery, [Self.modeButtonGroup])
        guard payload.count >= 2, payload[0] == Self.modeButtonGroup else { throw HeadsetError.invalidResponse }
        return ButtonModes(rawValue: payload[1])
    }

    public func setButtonModes(_ modes: ButtonModes) async throws {
        guard modes.isValid else { throw HeadsetError.invalidValue }
        let payload = try await request(Opcode.controlSet, [Self.modeButtonGroup, modes.rawValue])
        guard payload.count >= 2, payload[1] == modes.rawValue else { throw HeadsetError.rejected }
    }

    public func eqPreset() async throws -> EQPreset {
        guard let preset = EQPreset(rawValue: try await firstByte(of: Opcode.eqQuery)) else {
            throw HeadsetError.invalidResponse
        }
        return preset
    }

    public func setEQPreset(_ preset: EQPreset) async throws {
        try await set(Opcode.eqSet, preset.rawValue)
    }

    public func gameMode() async throws -> Bool {
        try await firstByte(of: Opcode.gameModeQuery) == 1
    }

    public func setGameMode(_ enabled: Bool) async throws {
        try await set(Opcode.gameModeSet, enabled ? 1 : 0)
    }

    public func promptVolume() async throws -> Int {
        Int(try await firstByte(of: Opcode.promptVolumeQuery))
    }

    public func setPromptVolume(_ volume: Int) async throws {
        guard PromptVolume.range.contains(volume) else { throw HeadsetError.invalidValue }
        try await set(Opcode.promptVolumeSet, UInt8(volume))
    }

    // MARK: Plumbing

    private func set(_ command: UInt8, _ value: UInt8) async throws {
        guard try await firstByte(of: command, [value]) == value else { throw HeadsetError.rejected }
    }

    private func firstByte(of command: UInt8, _ payload: [UInt8] = []) async throws -> UInt8 {
        guard let byte = try await request(command, payload).first else { throw HeadsetError.invalidResponse }
        return byte
    }

    private func decodeNoiseState(_ payload: [UInt8]) throws -> NoiseState {
        guard let state = NoiseState(payload: payload) else { throw HeadsetError.invalidResponse }
        return state
    }

    func request(_ command: UInt8, _ payload: [UInt8] = []) async throws -> [UInt8] {
        let packet = Packet(command: command, payload: payload)
        for attempt in 1...attempts {
            do {
                return try await send(packet)
            } catch HeadsetError.timeout where attempt < attempts {
                continue
            }
        }
        throw HeadsetError.timeout
    }

    private func send(_ packet: Packet) async throws -> [UInt8] {
        let id = UUID()
        return try await withCheckedThrowingContinuation { continuation in
            pending.append(PendingRequest(id: id, command: packet.command, continuation: continuation))
            transport.send(packet.encoded())
            Task { [weak self, timeout] in
                try? await Task.sleep(for: timeout)
                self?.resolve(where: { $0.id == id }, with: .failure(HeadsetError.timeout))
            }
        }
    }

    private func receive(_ data: Data) {
        for packet in reader.feed(data) {
            if packet.command == Opcode.noiseQuery || packet.command == Opcode.noiseSet,
               let state = NoiseState(payload: packet.payload) {
                onNoiseStateChange?(state)
            }
            resolve(where: { $0.command == packet.command }, with: .success(packet.payload))
        }
    }

    private func resolve(where match: (PendingRequest) -> Bool, with result: Result<[UInt8], Error>) {
        guard let index = pending.firstIndex(where: match) else { return }
        pending.remove(at: index).continuation.resume(with: result)
    }
}
