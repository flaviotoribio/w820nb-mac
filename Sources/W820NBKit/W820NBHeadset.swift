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
public final class W820NBHeadset {
    enum Opcode {
        static let promptVolumeQuery: UInt8 = 0x05
        static let promptVolumeSet: UInt8 = 0x06
        static let gameModeQuery: UInt8 = 0x08
        static let gameModeSet: UInt8 = 0x09
        static let noiseSet: UInt8 = 0xC1
        static let eqSet: UInt8 = 0xC4
        static let firmware: UInt8 = 0xC6
        static let mac: UInt8 = 0xC8
        static let nameQuery: UInt8 = 0xC9
        static let nameSet: UInt8 = 0xCA
        static let noiseQuery: UInt8 = 0xCC
        static let battery: UInt8 = 0xD0
        static let shutdownTimerSet: UInt8 = 0xD1
        static let shutdownTimerCancel: UInt8 = 0xD2
        static let shutdownTimerQuery: UInt8 = 0xD3
        static let eqQuery: UInt8 = 0xD5
        static let features: UInt8 = 0xD8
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
    private var lastRequest: Task<Void, Never>?

    public init(transport: PacketTransport, timeout: Duration = .seconds(3), attempts: Int = 2) {
        self.transport = transport
        self.timeout = timeout
        self.attempts = attempts
        transport.onReceive = { [weak self] data in self?.receive(data) }
    }

    // MARK: Settings

    /// Only reads what the headset reports as supported
    public func status() async throws -> HeadsetStatus {
        let features = (try? await features()) ?? .fallback
        var status = HeadsetStatus(features: features)
        if features.name { status.name = try await name() }
        if features.battery { status.batteryPercent = try await batteryPercent() }
        if !features.noiseModes.isEmpty { status.noise = try await noiseState() }
        if features.modeButton { status.buttonModes = try await buttonModes() }
        if features.eq { status.eqPreset = try await eqPreset() }
        if features.gameMode { status.gameMode = try await gameMode() }
        if features.promptVolume { status.promptVolume = try await promptVolume() }
        if !features.shutdownTimerPresets.isEmpty { status.shutdownTimer = try await shutdownTimer() }
        return status
    }

    public func features() async throws -> Features {
        Features(payload: try await request(Opcode.features))
    }

    public func name() async throws -> String {
        let bytes = try await request(Opcode.nameQuery).filter { $0 != 0 }
        guard let name = String(bytes: bytes, encoding: .utf8) else { throw HeadsetError.invalidResponse }
        return name
    }

    /// The headset restarts to apply the new name
    public func rename(_ name: String, maxLength: Int) async throws {
        let bytes = Array(name.utf8)
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, bytes.count <= maxLength else {
            throw HeadsetError.invalidValue
        }
        guard try await request(Opcode.nameSet, bytes) != [0] else { throw HeadsetError.rejected }
    }

    public func firmwareVersion() async throws -> String {
        try await request(Opcode.firmware).map(String.init).joined(separator: ".")
    }

    public func macAddress() async throws -> String {
        let bytes = try await request(Opcode.mac)
        guard bytes.count == 6 else { throw HeadsetError.invalidResponse }
        return bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    /// Minutes until the headset turns off, 0 when the timer is off
    public func shutdownTimer() async throws -> Int {
        let payload = try await request(Opcode.shutdownTimerQuery)
        return payload.count > 1 ? Int(payload[0]) << 8 | Int(payload[1]) : 0
    }

    /// 0 turns the timer off
    public func setShutdownTimer(minutes: Int) async throws {
        if minutes == 0 {
            _ = try await request(Opcode.shutdownTimerCancel)
            return
        }
        guard ShutdownTimer.range.contains(minutes) else { throw HeadsetError.invalidValue }
        _ = try await request(Opcode.shutdownTimerSet, [UInt8(minutes >> 8), UInt8(minutes & 0xFF)])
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

    /// Lets the link check which headset answered, on every new connection
    public func identify(_ link: W820NBBluetoothLink) {
        link.readMACAddress = { [weak self] in
            guard let self else { return nil }
            // Drops half-received frames from the old connection
            reader = PacketReader()
            return try? await macAddress()
        }
    }

    /// One request at a time, replies carry no request id so overlapping ones could swap answers
    func request(_ command: UInt8, _ payload: [UInt8] = []) async throws -> [UInt8] {
        let previous = lastRequest
        let task = Task { () async throws -> [UInt8] in
            await previous?.value
            return try await self.attempt(command, payload)
        }
        lastRequest = Task { _ = try? await task.value }
        return try await task.value
    }

    private func attempt(_ command: UInt8, _ payload: [UInt8]) async throws -> [UInt8] {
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
