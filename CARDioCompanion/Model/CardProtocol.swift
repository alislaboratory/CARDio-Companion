import Foundation

// The JSON protocol spoken over the card's WebSocket (ws://<card>/ws).
// The authoritative description lives in the firmware's README.

/// What the card says about itself on connect (`hello`) and every 5 s (`info`).
struct CardInfo: Decodable, Equatable {
    var fw: String
    var name: String
    var host: String
    var link: String      // "station" or "ap"
    var ssid: String      // network the card is on (its own name in AP mode)
    var saved: String     // saved network, "" if none
    var ip: String
    var rssi: Int
    var rate: Int         // pulse-wave samples per second
    var up: Int           // uptime in seconds

    var isAccessPoint: Bool { link == "ap" }
}

enum CardState: String {
    case boot, idle, acquiring, live, readout, parked, error, demo
    case unknown
}

/// One telemetry frame.
struct CardFrame: Decodable, Equatable {
    var ms: Int
    var st: String
    var f: Int
    var lk: Int
    var bpm: Double
    var spo2: Double
    var pi: Double
    var pr: Double
    var ibi: Double
    var w: [Int]

    var state: CardState { CardState(rawValue: st) ?? .unknown }
    var fingerOn: Bool { f != 0 }
    var locked: Bool { lk != 0 }
}

/// The card's answer after it was sent Wi-Fi credentials.
struct WifiResult: Decodable, Equatable {
    var ok: Bool
    var ssid: String?
    var ip: String?
    var reason: String?
}

enum CardMessage: Equatable {
    case hello(CardInfo)
    case info(CardInfo)
    case frame(CardFrame)
    case wifi(WifiResult)

    private struct Envelope: Decodable { var t: String }

    static func decode(_ data: Data) -> CardMessage? {
        let decoder = JSONDecoder()
        guard let type = try? decoder.decode(Envelope.self, from: data).t else { return nil }
        switch type {
        case "d": return (try? decoder.decode(CardFrame.self, from: data)).map(CardMessage.frame)
        case "hello": return (try? decoder.decode(CardInfo.self, from: data)).map(CardMessage.hello)
        case "info": return (try? decoder.decode(CardInfo.self, from: data)).map(CardMessage.info)
        case "wifi": return (try? decoder.decode(WifiResult.self, from: data)).map(CardMessage.wifi)
        default: return nil
        }
    }
}

enum CardCommand {
    case demo(bpm: Int)             // 0 stops the demo
    case readout(bpm: Int)
    case wifi(ssid: String, password: String)
    case forgetWifi
    case reboot

    var json: Data {
        let object: [String: Any]
        switch self {
        case .demo(let bpm): object = ["cmd": "demo", "bpm": bpm]
        case .readout(let bpm): object = ["cmd": "readout", "bpm": bpm]
        case .wifi(let ssid, let password): object = ["cmd": "wifi", "ssid": ssid, "pass": password]
        case .forgetWifi: object = ["cmd": "forget"]
        case .reboot: object = ["cmd": "reboot"]
        }
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }
}
