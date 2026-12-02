# CARDio Companion

The iPhone app for [CARDio](https://github.com/alislaboratory/CARDio), the PCB business card that measures your heart rate. It connects to the card over Wi-Fi and shows:

- **Heart rate**, live, coloured on the same scale as the card's LEDs
- **Blood oxygen** (SpO2 estimate)
- The **pulse wave** as it's measured
- **Heart-rate variability** (RMSSD) and signal strength
- A **history** of readings with charts and CSV export
- **Card controls**: put the card on your Wi-Fi, demo mode, LED readout, restart

<p>
  <img src="Docs/live.png" width="250" alt="Live tab: heart rate, pulse wave, blood oxygen and variability">
  <img src="Docs/history.png" width="250" alt="A saved reading with heart-rate and blood-oxygen charts">
  <img src="Docs/card.png" width="250" alt="Card tab: connection, Wi-Fi setup and controls">
</p>

Screenshots are from the iOS Simulator connected to the mock card in `Tools/`.

CARDio is a business card, not a medical device. The numbers are estimates.

## Requirements

- The card running the `wifi-companion` firmware branch (firmware 1.1.0 or later)
- Xcode 16 or later, iOS 18 or later

## Run it on your iPhone

1. Open `CARDio Companion.xcodeproj` in Xcode.
2. Select the **CARDioCompanion** target › **Signing & Capabilities**, and choose your **Team** (add your Apple ID under Xcode › Settings › Accounts if it isn't listed).
3. Plug in the iPhone, pick it as the run destination, and press **Run**.
4. First time only: on the iPhone, turn on **Developer Mode** (Settings › Privacy & Security) and trust your developer certificate (Settings › General › VPN & Device Management).
5. When the app asks to find devices on your local network, tap **Allow**. Without that it can't see the card.

With a free Apple ID the app stops opening after 7 days; press Run again to renew it.

## Connecting to the card

- **First time:** power the card, then join the Wi-Fi network `CARDio-XXXX` (password `heartbeat`) in Settings › Wi-Fi. Open the app; it connects by itself.
- **On your own Wi-Fi:** in the **Card** tab, enter your network name and password. The card needs a 2.4 GHz network. It remembers the network, and the app then finds it automatically with Bonjour whenever both are on that Wi-Fi.
- Away from that network, the card hosts `CARDio-XXXX` again.

## Trying it without the card

`Tools/mock-card.js` pretends to be a card (it needs Node.js, nothing else):

```bash
node Tools/mock-card.js
```

Run the app in the iOS Simulator on the same Mac and it finds the mock by itself. On a real iPhone on the same Wi-Fi, it also appears by itself; otherwise type `<your Mac's IP>:8080` in the Card tab.

## Project layout

| | |
| --- | --- |
| `project.yml` | [XcodeGen](https://github.com/yonaskolb/XcodeGen) spec. After adding or removing files run `xcodegen generate`. |
| `CARDioCompanion/Model/CardProtocol.swift` | The JSON messages (documented in the firmware's README) |
| `CARDioCompanion/Model/CardSocket.swift` | WebSocket and Bonjour discovery on Network.framework |
| `CARDioCompanion/Model/CardLink.swift` | Connection upkeep, live values, recording of readings |
| `CARDioCompanion/Model/Session.swift` | Saved readings and the HRV maths |
| `CARDioCompanion/Views/` | The three tabs: Live, History, Card |
| `CARDioCompanionTests/` | Unit tests |
| `Tools/mock-card.js` | The pretend card |

## Tests

```bash
xcodebuild test -project "CARDio Companion.xcodeproj" -scheme "CARDio Companion" -destination "platform=iOS Simulator,name=iPhone 18 Pro Max"
```

Use any simulator you have installed (`xcrun simctl list devices available`).
