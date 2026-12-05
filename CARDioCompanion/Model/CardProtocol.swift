import Foundation

// The card's Bluetooth LE interface (firmware 2.0 and later).
// The authoritative description lives in the firmware's README.

enum CardGATT {
    /// The CARDio service. The card advertises it, so it's what the app scans for.
    static let service = "49D50001-1061-4B7E-B4F6-D6EAB3D3C6CA"
    /// Notify: one telemetry frame every 40 ms while the sensor runs, every 200 ms otherwise.
    static let telemetry = "49D50002-1061-4B7E-B4F6-D6EAB3D3C6CA"
    /// Write: commands.
    static let command = "49D50003-1061-4B7E-B4F6-D6EAB3D3C6CA"
    /// Standard Device Information service and its Firmware Revision String.
    static let deviceInformation = "180A"
    static let firmwareRevision = "2A26"
}

/// The card the app is connected to.
struct CardInfo: Equatable {
    var name: String
    var fw: String
}

enum CardState: String {
    case boot, idle, acquiring, live, readout, parked, error, demo
    case unknown
}

/// One telemetry frame.
struct CardFrame: Equatable {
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

extension CardFrame {
    static let version: UInt8 = 1
    static let headerSize = 18

    /// In the order of the firmware's `ble::State`.
    private static let stateNames = ["boot", "idle", "acquiring", "live", "readout", "parked", "error", "demo"]

    /// Decodes a telemetry notification. Little-endian:
    ///
    ///     0  u8   version (1)          10  u16  SpO2 × 10
    ///     1  u8   state                12  u16  perfusion × 100
    ///     2  u8   flags: bit 0 thumb   14  u16  beat interval, ms (0 = no beat)
    ///             on, bit 1 locked     16  u8   progress to a lock, 0–100
    ///     3  u8   sequence number      17  u8   n, wave samples that follow
    ///     4  u32  card uptime, ms      18  i16 × n  pulse wave (100 Hz)
    ///     8  u16  BPM × 10
    static func decode(_ data: Data) -> CardFrame? {
        let b = [UInt8](data)
        guard b.count >= headerSize, b[0] == version else { return nil }
        let count = Int(b[17])
        guard b.count >= headerSize + 2 * count else { return nil }

        func u16(_ i: Int) -> Int { Int(b[i]) | (Int(b[i + 1]) << 8) }
        func i16(_ i: Int) -> Int { Int(Int16(bitPattern: UInt16(u16(i)))) }

        let ms = u16(4) | (u16(6) << 16)
        let state = Int(b[1]) < stateNames.count ? stateNames[Int(b[1])] : "unknown"
        let wave = (0..<count).map { i16(headerSize + 2 * $0) }
        return CardFrame(ms: ms, st: state,
                         f: Int(b[2] & 1), lk: Int((b[2] >> 1) & 1),
                         bpm: Double(u16(8)) / 10, spo2: Double(u16(10)) / 10,
                         pi: Double(u16(12)) / 100, pr: Double(b[16]) / 100,
                         ibi: Double(u16(14)), w: wave)
    }
}

enum CardCommand: Equatable {
    case demo(bpm: Int)             // 0 stops the demo
    case readout(bpm: Int)
    case reboot

    /// Opcode, then an optional little-endian u16 argument.
    var data: Data {
        switch self {
        case .demo(let bpm): return Self.pack(1, bpm)
        case .readout(let bpm): return Self.pack(2, bpm)
        case .reboot: return Data([3])
        }
    }

    private static func pack(_ opcode: UInt8, _ value: Int) -> Data {
        let v = UInt16(clamping: value)
        return Data([opcode, UInt8(v & 0xFF), UInt8(v >> 8)])
    }
}
