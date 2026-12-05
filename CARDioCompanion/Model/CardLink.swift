import Foundation
import Observation

/// The recent pulse wave, for drawing. Deliberately not observable: the
/// waveform view redraws on its own clock and just reads the latest samples,
/// so 100 samples a second don't invalidate the rest of the UI.
final class WaveBuffer {
    static let capacity = 500  // 5 s at 100 Hz

    private(set) var samples: [Float] = []
    /// Smoothed vertical range, so the trace doesn't jump when one big beat
    /// enters or leaves the window.
    private(set) var low: Float = -100
    private(set) var high: Float = 100

    func append(_ new: [Int]) {
        samples.append(contentsOf: new.map(Float.init))
        if samples.count > Self.capacity { samples.removeFirst(samples.count - Self.capacity) }

        guard let lo = samples.min(), let hi = samples.max() else { return }
        let padding = max((hi - lo) * 0.15, 30)  // never zoom in on pure noise
        low += (lo - padding - low) * 0.08
        high += (hi + padding - high) * 0.08
    }

    func clear() {
        samples.removeAll()
        low = -100
        high = 100
    }
}

/// Everything the app knows about the card: finds it, keeps the connection
/// alive, turns telemetry into the values the UI shows, and records readings.
@MainActor
@Observable
final class CardLink {
    enum Status: Equatable {
        case searching
        case connecting(String)
        case connected
        case paused                  // the user chose to disconnect: still scanning, no auto-connect
        case unavailable(String)     // Bluetooth is off or not allowed
    }

    // Connection
    private(set) var status: Status = .searching
    private(set) var discovered: [DiscoveredCard] = []
    private(set) var info: CardInfo?
    private(set) var rssi: Int?
    private(set) var lastError: String?

    // Live values
    private(set) var state: CardState = .unknown
    private(set) var fingerOn = false
    private(set) var locked = false
    private(set) var bpm = 0.0
    private(set) var spo2 = 0.0
    private(set) var perfusion = 0.0
    private(set) var progress = 0.0
    private(set) var beatCount = 0           // goes up by one on every heartbeat
    private(set) var hrv: Double?            // RMSSD of the current reading, ms
    private(set) var readingStart: Date?     // when the current reading locked
    private(set) var lastReading: Session?   // the reading that just ended

    @ObservationIgnored let wave = WaveBuffer()
    let sessions: SessionStore

    /// The card this iPhone last connected to. It reconnects to that one by
    /// itself; any other card has to be picked in the Card tab.
    private(set) var rememberedCard: UUID? {
        didSet { UserDefaults.standard.set(rememberedCard?.uuidString, forKey: "rememberedCard") }
    }

    var isConnected: Bool { status == .connected }

    @ObservationIgnored private var transport: CardTransport?
    @ObservationIgnored private var radio: RadioState = .starting
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var connectStarted = Date.distantPast
    @ObservationIgnored private var lastMessage = Date.distantPast
    @ObservationIgnored private var lastRSSIRead = Date.distantPast
    @ObservationIgnored private var connectingTo: UUID?
    // Kept out of `discovered` so the adverts arriving many times a second
    // don't redraw the UI.
    @ObservationIgnored private var lastSeen: [UUID: Date] = [:]
    // Cards that just failed to connect, so a broken one isn't retried in a loop.
    @ObservationIgnored private var failedAt: [UUID: Date] = [:]
    @ObservationIgnored private var recording: Recording?

    private struct Recording {
        var start: Date
        var samples: [Session.Sample] = []
        var intervals: [Double] = []
        var isDemo: Bool
    }

    init(sessions: SessionStore) {
        self.sessions = sessions
        rememberedCard = UserDefaults.standard.string(forKey: "rememberedCard").flatMap(UUID.init(uuidString:))
    }

    // MARK: - Lifecycle

