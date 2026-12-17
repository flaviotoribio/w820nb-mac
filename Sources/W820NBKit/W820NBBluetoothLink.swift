import CoreBluetooth
import Foundation

/// BLE byte transport, the control service only exists while the headset is connected for audio
@MainActor
public final class W820NBBluetoothLink: NSObject, PacketTransport {
    public enum State: Equatable, Sendable {
        case bluetoothOff, unauthorized, searching, connecting, ready, disconnected
    }

    static let advertisedUUIDs = HeadsetModel.all.map { CBUUID(string: $0.advertisedUUID) }
    static let serviceUUIDs = HeadsetModel.all.map { CBUUID(string: $0.serviceUUID) }
    static let writeUUID = CBUUID(string: "48090002-1A48-11E9-AB14-D663BD873D93")
    static let notifyUUID = CBUUID(string: "48090001-1A48-11E9-AB14-D663BD873D93")
    private static let retryDelay: TimeInterval = 5
    // Long writes such as a new name go out in chunks, like Edifier Connect does
    private static let chunkSize = 20

    public var onReceive: ((Data) -> Void)?
    public var onStateChange: ((State) -> Void)?
    public private(set) var model: HeadsetModel?
    public private(set) var state: State = .disconnected {
        didSet { if state != oldValue { onStateChange?(state) } }
    }

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var retryTimer: Timer?

    public func start() {
        central = CBCentralManager(delegate: self, queue: .main)
    }

    public func reconnect() {
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        reset()
        search()
    }

    public func send(_ data: Data) {
        guard let peripheral, let writeCharacteristic, state == .ready else { return }
        let type: CBCharacteristicWriteType = writeCharacteristic.properties.contains(.write) ? .withResponse : .withoutResponse
        for start in stride(from: 0, to: data.count, by: Self.chunkSize) {
            let chunk = data.subdata(in: start..<min(start + Self.chunkSize, data.count))
            peripheral.writeValue(chunk, for: writeCharacteristic, type: type)
        }
    }

    private func search() {
        guard let central, central.state == .poweredOn else { return }
        state = .searching
        let systemConnected = central.retrieveConnectedPeripherals(withServices: Self.serviceUUIDs + Self.advertisedUUIDs)
        if let headset = systemConnected.first {
            connect(headset)
        } else {
            central.scanForPeripherals(withServices: Self.advertisedUUIDs)
        }
    }

    private func connect(_ headset: CBPeripheral) {
        central?.stopScan()
        peripheral = headset
        headset.delegate = self
        state = .connecting
        central?.connect(headset)
    }

    private func reset() {
        peripheral = nil
        writeCharacteristic = nil
        model = nil
        state = .disconnected
    }

    private func scheduleRetry() {
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: Self.retryDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.search() }
        }
    }
}

extension W820NBBluetoothLink: @preconcurrency CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: search()
        case .unauthorized: state = .unauthorized
        default: state = .bluetoothOff
        }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi: NSNumber) {
        connect(peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices(Self.serviceUUIDs)
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        reset()
        scheduleRetry()
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        reset()
        scheduleRetry()
    }
}

extension W820NBBluetoothLink: @preconcurrency CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: { Self.serviceUUIDs.contains($0.uuid) }) else {
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        model = HeadsetModel.withService(service.uuid.uuidString)
        peripheral.discoverCharacteristics([Self.writeUUID, Self.notifyUUID], for: service)
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for characteristic in service.characteristics ?? [] {
            switch characteristic.uuid {
            case Self.writeUUID: writeCharacteristic = characteristic
            case Self.notifyUUID: peripheral.setNotifyValue(true, for: characteristic)
            default: break
            }
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, characteristic.uuid == Self.notifyUUID, writeCharacteristic != nil else { return }
        state = .ready
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let value = characteristic.value else { return }
        onReceive?(value)
    }
}
