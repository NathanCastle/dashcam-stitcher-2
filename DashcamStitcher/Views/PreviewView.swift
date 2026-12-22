import DashcamCore
import SwiftUI

/// The finished picture at the playhead, with a draggable mini view.
struct PreviewView: View {
    @Environment(EditorModel.self) private var editor

    var body: some View {
        PlayerSurface(player: editor.player)
            .overlay {
                if editor.currentSegment?.settings.isHidden == true, !editor.isPlaying {
                    Label("Hidden from the video", systemImage: "eye.slash")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.black.opacity(0.75))
                } else if !editor.isPlaying, let mini = visibleMini {
                    MiniHandle(mini: editor.draftMini ?? mini)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .background(.black)
            .clipShape(.rect(cornerRadius: 6))
    }

    /// The mini view at the playhead, or nil when that camera has no footage there.
    private var visibleMini: MiniFrame? {
        guard editor.currentSegment?.settings.showsMini == true else { return nil }
        let frame = min(editor.plan.outputFrame(timelineFrame: editor.playhead), editor.plan.frameCount - 1)
        return editor.plan.slices.first { frame < $0.outputEnd }?.mini
    }
}

private struct MiniHandle: View {
    let mini: MiniFrame
    @Environment(EditorModel.self) private var editor
    @State private var start: MiniFrame?

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            // The handle sits on the corner nearest the middle, where there is room to grow.
            let onLeft = (start ?? mini).x + (start ?? mini).scale / 2 > 0.5
            let onTop = (start ?? mini).y + (start ?? mini).scale / 2 > 0.5
            RoundedRectangle(cornerRadius: 2)
                .strokeBorder(.white.opacity(0.9), lineWidth: 2)
                .contentShape(.rect)
                .gesture(move(in: size))
                .overlay(alignment: Alignment(horizontal: onLeft ? .leading : .trailing, vertical: onTop ? .top : .bottom)) {
                    Circle()
                        .fill(.white)
                        .shadow(radius: 2)
                        .frame(width: 14, height: 14)
                        .padding(10)
                        .contentShape(.rect)
                        .offset(x: onLeft ? -17 : 17, y: onTop ? -17 : 17)
                        .gesture(resize(in: size, onLeft: onLeft, onTop: onTop))
                        .accessibilityLabel("Resize mini view")
                }
                .frame(width: size.width * mini.scale, height: size.height * mini.scale)
                .offset(x: size.width * mini.x, y: size.height * mini.y)
        }
        .coordinateSpace(.named("preview"))
        .help("Drag to move, or drag the dot to resize")
    }

    private func move(in size: CGSize) -> some Gesture {
        DragGesture(coordinateSpace: .named("preview"))
            .onChanged { drag in
                let from = start ?? mini
                start = from
                editor.dragMini(to: MiniFrame(
                    x: from.x + drag.translation.width / size.width,
                    y: from.y + drag.translation.height / size.height, scale: from.scale))
            }
            .onEnded { _ in finish() }
    }

    private func resize(in size: CGSize, onLeft: Bool, onTop: Bool) -> some Gesture {
        DragGesture(coordinateSpace: .named("preview"))
            .onChanged { drag in
                let from = start ?? mini
                start = from
                // Keep the opposite corner still, and stop at the frame's edge.
                let growth = drag.translation.width / size.width * (onLeft ? -1 : 1)
                let anchorX = onLeft ? from.x + from.scale : from.x
                let anchorY = onTop ? from.y + from.scale : from.y
                let roomX = (onLeft ? anchorX : 1 - anchorX) - MiniFrame.margin
                let roomY = (onTop ? anchorY : 1 - anchorY) - MiniFrame.margin
                let scale = min(max(from.scale + growth, MiniFrame.scaleRange.lowerBound),
                                MiniFrame.scaleRange.upperBound, roomX, roomY)
                editor.dragMini(to: MiniFrame(
                    x: onLeft ? anchorX - scale : anchorX, y: onTop ? anchorY - scale : anchorY, scale: scale))
            }
            .onEnded { _ in finish() }
    }

    private func finish() {
        start = nil
        editor.finishDraggingMini()
    }
}
