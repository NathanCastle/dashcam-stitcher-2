import DashcamCore
import SwiftUI

/// Shows where the vehicle was rocking, and where there was water. Lines up with the tracks above it.
struct ActionStrip: View {
    let scale: Double
    let visible: ClosedRange<Int>
    @Environment(EditorModel.self) private var editor

    static let height = 34.0
    private static let symbolHeight = 13.0
    private static let lineHeight = 2.0
    private static let barWidth = 3.0

    var body: some View {
        let track = editor.actionTrack
        let first = visible.lowerBound, last = min(visible.upperBound, max(editor.project.frameCount, visible.lowerBound))
        // Only the part on screen is drawn, because a long drive is far wider than a canvas can be.
        Canvas { context, size in
            func x(_ frame: Int) -> Double { Double(frame - first) * scale }
            drawWater(track.water.filter { $0.upperBound > first && $0.lowerBound < last }, in: &context, x: x)
            drawMovement(track.movement, frames: first..<last, in: &context, size: size, x: x)
        }
        .frame(width: max(1, Double(last - first) * scale), height: Self.height)
        .background(.quaternary.opacity(0.3))
        .offset(x: Double(first) * scale)
        .accessibilityElement()
        .accessibilityLabel("Action")
        .accessibilityValue("\(track.moments.count) moments")
        .accessibilityAdjustableAction { editor.jumpToAction(forward: $0 == .increment) }
    }

    private func drawWater(_ stretches: [Range<Int>], in context: inout GraphicsContext, x: (Int) -> Double) {
        var free = -Double.infinity
        for stretch in stretches {
            let line = CGRect(
                x: x(stretch.lowerBound), y: Self.symbolHeight,
                width: max(2, Double(stretch.count) * scale), height: Self.lineHeight)
            context.fill(Path(line), with: .color(.blue))
            // Zoomed out, symbols would pile up. The lines still show everything.
            guard line.minX >= free else { continue }
            let symbol = context.resolve(Text(Image(systemName: "drop.fill")).font(.system(size: 9)).foregroundStyle(.blue))
            context.draw(symbol, at: CGPoint(x: line.minX, y: Self.symbolHeight / 2), anchor: .leading)
            free = line.minX + Self.symbolHeight
        }
    }

    private func drawMovement(
        _ spans: [ActionSpan], frames: Range<Int>, in context: inout GraphicsContext, size: CGSize, x: (Int) -> Double
    ) {
        let count = Int((size.width / Self.barWidth).rounded(.up))
        guard count > 0, !frames.isEmpty else { return }
        // Spans are in order, so skip straight to the ones on screen.
        var index = spans.partitionIndex { $0.end > frames.lowerBound }
        var bars = Array(repeating: 0.0, count: count)
        while index < spans.count, spans[index].start < frames.upperBound {
            let span = spans[index]
            let low = min(max(0, Int(x(span.start) / Self.barWidth)), count - 1)
            let high = min(max(low, Int((x(span.end) / Self.barWidth).rounded(.up)) - 1), count - 1)
            // Several can share a bar when zoomed out. The strongest one shows.
            for bar in low...high { bars[bar] = max(bars[bar], span.level) }
            index += 1
        }
        let room = size.height - Self.symbolHeight - Self.lineHeight - 2
        for (bar, level) in bars.enumerated() where level > 0 {
            let height = max(2, room * level)
            context.fill(
                Path(CGRect(x: Double(bar) * Self.barWidth, y: size.height - height, width: Self.barWidth - 0.5, height: height)),
                with: .color(.orange.opacity(0.3 + 0.7 * level)))
        }
    }
}

/// How far looking through the footage has got. Stays put while the timeline scrolls.
struct ActionProgress: View {
    @Environment(EditorModel.self) private var editor

    var body: some View {
        if let text {
            Text(text)
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.regularMaterial, in: .capsule)
                .allowsHitTesting(false)
        }
    }

    private var text: String? {
        switch editor.action.status {
        case .waiting: nil
        case .measuring(let done, let total): "Finding rough driving, \(done) of \(total)"
        case .spotting(let done, let total): "Finding water, \(done) of \(total)"
        case .finished(let failed): failed == 0 ? nil : "\(failed) \(failed == 1 ? "clip" : "clips") couldn’t be checked"
        }
    }
}

private extension Array {
    /// The first index where the test passes, in an array where everything after it passes too.
    func partitionIndex(where test: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if test(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
