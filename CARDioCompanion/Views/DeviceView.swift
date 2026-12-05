import SwiftUI

/// The "Card" tab: connection and controls for the card itself.
struct DeviceView: View {
    @Environment(CardLink.self) private var link

    @State private var demoBpm = 72.0
    @State private var confirmForget = false

    var body: some View {
        NavigationStack {
            Form {
                connectionSection
                if !link.isConnected { findSection }
                if link.isConnected { controlsSection }
                aboutSection
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Card")
        }
    }

    // MARK: - Connection

    private var connectionSection: some View {
        Section {
            if let info = link.info, link.isConnected {
                LabeledContent("Card", value: info.name)
                LabeledContent("Connection", value: "Bluetooth")
                if let rssi = link.rssi {
                    LabeledContent("Signal", value: "\(rssi) dBm")
                }
                LabeledContent("Firmware", value: info.fw)
                Button("Disconnect") { link.disconnect() }
                Button("Forget this card", role: .destructive) { confirmForget = true }
                    .confirmationDialog("Forget this card?", isPresented: $confirmForget, titleVisibility: .visible) {
                        Button("Forget card", role: .destructive) { link.forgetCard() }
                    } message: {
                        Text("The app stops reconnecting to \(info.name) by itself. Pick a card under Cards nearby to connect.")
                    }
            } else {
                HStack {
                    Text(statusText)
                    Spacer()
                    if link.status == .searching || isConnecting { ProgressView() }
                }
                if link.status == .paused {
                    Button("Reconnect") { link.resume() }
                }
            }
        } header: {
            Text("Connection")
        } footer: {
            if let error = link.lastError, !link.isConnected { Text(error) }
        }
        .listRowBackground(Theme.card)
    }

    private var isConnecting: Bool {
        if case .connecting = link.status { return true }
        return false
    }

    private var statusText: String {
        switch link.status {
        case .connecting(let name): return "Connecting to \(name)…"
        case .paused: return "Disconnected"
        case .unavailable(let reason): return reason
        default: return "Looking for your card…"
        }
    }

    private var findSection: some View {
        Section {
            ForEach(link.discovered) { card in
                Button {
                    link.connect(to: card)
                } label: {
                    HStack {
                        Label(card.name, systemImage: "dot.radiowaves.left.and.right")
                        Spacer()
                        if card.id == link.rememberedCard {
                            Text("Yours").font(.caption).foregroundStyle(.secondary)
                        }
                        Text("\(card.rssi) dBm").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            if link.discovered.isEmpty {
                Text("No cards nearby yet").foregroundStyle(.secondary)
            }
        } header: {
            Text("Cards nearby")
        } footer: {
            Text("Power the card from USB-C and keep it within a few metres of this iPhone. The app connects to your card by itself; tap another one to switch.")
        }
        .listRowBackground(Theme.card)
    }

    // MARK: - Controls

    private var controlsSection: some View {
        Section {
            VStack(alignment: .leading) {
                Text("Demo heart rate: \(Int(demoBpm)) BPM")
                Slider(value: $demoBpm, in: 40...180, step: 1)
            }
            if link.state == .demo {
                Button("Update demo rate") { link.send(.demo(bpm: Int(demoBpm))) }
                Button("Stop demo", role: .destructive) { link.send(.demo(bpm: 0)) }
            } else {
                Button("Start demo") { link.send(.demo(bpm: Int(demoBpm))) }
            }
            Button("Count \(Int(demoBpm)) out on the LEDs") { link.send(.readout(bpm: Int(demoBpm))) }
            Button("Restart the card") { link.send(.reboot) }
        } header: {
            Text("Controls")
        } footer: {
            Text("Demo mode makes the card beat without a thumb on it, handy for showing off the LEDs and this app.")
        }
        .listRowBackground(Theme.card)
    }

    private var aboutSection: some View {
        Section {
            LabeledContent("App version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
        } header: {
            Text("About")
        } footer: {
            Text("CARDio is a business card, not a medical device. Heart rate and SpO2 are estimates and must not be used for diagnosis or health decisions.")
        }
        .listRowBackground(Theme.card)
    }
}
