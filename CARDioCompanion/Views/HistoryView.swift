import Charts
import SwiftUI

struct HistoryView: View {
    @Environment(CardLink.self) private var link

    var body: some View {
        NavigationStack {
            Group {
                if link.sessions.sessions.isEmpty {
                    ContentUnavailableView("No readings yet", systemImage: "heart.text.square",
                                           description: Text("Hold your thumb on the card until the heart rate locks. Each reading is saved here when you lift it."))
                } else {
                    List {
                        ForEach(link.sessions.sessions) { session in
                            NavigationLink(value: session.id) { SessionRow(session: session) }
                                .listRowBackground(Theme.card)
                        }
                        .onDelete { offsets in
                            let doomed = offsets.map { link.sessions.sessions[$0] }
                            doomed.forEach(link.sessions.delete)
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Theme.background)
            .navigationTitle("History")
            .navigationDestination(for: UUID.self) { id in
                if let session = link.sessions.sessions.first(where: { $0.id == id }) {
                    SessionDetailView(session: session)
                }
            }
        }
    }
}

private struct SessionRow: View {
    var session: Session

    var body: some View {
        HStack(spacing: 14) {
            Text("\(Int(session.averageBpm.rounded()))")
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.rateColor(session.averageBpm))
                .frame(width: 58, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(session.start, format: .dateTime.weekday().day().month().hour().minute())
                        .font(.subheadline.weight(.medium))
                    if session.isDemo {
                        Text("DEMO")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.gray.opacity(0.3), in: Capsule())
                    }
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts = ["BPM avg", "\(Int(session.duration.rounded())) s"]
        if let spo2 = session.averageSpo2 { parts.append("SpO2 \(Int(spo2.rounded()))%") }
        return parts.joined(separator: " · ")
    }
}

struct SessionDetailView: View {
    var session: Session

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Grid(horizontalSpacing: 14, verticalSpacing: 14) {
                    GridRow {
                        MetricTile(title: "Average", value: "\(Int(session.averageBpm.rounded()))", unit: "BPM",
                                   icon: "heart.fill", tint: Theme.rateColor(session.averageBpm),
                                   caption: "Range \(Int(session.minBpm.rounded()))–\(Int(session.maxBpm.rounded()))")
                        MetricTile(title: "Blood oxygen",
                                   value: session.averageSpo2.map { "\(Int($0.rounded()))" } ?? "--", unit: "%",
                                   icon: "lungs.fill", tint: Theme.oxygen, caption: "SpO2 estimate")
                    }
                    GridRow {
                        MetricTile(title: "Variability", value: session.rmssd.map { "\(Int($0.rounded()))" } ?? "--",
                                   unit: "ms", icon: "arrow.left.and.right", tint: Theme.variability, caption: "HRV (RMSSD)")
                        MetricTile(title: "Duration", value: "\(Int(session.duration.rounded()))", unit: "s",
                                   icon: "timer", tint: .orange, caption: session.cardName)
                    }
                }

                Panel {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Heart rate")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Chart(session.samples, id: \.t) { sample in
                            LineMark(x: .value("Seconds", sample.t), y: .value("BPM", sample.bpm))
                                .interpolationMethod(.monotone)
                                .foregroundStyle(Theme.rateColor(session.averageBpm))
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        .chartXAxisLabel("Seconds")
                        .frame(height: 180)
                    }
                }

                if session.averageSpo2 != nil {
                    Panel {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Blood oxygen")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Chart(session.samples.filter { $0.spo2 != nil }, id: \.t) { sample in
                                LineMark(x: .value("Seconds", sample.t), y: .value("SpO2", sample.spo2 ?? 0))
                                    .interpolationMethod(.monotone)
                                    .foregroundStyle(Theme.oxygen)
                            }
                            .chartYScale(domain: 85...100)
                            .chartXAxisLabel("Seconds")
                            .frame(height: 140)
                        }
                    }
                }

                Text("CARDio is a business card, not a medical device. Don't use these numbers for health decisions.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle(session.start.formatted(date: .abbreviated, time: .shortened))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: session.csv, preview: SharePreview("CARDio reading"))
        }
    }
}
