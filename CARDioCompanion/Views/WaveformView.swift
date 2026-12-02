import SwiftUI

/// The live pulse wave: the last five seconds, newest on the right.
struct WaveformView: View {
    var wave: WaveBuffer
    var color: Color
    var active: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !active)) { timeline in
            Canvas { context, size in
                draw(in: &context, size: size, at: timeline.date)
            }
        }
        .accessibilityLabel("Pulse waveform")
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, at _: Date) {
        // Faint grid: one vertical line per second.
        var grid = Path()
        for second in 1..<5 {
            let x = size.width * CGFloat(second) / 5
            grid.move(to: CGPoint(x: x, y: 0))
            grid.addLine(to: CGPoint(x: x, y: size.height))
        }
        grid.move(to: CGPoint(x: 0, y: size.height / 2))
        grid.addLine(to: CGPoint(x: size.width, y: size.height / 2))
        context.stroke(grid, with: .color(.white.opacity(0.06)), lineWidth: 1)

        let samples = wave.samples
        guard samples.count > 1 else {
            var flat = Path()
            flat.move(to: CGPoint(x: 0, y: size.height / 2))
            flat.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            context.stroke(flat, with: .color(color.opacity(0.35)), lineWidth: 2)
            return
        }

        let span = max(wave.high - wave.low, 1)
        let step = size.width / CGFloat(WaveBuffer.capacity - 1)
        let offset = WaveBuffer.capacity - samples.count  // a part-filled buffer hugs the right edge
        func point(_ index: Int) -> CGPoint {
            let normalised = CGFloat((samples[index] - wave.low) / span)
            return CGPoint(x: CGFloat(offset + index) * step,
                           y: size.height * (1 - min(max(normalised, 0.02), 0.98)))
        }

        var line = Path()
        line.move(to: point(0))
        for index in 1..<samples.count { line.addLine(to: point(index)) }

        let style = StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
        let fade = GraphicsContext.Shading.linearGradient(
            Gradient(colors: [color.opacity(0.05), color]),
            startPoint: .zero, endPoint: CGPoint(x: size.width * 0.6, y: 0))

        var glow = context
        glow.addFilter(.blur(radius: 6))
        glow.stroke(line, with: .color(color.opacity(0.5)), style: style)
        context.stroke(line, with: fade, style: style)

        let head = point(samples.count - 1)
        context.fill(Path(ellipseIn: CGRect(x: head.x - 4, y: head.y - 4, width: 8, height: 8)), with: .color(.white))
    }
}
