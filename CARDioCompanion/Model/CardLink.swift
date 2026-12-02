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
        case paused            // the user chose to disconnect
    }

    // Connection
    private(set) var status: Status = .searching
    private(set) var discovered: [CardEndpoint] = []
    private(set) var info: CardInfo?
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

    // Wi-Fi setup
    private(set) var wifiBusy = false
    private(set) var wifiResult: WifiResult?

    @ObservationIgnored let wave = WaveBuffer()
    let sessions: SessionStore

    var manualAddress: String {
        didSet { UserDefaults.standard.set(manualAddress, forKey: "manualAddress") }
    }

    var isConnected: Bool { status == .connected }

    @ObservationIgnored private let browser = CardBrowser()
    @ObservationIgnored private var socket: CardSocket?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var connectStarted = Date.distantPast
    @ObservationIgnored private var lastMessage = Date.distantPast
    @ObservationIgnored private var lastAttempt = Date.distantPast
    @ObservationIgnored private var attemptIndex = 0
    @ObservationIgnored private var currentEndpoint: CardEndpoint?
    @ObservationIgnored private var recording: Recording?

    private struct Recording {
        var start: Date
        var samples: [Session.Sample] = []
        var intervals: [Double] = []
        var isDemo: Bool
    }

    init(sessions: SessionStore) {
        self.sessions = sessions
        manualAddress = UserDefaults.standard.string(forKey: "manualAddress") ?? ""
    }

    // MARK: - Lifecycle

    /// Start looking for cards and keep a connection up. Safe to call again.
    func start() {
        browser.onChange = { [weak self] cards in
            MainActor.assumeIsolated { self?.discovered = cards }
        }
        browser.start()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// The app went to the background: let go of the card.
    func suspend() {
        timer?.invalidate()
        timer = nil
        browser.stop()
        if status != .paused {
            drop(reason: nil)
            status = .searching
        }
    }

    // MARK: - Connecting

    func connect(to endpoint: CardEndpoint) {
        drop(reason: nil)
        lastError = nil
        currentEndpoint = endpoint
        status = .connecting(endpoint.name)
        connectStarted = Date()
        lastAttempt = connectStarted

        let socket = CardSocket()
        self.socket = socket
        socket.onOpen = { [weak self, weak socket] in
            MainActor.assumeIsolated {
                guard let self, self.socket === socket else { return }
                self.status = .connected
                self.lastMessage = Date()
            }
        }
        socket.onText = { [weak self, weak socket] data in
            MainActor.assumeIsolated {
                guard let self, self.socket === socket else { return }
                self.lastMessage = Date()
                if let message = CardMessage.decode(data) { self.handle(message) }
            }
        }
        socket.onClose = { [weak self, weak socket] reason in
            MainActor.assumeIsolated {
                guard let self, self.socket === socket else { return }
                self.drop(reason: reason)
                self.status = .searching
            }
        }
        socket.open(endpoint.target)
    }

    func connectToManualAddress() {
        guard let endpoint = CardEndpoint.parse(manualAddress) else {
            lastError = "That doesn't look like an address. Try something like 192.168.1.20."
            return
        }
        connect(to: endpoint)
    }

    func disconnect() {
        drop(reason: nil)
        status = .paused
    }

    func resume() {
        guard status == .paused else { return }
        status = .searching
        lastAttempt = .distantPast
    }

    func send(_ command: CardCommand) {
        socket?.send(command)
    }

    func joinWifi(ssid: String, password: String) {
        wifiResult = nil
        wifiBusy = true
        send(.wifi(ssid: ssid, password: password))
    }

    func forgetWifi() {
        wifiResult = nil
        send(.forgetWifi)
    }

    private func tick() {
        let now = Date()
        switch status {
        case .connected:
            // The card sends at least 5 frames a second; silence means it has gone.
            if now.timeIntervalSince(lastMessage) > 3 {
                drop(reason: "The card stopped responding.")
                status = .searching
            }
        case .connecting:
            if now.timeIntervalSince(connectStarted) > 4 {
                drop(reason: nil)
                status = .searching
            }
        case .searching:
            guard now.timeIntervalSince(lastAttempt) > 1.5 else { return }
            if let next = nextCandidate() { connect(to: next) }
        case .paused:
            break
        }
        // If the card changed networks during Wi-Fi setup the answer may never
        // arrive; don't leave the spinner up forever.
        if wifiBusy, !isConnected, now.timeIntervalSince(lastMessage) > 25 { wifiBusy = false }
    }

    /// Cards found with Bonjour; if there are none, a typed-in address and the
    /// card's own access point. Rotates so one dead candidate can't block the rest.
    private func nextCandidate() -> CardEndpoint? {
        var candidates = discovered
        if candidates.isEmpty {
            if let manual = CardEndpoint.parse(manualAddress) { candidates.append(manual) }
            candidates.append(.accessPoint)
        }
        attemptIndex += 1
        return candidates[attemptIndex % candidates.count]
    }

    private func drop(reason: String?) {
        socket?.close()
        socket = nil
        if let reason { lastError = reason }
        finishRecording()
        info = nil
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

    private func handle(_ message: CardMessage) {
        switch message {
        case .hello(let info), .info(let info):
            if self.info != info { self.info = info }
        case .wifi(let result):
            wifiBusy = false
            wifiResult = result
        case .frame(let frame):
            apply(frame)
        }
    }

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
