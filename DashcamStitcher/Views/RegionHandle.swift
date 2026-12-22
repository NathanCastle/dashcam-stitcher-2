import DashcamCore
import SwiftUI

/// An outline to move, resize or remove something drawn on the preview.
struct RegionHandle: View {
    let name: String
    let region: Region
    /// The picture the region belongs to, inside the preview.
    let frame: CGRect
    let onChange: (Region) -> Void
    let onEnd: () -> Void
    let onRemove: () -> Void
    @State private var start: Region?

    var body: some View {
        let from = start ?? region
        // The dot sits on the corner nearest the middle, where there is room to grow.
        let onLeft = from.x + from.width / 2 > 0.5
        let onTop = from.y + from.height / 2 > 0.5
        RoundedRectangle(cornerRadius: 2)
            .strokeBorder(.white.opacity(0.9), lineWidth: 1.5)
            .shadow(color: .black.opacity(0.5), radius: 1)
            .contentShape(.rect)
            .gesture(drag { $0.moved(x: $1, y: $2) })
            .overlay(alignment: onLeft ? .topTrailing : .topLeading) {
                Button("Remove \(name)", systemImage: "xmark.circle.fill", action: onRemove)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.system(size: 15))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.black, .white)
                    .padding(6)
                    .contentShape(.rect)
                    .offset(x: onLeft ? 13 : -13, y: -13)
                    .help("Remove \(name)")
            }
            .overlay(alignment: Alignment(horizontal: onLeft ? .leading : .trailing, vertical: onTop ? .top : .bottom)) {
                Circle()
                    .fill(.white)
                    .shadow(radius: 2)
                    .frame(width: 14, height: 14)
                    .padding(8)
                    .contentShape(.rect)
                    .offset(x: onLeft ? -15 : 15, y: onTop ? -15 : 15)
                    .gesture(drag { $0.resized(left: onLeft, top: onTop, x: $1, y: $2) })
                    .accessibilityLabel("Resize \(name)")
            }
            .frame(width: frame.width * region.width, height: frame.height * region.height)
            .offset(x: frame.minX + frame.width * region.x, y: frame.minY + frame.height * region.y)
            .help("Drag to move, or drag the dot to resize")
    }

    private func drag(_ change: @escaping (Region, Double, Double) -> Region) -> some Gesture {
        DragGesture(coordinateSpace: .named("preview"))
            .onChanged { drag in
                let from = start ?? region
                start = from
                onChange(change(from, drag.translation.width / frame.width, drag.translation.height / frame.height))
            }
            .onEnded { _ in
                start = nil
                onEnd()
            }
    }
}
