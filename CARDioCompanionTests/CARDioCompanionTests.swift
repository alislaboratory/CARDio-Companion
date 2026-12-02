import XCTest
@testable import CARDio_Companion

final class ProtocolTests: XCTestCase {
    func testDecodesTelemetryFrame() throws {
        let json = #"{"t":"d","ms":12345,"st":"live","f":1,"lk":1,"bpm":72.4,"spo2":97.5,"pi":1.23,"pr":1.00,"ibi":830,"w":[12,-40,155]}"#
        guard case .frame(let frame)? = CardMessage.decode(Data(json.utf8)) else { return XCTFail("not a frame") }
        XCTAssertEqual(frame.state, .live)
        XCTAssertTrue(frame.fingerOn)
        XCTAssertTrue(frame.locked)
        XCTAssertEqual(frame.bpm, 72.4)
        XCTAssertEqual(frame.spo2, 97.5)
        XCTAssertEqual(frame.ibi, 830)
        XCTAssertEqual(frame.w, [12, -40, 155])
    }

    func testDecodesHello() throws {
        let json = #"{"t":"hello","fw":"1.1.0","name":"CARDio-A1B2","host":"cardio-a1b2","link":"ap","ssid":"CARDio-A1B2","saved":"","ip":"192.168.4.1","rssi":0,"rate":100,"up":42}"#
        guard case .hello(let info)? = CardMessage.decode(Data(json.utf8)) else { return XCTFail("not a hello") }
        XCTAssertEqual(info.name, "CARDio-A1B2")
        XCTAssertTrue(info.isAccessPoint)
    }

    func testUnknownStateAndGarbage() {
        let json = #"{"t":"d","ms":1,"st":"new-state","f":0,"lk":0,"bpm":0,"spo2":0,"pi":0,"pr":0,"ibi":0,"w":[]}"#
        guard case .frame(let frame)? = CardMessage.decode(Data(json.utf8)) else { return XCTFail("not a frame") }
        XCTAssertEqual(frame.state, .unknown)
        XCTAssertNil(CardMessage.decode(Data("not json".utf8)))
        XCTAssertNil(CardMessage.decode(Data(#"{"t":"mystery"}"#.utf8)))
    }

    func testCommandsEncode() throws {
        let wifi = try JSONSerialization.jsonObject(with: CardCommand.wifi(ssid: "Home \"5G\"", password: "p@ss word").json) as? [String: Any]
        XCTAssertEqual(wifi?["cmd"] as? String, "wifi")
        XCTAssertEqual(wifi?["ssid"] as? String, "Home \"5G\"")
        XCTAssertEqual(wifi?["pass"] as? String, "p@ss word")
        let demo = try JSONSerialization.jsonObject(with: CardCommand.demo(bpm: 72).json) as? [String: Any]
        XCTAssertEqual(demo?["bpm"] as? Int, 72)
    }
}

final class EndpointTests: XCTestCase {
    func testParsesAddresses() {
        XCTAssertEqual(CardEndpoint.parse(" 192.168.1.20 ")?.target, .address(host: "192.168.1.20", port: 80))
        XCTAssertEqual(CardEndpoint.parse("cardio-a1b2.local:8080")?.target, .address(host: "cardio-a1b2.local", port: 8080))
        XCTAssertEqual(CardEndpoint.parse("ws://localhost:8080/ws")?.target, .address(host: "localhost", port: 8080))
        XCTAssertNil(CardEndpoint.parse(""))
        XCTAssertNil(CardEndpoint.parse("two words"))
        XCTAssertNil(CardEndpoint.parse("host:notaport"))
    }
}

final class HRVTests: XCTestCase {
    func testSteadyRhythmHasNoVariability() {
        XCTAssertEqual(HRV.rmssd(Array(repeating: 800, count: 20)) ?? -1, 0, accuracy: 0.001)
    }

    func testAlternatingIntervals() {
        // Differences are all 40 ms, so RMSSD is 40.
        let intervals = (0..<20).map { $0.isMultiple(of: 2) ? 800.0 : 840.0 }
        XCTAssertEqual(HRV.rmssd(intervals) ?? -1, 40, accuracy: 0.001)
    }

    func testNeedsEnoughBeatsAndIgnoresMissedBeats() {
        XCTAssertNil(HRV.rmssd([800, 810, 790]))
        var intervals = Array(repeating: 800.0, count: 20)
        intervals[10] = 1600  // a missed beat, not variability
        XCTAssertEqual(HRV.rmssd(intervals) ?? -1, 0, accuracy: 0.001)
    }
}

@MainActor
final class RecordingTests: XCTestCase {
    private func frame(locked: Bool, finger: Bool, bpm: Double, ibi: Double = 0) -> CardFrame {
        CardFrame(ms: 0, st: locked ? "live" : "idle", f: finger ? 1 : 0, lk: locked ? 1 : 0,
                  bpm: bpm, spo2: 97, pi: 1.2, pr: 1, ibi: ibi, w: [1, 2, 3])
    }

    func testLiveValuesFollowFrames() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        let link = CardLink(sessions: SessionStore(fileURL: url))
        link.apply(frame(locked: true, finger: true, bpm: 71.8, ibi: 830))
        XCTAssertEqual(link.bpm, 72)
        XCTAssertEqual(link.spo2, 97)
        XCTAssertEqual(link.beatCount, 1)
        XCTAssertNotNil(link.readingStart)
        XCTAssertEqual(link.wave.samples, [1, 2, 3])

        // Too short to keep: lifting the thumb ends the reading without saving.
        link.apply(frame(locked: false, finger: false, bpm: 0))
        XCTAssertNil(link.readingStart)
        XCTAssertTrue(link.sessions.sessions.isEmpty)
    }

    func testSessionStoreRoundTrips() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        let store = SessionStore(fileURL: url)
        let session = Session(start: Date(timeIntervalSince1970: 1_800_000_000), duration: 30,
                              samples: [.init(t: 0, bpm: 70, spo2: 98), .init(t: 1, bpm: 74, spo2: nil)], rmssd: 35)
        store.add(session)
        let reloaded = SessionStore(fileURL: url)
        XCTAssertEqual(reloaded.sessions, [session])
        XCTAssertEqual(session.averageBpm, 72)
        XCTAssertEqual(session.averageSpo2, 98)
        XCTAssertEqual(session.csv, "seconds,bpm,spo2\n0,70.0,98.0\n1,74.0,\n")
    }
}
