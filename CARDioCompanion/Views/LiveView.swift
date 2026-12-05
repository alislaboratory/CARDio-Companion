import SwiftUI

struct LiveView: View {
    @Environment(CardLink.self) private var link

    private var hasReading: Bool { link.locked && link.bpm > 0 }
    private var tint: Color { hasReading ? Theme.rateColor(link.bpm) : Theme.accent }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ConnectionBadge()
                    if link.isConnected {
                        hero
                        waveform
                        metrics
                        if let reading = link.lastReading, !link.fingerOn {
                            LastReadingCard(session: reading)
                        }
                    } else {
                        NotConnectedCard()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .animation(.snappy, value: link.isConnected)
                .animation(.snappy, value: hasReading)
            }
            .background(Theme.background)
            .navigationTitle("CARDio")
            .toolbarTitleDisplayMode(.inlineLarge)
        }
    }

    // MARK: - Heart rate

    private var hero: some View {
        Panel {
            VStack(spacing: 6) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(tint)
                    .symbolEffect(.bounce, options: .speed(1.6), value: link.beatCount)
                    .shadow(color: tint.opacity(0.7), radius: hasReading ? 14 : 0)
                    .accessibilityHidden(true)

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(hasReading ? "\(Int(link.bpm.rounded()))" : "--")
                        .font(.system(size: 96, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(.snappy, value: Int(link.bpm.rounded()))
                    Text("BPM")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(hasReading ? "\(Int(link.bpm.rounded())) beats per minute" : "No heart rate yet")

                Text(prompt)
                    .font(.subheadline)
                    .foregroundStyle(hasReading ? tint : .secondary)
                    .multilineTextAlignment(.center)

                if link.state == .acquiring {
                    ProgressView(value: min(max(link.progress, 0), 1))
                        .tint(Theme.variability)
                        .padding(.horizontal, 40)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    private var prompt: String {
        switch link.state {
        case .boot: return "The card is starting up…"
        case .idle: return "Place your thumb on the sensor"
        case .acquiring: return "Hold still, finding your pulse…"
        case .live: return Theme.rateDescription(link.bpm)
        case .demo: return "Demo mode: these aren't real heartbeats"
        case .readout: return "Counting your reading out on the LEDs"
        case .parked: return "The card is paused for a firmware update"
        case .error: return "The card can't reach its pulse sensor"
        case .unknown: return "Waiting for the card…"
        }
    }

    // MARK: - Waveform

    private var waveform: some View {
        Panel {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Pulse wave", systemImage: "waveform.path.ecg")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let start = link.readingStart {
                        Label {
                            Text(start, style: .timer).monospacedDigit()
                        } icon: {
                            Image(systemName: "record.circle").foregroundStyle(Theme.accent)
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
                WaveformView(wave: link.wave, color: tint, active: link.isConnected)
                    .frame(height: 130)
            }
        }
    }

    // MARK: - Tiles

    private var metrics: some View {
        Grid(horizontalSpacing: 14, verticalSpacing: 14) {
            GridRow {
                MetricTile(title: "Blood oxygen",
                           value: link.spo2 > 0 ? "\(Int(link.spo2.rounded()))" : "--",
                           unit: "%", icon: "lungs.fill", tint: Theme.oxygen,
                           caption: link.spo2 > 0 ? "SpO2 estimate" : (hasReading ? "Measuring…" : "Needs a steady pulse"))
                MetricTile(title: "Variability",
                           value: link.hrv.map { "\(Int($0.rounded()))" } ?? "--",
                           unit: "ms", icon: "arrow.left.and.right", tint: Theme.variability,
                           caption: link.hrv == nil ? "Needs about 10 beats" : "HRV (RMSSD)")
            }
            GridRow {
                MetricTile(title: "Signal",
                           value: link.fingerOn ? String(format: "%.1f", link.perfusion) : "--",
                           unit: "%", icon: "dot.radiowaves.left.and.right", tint: .green,
                           caption: signalCaption)
                MetricTile(title: "Thumb",
                           value: link.fingerOn ? "On" : "Off",
                           unit: "", icon: "hand.point.up.left.fill", tint: .orange,
                           caption: link.fingerOn ? (link.locked ? "Pulse locked" : "Settling") : "Sensor is clear")
            }
        }
    }

    private var signalCaption: String {
        guard link.fingerOn else { return "Pulse strength" }
        switch link.perfusion {
        case ..<0.3: return "Weak: press a little lighter"
        case ..<1.0: return "Fair"
        default: return "Strong"
        }
    }
}

// MARK: - Pieces

/// A small pill that always says where the connection stands.
struct ConnectionBadge: View {
    @Environment(CardLink.self) private var link

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.footnote.weight(.medium))
            Spacer()
            if case .searching = link.status { ProgressView().controlSize(.small) }
            if case .connecting = link.status { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.card, in: Capsule())
    }

    private var color: Color {
        switch link.status {
        case .connected: return .green
        case .paused: return .gray
        case .unavailable: return .red
        default: return .orange
        }
    }

    private var text: String {
        switch link.status {
        case .connected:
            guard let info = link.info else { return "Connected" }
            return "\(info.name) · Bluetooth"
        case .connecting(let name): return "Connecting to \(name)…"
        case .searching: return "Looking for your card…"
        case .paused: return "Disconnected"
        case .unavailable: return "Bluetooth unavailable"
        }
    }
}

struct NotConnectedCard: View {
    @Environment(CardLink.self) private var link

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 34))
                    .foregroundStyle(Theme.accent)
                Text(title)
                    .font(.title2.weight(.bold))

                if link.status == .paused {
                    Button("Reconnect") { link.resume() }
                        .buttonStyle(.borderedProminent)
                } else if case .unavailable(let reason) = link.status {
                    Text(reason)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        step(1, "Plug CARDio into USB-C power and wait for the startup animation.")
                        step(2, "Keep it within a few metres of this iPhone, with Bluetooth on.")
                        step(3, "That's it: the app finds the card and connects by itself.")
                    }
                    if let error = link.lastError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    private var title: String {
        switch link.status {
        case .paused: return "Disconnected"
        case .unavailable: return "Bluetooth unavailable"
        default: return "Looking for your card"
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.footnote.weight(.bold))
                .frame(width: 22, height: 22)
                .background(Theme.accent.opacity(0.25), in: Circle())
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct LastReadingCard: View {
    var session: Session

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 6) {
                Label("Reading saved", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                Text("\(Int(session.averageBpm.rounded())) BPM average")
                    .font(.title3.weight(.semibold))
                Text(summary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var summary: String {
        var parts = ["\(Int(session.duration.rounded())) s", "range \(Int(session.minBpm.rounded()))–\(Int(session.maxBpm.rounded()))"]
        if let spo2 = session.averageSpo2 { parts.append("SpO2 \(Int(spo2.rounded()))%") }
        return parts.joined(separator: " · ")
    }
}
