import DashcamCore
import SwiftUI

/// The finished picture at the playhead, with handles for everything that can be moved.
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
                } else if !editor.isPlaying, let slice = editor.shownSlice {
                    // In the order they're drawn, so the one on top is the one that's dragged.
                    ZStack(alignment: .topLeading) {
                        StampHandle(slice: slice)
                        if let mini = slice.mini { MiniHandle(mini: mini) }
                        ForEach(slice.annotations) { AnnotationHandle(annotation: $0) }
                    }
                    .coordinateSpace(.named("preview"))
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .background(.black)
            .clipShape(.rect(cornerRadius: 6))
    }
}

/// Adjusts the stamp blur on the camera that fills the frame. The mini view's blur follows its own camera.
private struct StampHandle: View {
    let slice: RenderPlan.Slice
    @Environment(EditorModel.self) private var editor

    var body: some View {
        if let region = slice.stampBlurs[slice.fullscreen] {
            GeometryReader { geometry in
                let size = geometry.size
                let shown = editor.rendering?.stampFrame(region, in: slice)
                    ?? CGRect(x: region.x, y: region.y, width: region.width, height: region.height)
                // The picture that would put the region there. Straightening makes this different for each region.
                let (width, height) = (shown.width / region.width, shown.height / region.height)
                let picture = CGRect(
                    x: shown.minX - region.x * width, y: shown.minY - region.y * height, width: width, height: height)
                RegionHandle(
                    name: "Stamp Blur", region: region,
                    frame: CGRect(
                        x: picture.minX * size.width, y: picture.minY * size.height,
                        width: picture.width * size.width, height: picture.height * size.height),
                    onChange: { editor.dragStampBlur(of: slice.fullscreen, to: $0) },
                    onEnd: { editor.keepDraft("Move Stamp Blur") },
                    onRemove: { editor.setStampRemoval(.off) })
                    .contextMenu {
                        Button("Reset Position") { editor.resetStampBlur() }
                            .disabled(editor.project.stampRemoval.adjusted.isEmpty)
                        Button("Crop Instead") { editor.setStampRemoval(.crop) }
                        Button("Turn Off") { editor.setStampRemoval(.off) }
                    }
            }
        }
    }
}

private struct AnnotationHandle: View {
    let annotation: Annotation
    @Environment(EditorModel.self) private var editor

    var body: some View {
        GeometryReader { geometry in
            RegionHandle(
                name: annotation.kind.name, region: annotation.region,
                frame: CGRect(origin: .zero, size: geometry.size),
                onChange: { region in editor.previewAnnotation(annotation.id) { $0.region = region } },
                onEnd: { editor.keepDraft("Move \(annotation.kind.name)") },
                onRemove: { editor.removeAnnotation(annotation) })
                .onTapGesture {
                    if case .text = annotation.kind { editor.editText(annotation.id) }
                }
                .contextMenu {
                    if case .text = annotation.kind { Button("Edit Text") { editor.editText(annotation.id) } }
                    Button("Remove", role: .destructive) { editor.removeAnnotation(annotation) }
                }
                // Anchored to the whole layer because offsets don't move a popover's anchor.
                .popover(
                    isPresented: Binding(
                        get: { editor.editingTextID == annotation.id },
                        set: { if !$0, editor.editingTextID == annotation.id { editor.finishEditingText() } }),
                    attachmentAnchor: .rect(.rect(CGRect(
                        x: annotation.region.x * geometry.size.width, y: annotation.region.y * geometry.size.height,
                        width: annotation.region.width * geometry.size.width,
                        height: annotation.region.height * geometry.size.height)))
                ) {
                    TextEditorPopover(annotation: annotation)
                }
        }
    }
}

private struct TextEditorPopover: View {
    let annotation: Annotation
    @Environment(EditorModel.self) private var editor
    @FocusState private var isFocused: Bool
    @State private var text = ""

    var body: some View {
        TextField("Text", text: $text, axis: .vertical)
            .textFieldStyle(.roundedBorder)
            .lineLimit(1...4)
            .frame(width: 260)
            .padding(12)
            .focused($isFocused)
            .onAppear {
                if case .text(let current) = annotation.kind { text = current }
                isFocused = true
            }
            .onChange(of: text) { editor.previewAnnotation(annotation.id) { $0.kind = .text(text) } }
            .onSubmit { editor.finishEditingText() }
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
