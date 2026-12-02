import SwiftUI

enum Theme {
    static let accent = Color(red: 1.0, green: 0.23, blue: 0.30)
    static let background = Color(red: 0.035, green: 0.04, blue: 0.055)
    static let card = Color(red: 0.09, green: 0.10, blue: 0.13)
    static let oxygen = Color(red: 0.25, green: 0.70, blue: 1.0)
    static let variability = Color(red: 0.62, green: 0.45, blue: 1.0)

    /// The same heart-rate colour scale the card's LEDs use: calm blue for a
    /// slow pulse, through teal and green at rest, to amber and red when fast.
    static func rateColor(_ bpm: Double) -> Color {
        let stops: [(Double, (Double, Double, Double))] = [
            (45, (0.30, 0.50, 1.00)), (60, (0.10, 0.80, 0.85)), (75, (0.25, 0.90, 0.40)),
            (100, (1.00, 0.72, 0.10)), (120, (1.00, 0.42, 0.12)), (140, (1.00, 0.20, 0.25)),
        ]
        guard bpm > stops[0].0 else { return color(stops[0].1) }
        for (lower, upper) in zip(stops, stops.dropFirst()) where bpm <= upper.0 {
            let t = (bpm - lower.0) / (upper.0 - lower.0)
            return color((lower.1.0 + (upper.1.0 - lower.1.0) * t,
                          lower.1.1 + (upper.1.1 - lower.1.1) * t,
                          lower.1.2 + (upper.1.2 - lower.1.2) * t))
        }
        return color(stops[stops.count - 1].1)
    }

    static func rateDescription(_ bpm: Double) -> String {
        switch bpm {
        case ..<60: return "Slow"
        case ..<100: return "Normal resting range"
        case ..<130: return "Elevated"
        default: return "Fast"
        }
    }

    private static func color(_ c: (Double, Double, Double)) -> Color {
        Color(red: c.0, green: c.1, blue: c.2)
    }
}

/// The rounded dark panel most content sits on.
struct Panel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct MetricTile: View {
    var title: String
    var value: String
    var unit: String
    var icon: String
    var tint: Color
    var caption: String?

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value)
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(unit)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                if let caption {
                    Text(caption)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
