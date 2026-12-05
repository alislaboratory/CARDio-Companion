import CoreBluetooth
import Foundation

/// A card seen while scanning.
struct DiscoveredCard: Identifiable, Equatable {
    let id: UUID          // CoreBluetooth's identifier for the card on this iPhone
    var name: String
    var rssi: Int
}

/// Whether the iPhone can use Bluetooth at all.
enum RadioState: Equatable {
    case starting
    case ready
    case off
    case unauthorized
    case unsupported
}

/// How the app reaches cards: Bluetooth LE on an iPhone, a simulated card in
/// the iOS Simulator (which has no Bluetooth). All callbacks arrive on the
/// main queue. `disconnect()` doesn't call `onDisconnect`.
class CardTransport: NSObject {
    var onRadioState: ((RadioState) -> Void)?
    var onDiscover: ((DiscoveredCard) -> Void)?
    var onReady: ((CardInfo) -> Void)?
    var onFrame: ((CardFrame) -> Void)?
    var onRSSI: ((Int) -> Void)?
    var onDisconnect: ((String?) -> Void)?

    func startScanning() {}
    func stopScanning() {}
    func connect(_ id: UUID) {}
    func disconnect() {}
    func send(_ command: CardCommand) {}
    func readRSSI() {}

    static func make() -> CardTransport {
        #if targetEnvironment(simulator)
        return SimulatedTransport()
        #else
        return BluetoothTransport()
        #endif
    }
}

// MARK: - Bluetooth

final class BluetoothTransport: CardTransport, CBCentralManagerDelegate, CBPeripheralDelegate {
    private static let service = CBUUID(string: CardGATT.service)
    private static let telemetryUUID = CBUUID(string: CardGATT.telemetry)
    private static let commandUUID = CBUUID(string: CardGATT.command)
    private static let deviceInformation = CBUUID(string: CardGATT.deviceInformation)
    private static let firmwareRevision = CBUUID(string: CardGATT.firmwareRevision)

    private var central: CBCentralManager!
    private var wantScan = false
    private var seen: [UUID: CBPeripheral] = [:]   // CoreBluetooth needs these kept alive
    private var names: [UUID: String] = [:]

    // The connection in progress, or up.
    private var current: CBPeripheral?
    private var telemetry: CBCharacteristic?
    private var command: CBCharacteristic?
    private var firmware: String?
    private var ready = false

    override init() {
        super.init()
        // Creating the manager is what asks for Bluetooth permission.
        central = CBCentralManager(delegate: self, queue: .main)
    }

    override func startScanning() {
        wantScan = true
        scanIfPossible()
    }

    override func stopScanning() {
        wantScan = false
        if central.isScanning { central.stopScan() }
    }

