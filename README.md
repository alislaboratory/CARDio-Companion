# CARDio Companion

The iPhone app for [CARDio](https://github.com/alislaboratory/CARDio), the PCB business card that measures your heart rate. It connects to the card over Bluetooth and shows:

- **Heart rate**, live, coloured on the same scale as the card's LEDs
- **Blood oxygen** (SpO2 estimate)
- The **pulse wave** as it's measured
- **Heart-rate variability** (RMSSD) and signal strength
- A **history** of readings with charts and CSV export
- **Card controls**: demo mode, LED readout, restart

<p>
  <img src="Docs/live.png" width="250" alt="Live tab: heart rate, pulse wave, blood oxygen and variability">
  <img src="Docs/history.png" width="250" alt="A saved reading with heart-rate and blood-oxygen charts">
  <img src="Docs/card.png" width="250" alt="Card tab: connection and controls">
</p>

Screenshots are from the iOS Simulator and its simulated card (they show the earlier Wi-Fi version of the Card tab).

CARDio is a business card, not a medical device. The numbers are estimates.

## Requirements

- The card running firmware 2.0 or later (the `firmware/` folder of the [CARDio repo](https://github.com/alislaboratory/CARDio))
- Xcode 16 or later, iOS 18 or later

The earlier Wi-Fi version of the app is on the `wifi-companion` branch. It needs the Wi-Fi firmware (1.1), which is on the CARDio repo's [`wifi-companion` branch](https://github.com/alislaboratory/CARDio/tree/wifi-companion).

## Run it on your iPhone

1. Open `CARDio Companion.xcodeproj` in Xcode.
2. Select the **CARDioCompanion** target › **Signing & Capabilities**, and choose your **Team** (add your Apple ID under Xcode › Settings › Accounts if it isn't listed).
3. Plug in the iPhone, pick it as the run destination, and press **Run**.
4. First time only: on the iPhone, turn on **Developer Mode** (Settings › Privacy & Security) and trust your developer certificate (Settings › General › VPN & Device Management).
5. When the app asks to use Bluetooth, tap **Allow**. Without that it can't see the card.

With a free Apple ID the app stops opening after 7 days; press Run again to renew it.

## Connecting to the card

Plug the card into USB-C power, keep it within a few metres of the iPhone and open the app. It finds the card over Bluetooth and connects by itself; there's no pairing and nothing to set up.

The app remembers the card it last connected to and only reconnects to that one by itself. To use a different card, pick it under **Cards nearby** in the **Card** tab (disconnect first, or tap **Forget this card**).

The card also offers the standard Bluetooth heart-rate service, so other heart-rate apps can read it too.

## Trying it without the card

The iOS Simulator has no Bluetooth, so in the Simulator the app talks to a built-in simulated card, `CARDio-SIM` (`SimulatedTransport` in `CardTransport.swift`). It loops through idle, finding a pulse, a 25 s live reading and the readout, and acts on the demo, readout and restart controls. On a real iPhone the app always uses Bluetooth.

## Project layout

| | |
| --- | --- |
| `project.yml` | [XcodeGen](https://github.com/yonaskolb/XcodeGen) spec. After adding or removing files run `xcodegen generate`. |
| `CARDioCompanion/Model/CardProtocol.swift` | The Bluetooth UUIDs, telemetry frame and commands (documented in the firmware's README) |
| `CARDioCompanion/Model/CardTransport.swift` | Bluetooth LE on CoreBluetooth, and the simulated card |
| `CARDioCompanion/Model/CardLink.swift` | Connection upkeep, live values, recording of readings |
| `CARDioCompanion/Model/Session.swift` | Saved readings and the HRV maths |
| `CARDioCompanion/Views/` | The three tabs: Live, History, Card |
| `CARDioCompanionTests/` | Unit tests |

## Tests

```bash
xcodebuild test -project "CARDio Companion.xcodeproj" -scheme "CARDio Companion" -destination "platform=iOS Simulator,name=iPhone 18 Pro Max"
```

Use any simulator you have installed (`xcrun simctl list devices available`).
