import XCTest
@testable import CARDio_Companion

final class ProtocolTests: XCTestCase {
    private func bytes(_ hex: String) -> Data {
        var data = Data()
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            data.append(UInt8(hex[i..<j], radix: 16)!)
            i = j
        }
        return data
    }

    func testDecodesTelemetryFrameFromTheCard() throws {
        // Captured from a card running firmware 2.0.0 in demo mode at 72 BPM, on a beat.
        let data = bytes("0107031334060400d002d403c8004103640470fe73fe77fe7efe")
        let frame = try XCTUnwrap(CardFrame.decode(data))
        XCTAssertEqual(frame.state, .demo)
        XCTAssertTrue(frame.fingerOn)
        XCTAssertTrue(frame.locked)
        XCTAssertEqual(frame.ms, 263_732)
        XCTAssertEqual(frame.bpm, 72)
        XCTAssertEqual(frame.spo2, 98)
        XCTAssertEqual(frame.pi, 2)
        XCTAssertEqual(frame.ibi, 833)
        XCTAssertEqual(frame.pr, 1)
        XCTAssertEqual(frame.w, [-400, -397, -393, -386])
    }

    func testIdleFrameWithoutWave() throws {
        let data = bytes("0101000510270000" + "0000" + "0000" + "0000" + "0000" + "00" + "00")
        let frame = try XCTUnwrap(CardFrame.decode(data))
        XCTAssertEqual(frame.state, .idle)
        XCTAssertFalse(frame.fingerOn)
        XCTAssertFalse(frame.locked)
        XCTAssertEqual(frame.ms, 10_000)
        XCTAssertEqual(frame.bpm, 0)
        XCTAssertEqual(frame.w, [])
    }

    func testRejectsBadFrames() {
        let good = bytes("0107031334060400d002d403c8004103640470fe73fe77fe7efe")
        XCTAssertNil(CardFrame.decode(Data()))
        XCTAssertNil(CardFrame.decode(good.prefix(17)))            // shorter than the header
        XCTAssertNil(CardFrame.decode(good.prefix(good.count - 1))) // fewer samples than it says
        var future = good
        future[0] = 2                                               // a protocol version this app doesn't know
        XCTAssertNil(CardFrame.decode(future))
        var mystery = good
        mystery[1] = 42                                             // a state this app doesn't know
        XCTAssertEqual(CardFrame.decode(mystery)?.state, .unknown)
    }

    func testCommandsEncode() {
        XCTAssertEqual(CardCommand.demo(bpm: 72).data, Data([1, 72, 0]))
        XCTAssertEqual(CardCommand.demo(bpm: 0).data, Data([1, 0, 0]))
        XCTAssertEqual(CardCommand.readout(bpm: 300).data, Data([2, 0x2C, 0x01]))
        XCTAssertEqual(CardCommand.readout(bpm: -5).data, Data([2, 0, 0]))
        XCTAssertEqual(CardCommand.reboot.data, Data([3]))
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