    /// Start looking for cards and keep a connection up. Safe to call again.
    func start() {
        if transport == nil { setUpTransport() }
        if status == .searching || status == .paused { transport?.startScanning() }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// The app went to the background: let go of the card.
    func suspend() {
        timer?.invalidate()
        timer = nil
        transport?.stopScanning()
        if status == .connected || isConnecting {
            drop(reason: nil)
            status = .searching
        }
    }

    private func setUpTransport() {
        let transport = CardTransport.make()
        self.transport = transport
        transport.onRadioState = { [weak self] state in
            MainActor.assumeIsolated { self?.radioChanged(state) }
        }
        transport.onDiscover = { [weak self] card in
            MainActor.assumeIsolated { self?.found(card) }
        }
        transport.onReady = { [weak self] info in
            MainActor.assumeIsolated {
                guard let self, self.isConnecting else { return }
                self.info = info
                self.status = .connected
                self.lastMessage = Date()
                self.lastError = nil
                if let id = self.connectingTo { self.rememberedCard = id }
                self.transport?.readRSSI()
            }
        }
        transport.onFrame = { [weak self] frame in
            MainActor.assumeIsolated {
                guard let self, self.isConnected else { return }
                self.lastMessage = Date()
                self.apply(frame)
            }
        }
        transport.onRSSI = { [weak self] rssi in
            MainActor.assumeIsolated { self?.rssi = rssi }
        }
        transport.onDisconnect = { [weak self] reason in
            MainActor.assumeIsolated {
                guard let self, self.isConnected || self.isConnecting else { return }
                if self.isConnecting, let id = self.connectingTo { self.failedAt[id] = Date() }
                self.drop(reason: reason)
                self.status = .searching
                self.transport?.startScanning()
            }
        }
    }

    private var isConnecting: Bool {
        if case .connecting = status { return true }
        return false
    }

    private func radioChanged(_ state: RadioState) {
        radio = state
        switch state {
        case .ready:
            if case .unavailable = status {
                status = .searching
                transport?.startScanning()
            }
        case .starting:
            break
        case .off, .unauthorized, .unsupported:
            drop(reason: nil)
            discovered.removeAll()
            lastSeen.removeAll()
            if status != .paused { status = .unavailable(Self.explain(state)) }
        }
    }

    private static func explain(_ state: RadioState) -> String {
        switch state {
        case .off: return "Bluetooth is off. Turn it on in Control Center or Settings."
        case .unauthorized: return "CARDio needs Bluetooth to reach your card. Allow it in Settings › Apps › CARDio."
        case .unsupported: return "This device doesn't have Bluetooth LE."
        default: return ""
        }
    }

    // MARK: - Connecting

    private func found(_ card: DiscoveredCard) {
        let now = Date()
        lastSeen[card.id] = now
        if let i = discovered.firstIndex(where: { $0.id == card.id }) {
            // Signal strength jitters on every advert: only redraw for real changes.
            if discovered[i].name != card.name || abs(discovered[i].rssi - card.rssi) >= 6 {
                discovered[i] = card
            }
        } else {
            discovered.append(card)
            discovered.sort { $0.name < $1.name }
        }

        // Reconnect to the remembered card; with none remembered, take the first one.
        guard status == .searching else { return }
        if let failed = failedAt[card.id], now.timeIntervalSince(failed) < 5 { return }
        if card.id == rememberedCard || rememberedCard == nil {
            connect(to: card)
        }
    }

    func connect(to card: DiscoveredCard) {
        if isConnecting, connectingTo == card.id { return }  // already on it
        drop(reason: nil)
        lastError = nil
        connectingTo = card.id
        status = .connecting(card.name)
        connectStarted = Date()
        transport?.stopScanning()
        transport?.connect(card.id)
    }

    func disconnect() {
        drop(reason: nil)
        status = .paused
        transport?.startScanning()  // so the Card tab can still list cards to pick from
    }

    func resume() {
        guard status == .paused else { return }
        if radio == .off || radio == .unauthorized || radio == .unsupported {
            status = .unavailable(Self.explain(radio))
            return
        }
        status = .searching
        transport?.startScanning()
        // Reconnect straight away if the remembered card is already in view.
        if let card = discovered.first(where: { $0.id == rememberedCard || rememberedCard == nil }) {
            connect(to: card)
        }
    }

    /// Stop reconnecting to this card by itself.
    func forgetCard() {
        rememberedCard = nil
        disconnect()
    }

    func send(_ command: CardCommand) {
        guard isConnected else { return }
        transport?.send(command)
    }

    private func tick() {
        let now = Date()
        switch status {
        case .connected:
            // The card sends at least 5 frames a second; silence means it has gone.
            if now.timeIntervalSince(lastMessage) > 3 {
                drop(reason: "The card stopped responding.")
                status = .searching
                transport?.startScanning()
            } else if now.timeIntervalSince(lastRSSIRead) > 2 {
                lastRSSIRead = now
                transport?.readRSSI()
            }
        case .connecting:
            if now.timeIntervalSince(connectStarted) > 10 {
                if let id = connectingTo { failedAt[id] = now }
                drop(reason: "Couldn't connect to the card. Is it nearby and powered?")
                status = .searching
                transport?.startScanning()
            }
        case .searching, .paused:
            // Cards that stopped advertising have gone out of range or been unplugged.
            let gone = { (card: DiscoveredCard) in now.timeIntervalSince(self.lastSeen[card.id] ?? .distantPast) > 8 }
            if discovered.contains(where: gone) { discovered.removeAll(where: gone) }
            transport?.startScanning()
        case .unavailable:
            break
        }
    }

    private func drop(reason: String?) {
        transport?.disconnect()
        connectingTo = nil
        if let reason { lastError = reason }
        finishRecording()
        info = nil
        rssi = nil
        state = .unknown
        fingerOn = false
        locked = false
        bpm = 0
        spo2 = 0
        perfusion = 0
        progress = 0
        wave.clear()
    }

    // MARK: - Telemetry

    // Observable properties notify on every assignment, so only assign on change.
    private func set<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<CardLink, T>, _ value: T) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    func apply(_ frame: CardFrame) {
        wave.append(frame.w)

        set(\.state, frame.state)
        set(\.fingerOn, frame.fingerOn)
        set(\.locked, frame.locked)
        set(\.bpm, (frame.bpm * 2).rounded() / 2)
        set(\.spo2, (frame.spo2 * 2).rounded() / 2)
        set(\.perfusion, (frame.pi * 10).rounded() / 10)
        set(\.progress, frame.pr)
        if frame.ibi > 0 { beatCount += 1 }

        record(frame)
    }

