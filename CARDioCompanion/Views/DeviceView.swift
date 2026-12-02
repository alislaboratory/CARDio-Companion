import SwiftUI

/// The "Card" tab: connection, Wi-Fi setup and controls for the card itself.
struct DeviceView: View {
    @Environment(CardLink.self) private var link

    @State private var ssid = ""
    @State private var password = ""
    @State private var demoBpm = 72.0
    @State private var confirmForget = false

    var body: some View {
        @Bindable var link = link
        NavigationStack {
            Form {
                connectionSection
                if !link.isConnected { findSection(manualAddress: $link.manualAddress) }
                if link.isConnected {
                    wifiSection
                    controlsSection
                }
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
                LabeledContent("Network", value: info.isAccessPoint ? "Its own Wi-Fi (direct)" : info.ssid)
                LabeledContent("Address", value: info.ip)
                if !info.isAccessPoint {
                    LabeledContent("Signal", value: "\(info.rssi) dBm")
                }
                LabeledContent("Firmware", value: info.fw)
                Button("Disconnect", role: .destructive) { link.disconnect() }
            } else {
                HStack {
                    Text(statusText)
                    Spacer()
                    if link.status != .paused { ProgressView() }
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

    private var statusText: String {
        switch link.status {
        case .connecting(let name): return "Connecting to \(name)…"
        case .paused: return "Disconnected"
        default: return "Looking for your card…"
        }
    }

    private func findSection(manualAddress: Binding<String>) -> some View {
        Section {
            ForEach(link.discovered) { card in
                Button {
                    link.connect(to: card)
                } label: {
                    Label(card.name, systemImage: "dot.radiowaves.left.and.right")
                }
            }
            Button {
                link.connect(to: .accessPoint)
            } label: {
                Label("Card's own Wi-Fi (192.168.4.1)", systemImage: "wifi")
            }
            HStack {
                TextField("Address, e.g. 192.168.1.20", text: manualAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit { link.connectToManualAddress() }
                Button("Connect") { link.connectToManualAddress() }
                    .disabled(manualAddress.wrappedValue.isEmpty)
            }
        } header: {
            Text("Find a card")
        } footer: {
            Text("Cards on the same Wi-Fi as this iPhone appear here by themselves. A card that hasn't been set up hosts its own network, CARDio-XXXX (password: heartbeat): join it in Settings › Wi-Fi.")
        }
        .listRowBackground(Theme.card)
    }

    // MARK: - Wi-Fi setup

    private var wifiSection: some View {
        Section {
            TextField("Network name", text: $ssid)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("Password", text: $password)
            Button {
                link.joinWifi(ssid: ssid.trimmingCharacters(in: .whitespaces), password: password)
            } label: {
                HStack {
                    Text("Join this network")
                    Spacer()
                    if link.wifiBusy { ProgressView() }
                }
            }
            .disabled(ssid.trimmingCharacters(in: .whitespaces).isEmpty || link.wifiBusy)

            if let result = link.wifiResult {
                if result.ok {
                    Label("Joined \(result.ssid ?? "the network"). Switch this iPhone back to that Wi-Fi and the app reconnects.",
                          systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.footnote)
                } else {
                    Label("Couldn't join: \(result.reason ?? "check the name and password"). The card needs a 2.4 GHz network.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.footnote)
                }
            }

            if let saved = link.info?.saved, !saved.isEmpty {
                Button("Forget \"\(saved)\"", role: .destructive) { confirmForget = true }
                    .confirmationDialog("Forget this network?", isPresented: $confirmForget, titleVisibility: .visible) {
                        Button("Forget network", role: .destructive) { link.forgetWifi() }
                    } message: {
                        Text("The card goes back to hosting its own CARDio-XXXX network.")
                    }
            }
        } header: {
            Text("Put the card on Wi-Fi")
        } footer: {
            Text("The card remembers one network and joins it at power-on, so your iPhone can stay on its normal Wi-Fi. Away from that network it hosts its own again.")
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
