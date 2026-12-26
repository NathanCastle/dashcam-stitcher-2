import DashcamCore
import SwiftUI

/// A track for each camera, cut into segments. Dimmed footage isn't in the finished picture.
struct TimelineView: View {
    @Binding var zoom: Double
    @Environment(EditorModel.self) private var editor
    @State private var position = ScrollPosition(edge: .leading)
    @State private var visible = CGRect.zero
    @State private var zoomAtPinchStart: Double?
    @AppStorage("showsAction") private var showsAction = true

    static let rulerHeight = 24.0
    static let headerHeight = 18.0
    /// Tracks get shorter when there are many, so the preview keeps most of the window.
    static func laneHeight(cameras: Int) -> Double { cameras <= 2 ? 54 : max(28, 132 / Double(cameras)) }
    static let inset = 12.0
    private static let maximumScale = 6.0

    var body: some View {
        let scale = scale
        let width = Double(editor.project.frameCount) * scale
        HStack(spacing: 0) {
            trackNames
            ScrollView(.horizontal) {
                ZStack(alignment: .topLeading) {
                    Ruler(scale: scale, visible: visibleFrames(scale))
                    segments(scale)
                    if showsAction {
                        ActionStrip(scale: scale, visible: visibleFrames(scale))
                            .offset(y: Self.rulerHeight + Self.headerHeight + lanesHeight + Self.stripGap)
                    }
                    Playhead(scale: scale, height: Self.rulerHeight + Self.headerHeight + lanesHeight + stripHeight)
                }
                .frame(width: width, alignment: .topLeading)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { editor.scrub(to: Int($0.location.x / scale)) }
                        .onEnded { _ in editor.finishScrubbing() })
                #if os(macOS)
                .overlay {
                    RightClickMenu { SegmentMenuItems(isContextual: true).environment(editor) } onOpen: {
                        editor.stop(at: Int($0.x / scale))
                    }
                }
                #endif
                .padding(.horizontal, Self.inset)
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGRect.self, of: \.visibleRect) { visible = $1 }
            .background { PlaybackFollower(scale: scale, visible: visible, position: $position) }
        }
        .overlay(alignment: .bottomTrailing) {
            if showsAction { ActionProgress().padding(.trailing, 12).padding(.bottom, 4) }
        }
        .frame(height: Self.rulerHeight + Self.headerHeight + lanesHeight + stripHeight + 22)
        .background(.background.secondary)
        .gesture(
            MagnifyGesture()
                .onChanged { pinch in
                    let start = zoomAtPinchStart ?? zoom
                    zoomAtPinchStart = start
                    zoom = min(max(start + log2(pinch.magnification) / 4, 0), 1)
                }
                .onEnded { _ in zoomAtPinchStart = nil })
        .onChange(of: scale) { old, new in
            // Keep the playhead where it is on screen, or bring it to the middle if it was out of view.
            let before = Double(editor.playhead) * old + Self.inset - visible.minX
            let anchor = (0...visible.width).contains(before) ? before : visible.width / 2
            position.scrollTo(x: max(0, Double(editor.playhead) * new + Self.inset - anchor))
        }
    }

    /// Points per frame. Zoom 0 fits everything in the window.
    private var scale: Double {
        let fit = max(visible.width - Self.inset * 2, 100) / Double(max(editor.project.frameCount, 1))
        return fit * pow(max(Self.maximumScale / fit, 1), zoom)
    }

    private func visibleFrames(_ scale: Double) -> ClosedRange<Int> {
        let margin = 200.0
        let low = Int(max(0, visible.minX - Self.inset - margin) / scale)
        return low...max(low, Int((visible.maxX + margin) / scale))
    }

    private var cameras: [Camera] { editor.plan.cameras }
    private var laneHeight: Double { Self.laneHeight(cameras: cameras.count) }
    private var lanesHeight: Double { laneHeight * Double(cameras.count) }
    private static let stripGap = 4.0
    private var stripHeight: Double { showsAction ? ActionStrip.height + Self.stripGap : 0 }

    private var trackNames: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: Self.rulerHeight + Self.headerHeight)
            ForEach(cameras, id: \.self) { camera in
                Text(camera.rawValue)
                    .font(usesLetters ? .headline : .caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .frame(height: laneHeight)
                    .accessibilityLabel(camera.name)
            }
            if showsAction {
                Image(systemName: "bolt.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(height: ActionStrip.height)
                    .padding(.top, Self.stripGap)
                    .help("Action: orange where the vehicle rocks, blue where there’s water")
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
        }
        .frame(width: usesLetters ? 32 : 66)
    }

    private var usesLetters: Bool { cameras.allSatisfy { $0.rawValue.count == 1 } }

    private func segments(_ scale: Double) -> some View {
        let shown = visibleFrames(scale)
        var start = 0
        let placed = editor.project.segments.map { segment in
            defer { start += segment.frameCount }
            return (segment: segment, start: start)
        }
        return ForEach(
            placed.filter { $0.start <= shown.upperBound && $0.start + $0.segment.frameCount >= shown.lowerBound },
            id: \.segment.id
        ) { item in
            SegmentView(segment: item.segment, start: item.start, scale: scale, visible: shown)
                .offset(x: Double(item.start) * scale, y: Self.rulerHeight)
        }
    }
}

private struct SegmentView: View {
    let segment: Segment
    let start: Int
    let scale: Double
    let visible: ClosedRange<Int>
    @Environment(EditorModel.self) private var editor