    override func connect(_ id: UUID) {
        disconnect()
        guard let peripheral = seen[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first else {
            onDisconnect?("That card has gone out of range.")
            return
        }
        seen[id] = peripheral
        current = peripheral
        telemetry = nil
        command = nil
        firmware = nil
        ready = false
        peripheral.delegate = self
        central.connect(peripheral)
    }

    override func disconnect() {
        guard let peripheral = current else { return }
        current = nil
        ready = false
        // Cancelling with Bluetooth off is API misuse; the link is gone anyway.
        if central.state == .poweredOn { central.cancelPeripheralConnection(peripheral) }
    }

    override func send(_ command: CardCommand) {
        guard let peripheral = current, let characteristic = self.command else { return }
        peripheral.writeValue(command.data, for: characteristic, type: .withResponse)
    }

    override func readRSSI() {
        if ready { current?.readRSSI() }
    }

    private func scanIfPossible() {
        guard wantScan, central.state == .poweredOn, !central.isScanning else { return }
        // Duplicates keep the signal strength fresh and show when a card goes away.
        central.scanForPeripherals(withServices: [Self.service],
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    /// Ends the current connection and tells the app why.
    private func fail(_ peripheral: CBPeripheral, _ reason: String?) {
        guard peripheral === current else { return }
        current = nil
        ready = false
        if central.state == .poweredOn { central.cancelPeripheralConnection(peripheral) }
        onDisconnect?(reason)
    }

    private func checkReady(_ peripheral: CBPeripheral) {
        guard !ready, peripheral === current, telemetry?.isNotifying == true, command != nil,
              let firmware else { return }
        ready = true
        onReady?(CardInfo(name: names[peripheral.identifier] ?? peripheral.name ?? "CARDio", fw: firmware))
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: onRadioState?(.ready)
        case .poweredOff, .resetting: onRadioState?(.off)
        case .unauthorized: onRadioState?(.unauthorized)
        case .unsupported: onRadioState?(.unsupported)
        default: onRadioState?(.starting)
        }
        if central.state == .poweredOn {
            scanIfPossible()
        } else {
            seen.removeAll()
            if current != nil {
                current = nil
                ready = false
                onDisconnect?("Bluetooth turned off.")
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let id = peripheral.identifier
        seen[id] = peripheral
        // The card puts its name in the scan response; the cached GAP name is the fallback.
        if let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String, !name.isEmpty {
            names[id] = name
        }
        let rssi = RSSI.intValue
        guard rssi != 127 else { return }  // 127: not available
        onDiscover?(DiscoveredCard(id: id, name: names[id] ?? peripheral.name ?? "CARDio", rssi: rssi))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === current else { return }
        peripheral.discoverServices([Self.service, Self.deviceInformation])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        // A late event from a cancelled attempt must not end a new one to the same card.
        guard peripheral === current, peripheral.state != .connecting else { return }
        current = nil
        onDisconnect?(error?.localizedDescription ?? "Couldn't connect to the card.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        guard peripheral === current, peripheral.state != .connecting else { return }
        current = nil
        ready = false
        onDisconnect?(error?.localizedDescription)
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === current else { return }
        let services = peripheral.services ?? []
        guard let cardio = services.first(where: { $0.uuid == Self.service }) else {
            fail(peripheral, "This card needs firmware 2.0 or later (Bluetooth).")
            return
        }
        peripheral.discoverCharacteristics([Self.telemetryUUID, Self.commandUUID], for: cardio)
        if let info = services.first(where: { $0.uuid == Self.deviceInformation }) {
            peripheral.discoverCharacteristics([Self.firmwareRevision], for: info)
        } else {
            firmware = "?"
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === current else { return }
        for characteristic in service.characteristics ?? [] {
            switch characteristic.uuid {
            case Self.telemetryUUID:
                telemetry = characteristic
                peripheral.setNotifyValue(true, for: characteristic)
            case Self.commandUUID:
                command = characteristic
            case Self.firmwareRevision:
                peripheral.readValue(for: characteristic)
            default:
                break
            }
        }
        if service.uuid == Self.deviceInformation, service.characteristics?.isEmpty ?? true { firmware = "?" }
        if service.uuid == Self.service, telemetry == nil || command == nil {
            fail(peripheral, "This card's firmware doesn't match this app. Update the card.")
        }
        checkReady(peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard peripheral === current, characteristic.uuid == Self.telemetryUUID else { return }
        if let error {
            fail(peripheral, error.localizedDescription)
        } else {
            checkReady(peripheral)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === current else { return }
        switch characteristic.uuid {
        case Self.telemetryUUID:
            guard ready, error == nil, let data = characteristic.value, let frame = CardFrame.decode(data) else { return }
            onFrame?(frame)
        case Self.firmwareRevision:
            firmware = characteristic.value.flatMap { String(data: $0, encoding: .utf8) } ?? "?"
            checkReady(peripheral)
        default:
            break
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard peripheral === current, error == nil else { return }
        onRSSI?(RSSI.intValue)
    }
}

// MARK: - Simulator

/// A pretend card for the iOS Simulator, for trying the app without the PCB.
/// It loops: idle → thumb on (acquiring) → live for 25 s → readout → idle,
/// and acts on the demo, readout and reboot commands.
final class SimulatedTransport: CardTransport {
    private static let cardID = UUID(uuidString: "00000000-0000-0000-0000-00000000CA4D")!
    private static let cardName = "CARDio-SIM"

    private var scanTimer: Timer?
    private var streamTimer: Timer?
    private var connected = false
    private var attempt = 0
    private let started = Date()

    private var phase = "idle"
    private var phaseStart = Date()
    private var lastBeat = Date()
    private var baseBpm = 68.0
    private var demoBpm = 0.0

    override init() {
        super.init()
        DispatchQueue.main.async { self.onRadioState?(.ready) }
    }

    override func startScanning() {
        guard scanTimer == nil else { return }
        scanTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.onDiscover?(DiscoveredCard(id: Self.cardID, name: Self.cardName, rssi: -48))
        }
    }

    override func stopScanning() {
        scanTimer?.invalidate()
        scanTimer = nil
    }

    override func connect(_ id: UUID) {
        disconnect()
        let thisAttempt = attempt
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.attempt == thisAttempt, !self.connected else { return }
            self.connected = true
            self.onReady?(CardInfo(name: Self.cardName, fw: "simulated"))
            self.streamTimer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in
                self?.tick()
            }
        }
    }

    override func disconnect() {
        attempt += 1  // a connect still pending is cancelled
        connected = false
        streamTimer?.invalidate()
        streamTimer = nil
    }

    override func readRSSI() {
        if connected { onRSSI?(-48 + Int.random(in: -4...4)) }
    }

    override func send(_ command: CardCommand) {
        switch command {
        case .demo(let bpm):
            demoBpm = bpm >= 35 ? Double(bpm) : 0
        case .readout:
            setPhase("readout")
        case .reboot:
            disconnect()
            onDisconnect?("The card restarted.")
        }
    }

    private func setPhase(_ name: String) {
        phase = name
        phaseStart = Date()
    }

    /// A systolic peak and the smaller dicrotic bump.
    private func wave(_ phase01: Double) -> Double {
        let a = (phase01 - 0.18) / 0.07, b = (phase01 - 0.46) / 0.11
        return 1200 * (exp(-a * a) + 0.35 * exp(-b * b)) - 400
    }

    private func tick() {
        let now = Date()
        let elapsed = now.timeIntervalSince(phaseStart)
        if demoBpm == 0 {
            if phase == "idle", elapsed > 4 {
                setPhase("acquiring")
                baseBpm = Double.random(in: 60...90)
                lastBeat = now
            } else if phase == "acquiring", elapsed > 5 {
                setPhase("live")
            } else if phase == "live", elapsed > 25 {
                setPhase("readout")
            } else if phase == "readout", elapsed > 4 {
                setPhase("idle")
            }
        }

        let measuring = demoBpm > 0 || phase == "acquiring" || phase == "live"
        let locked = demoBpm > 0 || phase == "live"
        // Breathing makes a real heart speed up and slow down a little.
        let bpm = demoBpm > 0 ? demoBpm : baseBpm + 4 * sin(now.timeIntervalSince1970 / 2.5)
        let ibi = 60 / bpm
        var beat = 0.0
        if measuring, now.timeIntervalSince(lastBeat) >= ibi {
            beat = (now.timeIntervalSince(lastBeat) * 1000).rounded()
            lastBeat = now
        }

        let samples: [Int] = (0..<4).reversed().map { i in
            guard measuring else { return 0 }
            let t = now.timeIntervalSince(lastBeat) - Double(i) * 0.01
            let p = (t.truncatingRemainder(dividingBy: ibi) + ibi).truncatingRemainder(dividingBy: ibi) / ibi
            return Int((wave(p) + Double.random(in: -15...15)).rounded())
        }
        let spo2 = locked && (demoBpm > 0 || elapsed > 4) ? 97.5 + sin(now.timeIntervalSince1970 / 4) : 0
        let progress = phase == "acquiring" ? min(1, elapsed / 5) : (locked ? 1 : 0)

        onFrame?(CardFrame(ms: Int(now.timeIntervalSince(started) * 1000),
                           st: demoBpm > 0 ? "demo" : phase,
                           f: measuring ? 1 : 0, lk: locked ? 1 : 0,
                           bpm: locked || phase == "readout" ? (bpm * 10).rounded() / 10 : 0,
                           spo2: (spo2 * 10).rounded() / 10,
                           pi: measuring ? 1.4 : 0, pr: progress,
                           ibi: locked ? beat : 0, w: samples))
    }
}