    private func record(_ frame: CardFrame) {
        guard frame.locked, frame.bpm > 0 else {
            // Stays open through a brief loss of lock; ends when the thumb lifts.
            if !frame.fingerOn { finishRecording() }
            return
        }
        let now = Date()
        if recording == nil {
            recording = Recording(start: now, isDemo: frame.state == .demo)
            readingStart = now
            lastReading = nil
            hrv = nil
        }
        guard var rec = recording else { return }
        if frame.ibi > 0 {
            rec.intervals.append(frame.ibi)
            if rec.intervals.count > 120 { rec.intervals.removeFirst() }
            set(\.hrv, HRV.rmssd(rec.intervals))
        }
        let t = now.timeIntervalSince(rec.start)
        if t - (rec.samples.last?.t ?? -1) >= 1 {
            rec.samples.append(.init(t: t.rounded(), bpm: frame.bpm, spo2: frame.spo2 > 0 ? frame.spo2 : nil))
        }
        recording = rec
    }

    private func finishRecording() {
        guard let rec = recording else { return }
        recording = nil
        readingStart = nil
        let duration = Date().timeIntervalSince(rec.start)
        // A few seconds of lock isn't a reading worth keeping.
        guard duration >= 5, rec.samples.count >= 3 else { return }
        let session = Session(start: rec.start, duration: duration, samples: rec.samples,
                              rmssd: HRV.rmssd(rec.intervals), isDemo: rec.isDemo, cardName: info?.name)
        sessions.add(session)
        lastReading = session
    }
}