    var body: some View {
        let width = max(2, Double(segment.frameCount) * scale - 2)
        let isCurrent = editor.currentSegmentID == segment.id
        VStack(spacing: 0) {
            header.frame(width: width, height: TimelineView.headerHeight)
                .background(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
            let laneHeight = TimelineView.laneHeight(cameras: editor.plan.cameras.count)
            ForEach(editor.plan.cameras, id: \.self) { camera in
                Filmstrip(
                    segment: segment, camera: camera, start: start, height: laneHeight, scale: scale, visible: visible)
                    .frame(width: width, height: laneHeight, alignment: .leading)
            }
        }
        .clipShape(.rect(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { editor.move(to: start) }
    }

    private var label: String {
        let time = editor.project.cameraClock(at: start).map { CameraTime.time($0, seconds: true) } ?? ""
        return "Segment, \(time), \(timecode(segment.frameCount))" + (segment.settings.isHidden ? ", hidden" : "")
    }

    private var header: some View {
        HStack(spacing: 4) {
            if segment.settings.isHidden { Image(systemName: "eye.slash") }
            if segment.settings.audio == .muted { Image(systemName: "speaker.slash") }
            if let clock = editor.project.cameraClock(at: start) {
                Text(CameraTime.time(clock, seconds: true)).lineLimit(1).fixedSize()
            }
            Spacer(minLength: 0)
        }
        .font(.caption2)
        .foregroundStyle(editor.currentSegmentID == segment.id ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
        .padding(.horizontal, 6)
    }
}

/// Stills along one camera's track. Only the part on screen is drawn.
private struct Filmstrip: View {
    let segment: Segment
    let camera: Camera
    let start: Int
    let height: Double
    let scale: Double
    let visible: ClosedRange<Int>
    @Environment(EditorModel.self) private var editor

    var body: some View {
        let tileWidth = height * 16 / 9
        let framesPerTile = tileWidth / scale
        let count = Int((Double(segment.frameCount) / framesPerTile).rounded(.up))
        let first = min(max(0, Int(Double(visible.lowerBound - start) / framesPerTile)), count)
        let last = min(max(first, Int(Double(visible.upperBound - start) / framesPerTile) + 1), count)
        ZStack(alignment: .leading) {
            Color.clear
            ForEach(first..<last, id: \.self) { index in
                tile(at: Int(Double(index) * framesPerTile), framesPerTile: framesPerTile)
                    .frame(width: tileWidth, height: height)
                    .offset(x: Double(index) * tileWidth)
            }
        }
        .background(.quaternary.opacity(0.4))
    }

    @ViewBuilder
    private func tile(at frame: Int, framesPerTile: Double) -> some View {
        if let place = editor.project.moment(atSourceFrame: segment.sourceStart + frame),
           let clip = editor.project.moments[place.index].clips[camera],
           place.offset < clip.end, Double(clip.delay) < Double(place.offset) + framesPerTile {
            // A camera that starts partway through the tile shows its first picture.
            let offset = max(place.offset, clip.delay)
            // Round to a coarse step so nearby zoom levels share the same stills.
            let step = max(1, Int(pow(2, log2(framesPerTile / Double(Frames.perSecond)).rounded(.down))))
            ThumbnailView(location: clip.location, second: (offset - clip.delay) / Frames.perSecond / step * step)
                .opacity(isUsed(at: offset, in: editor.project.moments[place.index]) ? 1 : 0.3)
        }
    }

    /// Whether this camera is in the picture, including when it stands in for another one.
    private func isUsed(at offset: Int, in moment: Moment) -> Bool {
        let settings = segment.settings
        if settings.isHidden { return false }
        let picture = settings.picture(available: moment.cameras(at: offset), cameras: editor.plan.cameras)
        return picture?.fullscreen == camera || picture?.mini == camera
    }
}

private struct Ruler: View {
    let scale: Double
    let visible: ClosedRange<Int>
    private static let steps = [1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600]

    var body: some View {
        let pointsPerSecond = scale * Double(Frames.perSecond)
        let step = (Self.steps.first { Double($0) * pointsPerSecond >= 70 } ?? 7200) * Frames.perSecond
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(visible.lowerBound / step...visible.upperBound / step, id: \.self) { index in
                HStack(spacing: 4) {
                    Rectangle().fill(.tertiary).frame(width: 1, height: 10)
                    Text(timecode(index * step)).font(.caption2).foregroundStyle(.secondary).fixedSize()
                }
                .offset(x: Double(index * step) * scale, y: 5)
            }
        }
        .frame(height: TimelineView.rulerHeight)
        .clipped()
        .accessibilityHidden(true)
    }
}

private struct Playhead: View {
    let scale: Double
    let height: Double
    @Environment(EditorModel.self) private var editor

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "arrowtriangle.down.fill").font(.system(size: 11)).frame(height: 10)
            Rectangle().frame(width: 2)
        }
        .foregroundStyle(.primary)
        .frame(width: 14, height: height)
        .offset(x: Double(editor.playhead) * scale - 7)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Scrolls to keep the playhead on screen during playback. Separate so only this updates each frame.
private struct PlaybackFollower: View {
    let scale: Double
    let visible: CGRect
    @Binding var position: ScrollPosition
    @Environment(EditorModel.self) private var editor

    var body: some View {
        Color.clear.onChange(of: editor.playhead) {
            guard editor.isPlaying else { return }
            let x = Double(editor.playhead) * scale + TimelineView.inset
            if x > visible.maxX - 24 || x < visible.minX { position.scrollTo(x: max(0, x - 60)) }
        }
    }
}
