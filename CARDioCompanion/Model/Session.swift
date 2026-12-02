import Foundation
import Observation

/// One saved reading: from the heart rate locking until the thumb lifts.
struct Session: Codable, Identifiable, Equatable {
    struct Sample: Codable, Equatable {
        var t: Double       // seconds since the start
        var bpm: Double
        var spo2: Double?
    }

    var id = UUID()
    var start: Date
    var duration: TimeInterval
    var samples: [Sample]
    var rmssd: Double?      // heart-rate variability, ms
    var isDemo = false
    var cardName: String?

    var bpmValues: [Double] { samples.map(\.bpm) }
    var averageBpm: Double { bpmValues.isEmpty ? 0 : bpmValues.reduce(0, +) / Double(bpmValues.count) }
    var minBpm: Double { bpmValues.min() ?? 0 }
    var maxBpm: Double { bpmValues.max() ?? 0 }
    var averageSpo2: Double? {
        let values = samples.compactMap(\.spo2)
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    var csv: String {
        var lines = ["seconds,bpm,spo2"]
        for s in samples {
            lines.append(String(format: "%.0f,%.1f,%@", s.t, s.bpm, s.spo2.map { String(format: "%.1f", $0) } ?? ""))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Heart-rate variability maths.
enum HRV {
    /// RMSSD: root mean square of successive differences between beat
    /// intervals (ms). Needs a reasonable run of beats to mean anything.
    /// Pairs that differ by more than 30% are skipped: those are missed or
    /// doubled beats, not variability.
    static func rmssd(_ intervals: [Double], minimumBeats: Int = 10) -> Double? {
        guard intervals.count >= minimumBeats else { return nil }
        var sum = 0.0
        var count = 0
        for (a, b) in zip(intervals, intervals.dropFirst()) {
            guard abs(b - a) <= 0.3 * a else { continue }
            sum += (b - a) * (b - a)
            count += 1
        }
        guard count >= minimumBeats - 2 else { return nil }
        return (sum / Double(count)).squareRoot()
    }
}

/// Saved readings, newest first, kept as a JSON file in the app's documents.
@MainActor
@Observable
final class SessionStore {
    private(set) var sessions: [Session] = []
    @ObservationIgnored private let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL
            ?? URL.documentsDirectory.appendingPathComponent("sessions.json")
        if let data = try? Data(contentsOf: self.fileURL),
           let saved = try? JSONDecoder.sessions.decode([Session].self, from: data) {
            sessions = saved
        }
    }

    func add(_ session: Session) {
        sessions.insert(session, at: 0)
        save()
    }

    func delete(_ session: Session) {
        sessions.removeAll { $0.id == session.id }
        save()
    }

    func deleteAll() {
        sessions.removeAll()
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder.sessions.encode(sessions) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

private extension JSONEncoder {
    static let sessions: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
}

private extension JSONDecoder {
    static let sessions: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
