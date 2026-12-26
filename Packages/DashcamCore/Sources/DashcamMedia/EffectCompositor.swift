import AVFoundation
import CoreImage
import CoreText
import DashcamCore
import Synchronization

extension Region {
    func rect(in frame: CGRect) -> CGRect {
        CGRect(
            x: frame.minX + x * frame.width, y: frame.minY + y * frame.height,
            width: width * frame.width, height: height * frame.height)
    }
}

/// A grade as a table that the graphics processor can look colours up in.
struct ColorCube: Sendable {
    private static let size = 33
    private let table: Data

    /// The most recently used last.
    private static let recent = Mutex<[(grade: ColorGrade, cube: ColorCube)]>([])

    /// Made when a frame first needs it, because a long edit has many grades and only one or two show at a time.
    static func cached(_ grade: ColorGrade) -> ColorCube {
        recent.withLock { recent in
            let found = recent.firstIndex { $0.grade == grade }.map { recent.remove(at: $0).cube }
            let cube = found ?? ColorCube(grade)
            recent.append((grade, cube))
            // Enough for a few pictures at once, in the preview and an export together.
            if recent.count > 8 { recent.removeFirst() }
            return cube
        }
    }

    private init(_ grade: ColorGrade) {
        table = grade.cube(size: Self.size).withUnsafeBytes { Data($0) }
    }

    func apply(to image: CIImage) -> CIImage {
        image.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": Self.size, "inputCubeData": table])
    }
}

/// Straightens a picture that's already in place. It only moves things outwards from the lens's middle, where the
/// size stays the same.
struct LensWarp: Sendable {
    /// Compiled when first used, because packages can't build Core Image kernels ahead of time.
    private static let kernel = try? CIKernel.kernels(withMetalString: """
        #include <CoreImage/CoreImage.h>
        using namespace metal;
        [[stitchable]] float2 straighten(float2 middle, float bend, coreimage::destination output) {
            float2 offset = output.coord() - middle;
            float slope = length(offset) * bend;
            return middle + offset * (slope > 0.0001 ? atan(slope) / slope : 1.0);
        }
        """).first as? CIWarpKernel

    /// In output pixels from the top left.
    let middle: CGPoint
    /// Radians per output pixel at the middle.
    let bend: Double
    /// Where the whole picture is before straightening, including the parts that end up outside the frame.
    let picture: CGRect

    /// Shows a straightened picture in `frame`, both measured from the bottom left.
    func apply(to image: CIImage, frame: CGRect, height: Double) -> CIImage {
        let source = image.extent
        // Sources are never further from the middle than where they end up.
        let area = frame.union(CGRect(x: middle.x, y: height - middle.y, width: 0, height: 0))
        return Self.kernel?.apply(
            extent: frame, roiCallback: { _, _ in area.insetBy(dx: -2, dy: -2).intersection(source) },
            image: image.clampedToExtent(), arguments: [CIVector(x: middle.x, y: height - middle.y), bend])
            ?? image.cropped(to: frame)
    }

    /// Core Image takes a picture from this kernel to cover everything, even once cropped, so putting it over another
    /// the usual way hides the other one completely. A mask doesn't have that problem.
    static func layer(_ image: CIImage, in frame: CGRect, over background: CIImage) -> CIImage {
        image.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: background,
            kCIInputMaskImageKey: CIImage(color: .white).cropped(to: frame),
        ])
    }
}

/// What `EffectCompositor` draws for one slice. Rectangles are in output pixels from the top left.
final class EffectInstruction: NSObject, AVVideoCompositionInstructionProtocol, Sendable {
    struct Picture: Sendable {
        let trackID: CMPersistentTrackID
        let transform: CGAffineTransform
        let frame: CGRect
        let lens: LensWarp?
        let blur: CGRect?
        let colors: ColorGrade?
        /// Set to clean up noise, which needs the frames before and after.
        let noise: FrameSource?
    }

    enum Drawing: Sendable {
        case blur(CGRect)
        case block(CGRect)
        case image(CGImage, CGRect)
    }

    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = false
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    /// From back to front.
    let pictures: [Picture]
    let annotations: [Drawing]

    /// Only these cameras are decoded.
    var requiredSourceTrackIDs: [NSValue]? { pictures.map { NSNumber(value: $0.trackID) } }

    init(timeRange: CMTimeRange, pictures: [Picture], annotations: [Drawing]) {
        self.timeRange = timeRange
        self.pictures = pictures
        self.annotations = annotations
    }
}

/// Lays out the cameras like AVFoundation's own compositor, then adjusts colours and adds blurs, blocks and text.
final class EffectCompositor: NSObject, AVVideoCompositing, Sendable {
    enum Failure: Error { case noBuffer }

    private struct Job: Sendable {
        let request: AVAsynchronousVideoCompositionRequest
        let batch: Int
    }

    /// Frames that need their neighbours, which have to be drawn in order.
    private let jobs: AsyncStream<Job>.Continuation
    private let reducer = NoiseReducer()
    /// Goes up when AVFoundation no longer wants the frames it has asked for.
    private let batch = Mutex(0)

    override init() {
        let (waiting, jobs) = AsyncStream.makeStream(of: Job.self)
        self.jobs = jobs
        super.init()
        Task(priority: .userInitiated) { [weak self] in
            for await job in waiting { await self?.drawInOrder(job) }
        }
    }

    deinit { jobs.finish() }

    private static let pixels: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange],
        kCVPixelBufferMetalCompatibilityKey as String: true,
    ]
    var sourcePixelBufferAttributes: [String: any Sendable]? { Self.pixels }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { Self.pixels }

    /// Everything is Rec. 709 in and out, so converting colours would only cost time.
    private let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func cancelAllPendingVideoCompositionRequests() { batch.withLock { $0 += 1 } }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        let instruction = request.videoCompositionInstruction as? EffectInstruction
        if instruction?.pictures.contains(where: { $0.noise != nil }) == true {
            jobs.yield(Job(request: request, batch: batch.withLock(\.self)))
        } else {
            finish(request, cleaned: [:])
        }
    }

    private func drawInOrder(_ job: Job) async {
        guard job.batch == batch.withLock(\.self), let instruction = job.request.videoCompositionInstruction as? EffectInstruction
        else { return job.request.finishCancelledRequest() }
        var cleaned: [CMPersistentTrackID: VideoFrame] = [:]
        for picture in instruction.pictures {
            guard let source = picture.noise, let buffer = job.request.sourceFrame(byTrackID: picture.trackID) else { continue }
            let frame = VideoFrame(buffer: buffer, time: job.request.compositionTime + source.shift)
            cleaned[picture.trackID] = await reducer.clean(frame, of: source, track: picture.trackID)
        }
        // Frames are large, so let go of each one straight away.
        autoreleasepool { finish(job.request, cleaned: cleaned) }
    }

    /// - Parameter cleaned: Pictures to use in place of the originals, by track.
    private func finish(_ request: AVAsynchronousVideoCompositionRequest, cleaned: [CMPersistentTrackID: VideoFrame]) {
        guard let instruction = request.videoCompositionInstruction as? EffectInstruction,
              let output = request.renderContext.newPixelBuffer()
        else { return request.finish(with: Failure.noBuffer) }
        let bounds = CGRect(origin: .zero, size: request.renderContext.size)

        var image = CIImage(color: .black).cropped(to: bounds)
        var colorSpace: CFTypeRef?
        for picture in instruction.pictures {
            guard let source = request.sourceFrame(byTrackID: picture.trackID) else { continue }
            colorSpace = colorSpace ?? CVBufferCopyAttachment(source, kCVImageBufferCGColorSpaceKey, nil)
            let placed = draw(source, cleaned: cleaned[picture.trackID]?.buffer, as: picture, height: bounds.height)
            image = picture.lens == nil
                ? placed.composited(over: image) : LensWarp.layer(placed, in: placed.extent, over: image)
        }
        for annotation in instruction.annotations {
            switch annotation {
            case .blur(let rect):
                image = blur(rect.flipped(in: bounds.height), of: image, strength: bounds.height)
            case .block(let rect):
                image = CIImage(color: .black).cropped(to: rect.flipped(in: bounds.height)).composited(over: image)
            case .image(let label, let rect):
                let place = rect.flipped(in: bounds.height)
                image = CIImage(cgImage: label, options: [.colorSpace: NSNull()])
                    .transformed(by: .init(translationX: place.minX.rounded(), y: place.minY.rounded()))
                    .composited(over: image)
            }
        }
        context.render(image, to: output, bounds: bounds, colorSpace: nil)
        // New buffers don't say this, and without it the player shows the whole picture darker.
        if let colorSpace { CVBufferSetAttachment(output, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate) }
        request.finish(withComposedVideoFrame: output)
    }

    private func draw(
        _ source: CVPixelBuffer, cleaned: CVPixelBuffer?, as picture: EffectInstruction.Picture, height: Double
    ) -> CIImage {
        var raw = CIImage(cvPixelBuffer: cleaned ?? source, options: [.colorSpace: NSNull()])
        // The noise filter may only handle smaller pictures.
        let width = Double(CVPixelBufferGetWidth(source))
        if raw.extent.width != width {
            raw = raw.transformed(by: .init(
                scaleX: width / raw.extent.width, y: Double(CVPixelBufferGetHeight(source)) / raw.extent.height))
        }
        // Core Image measures from the bottom left, and layouts from the top left.
        let transform = CGAffineTransform(scaleX: 1, y: -1)
            .concatenating(.init(translationX: 0, y: raw.extent.height))
            .concatenating(picture.transform)
            .concatenating(.init(scaleX: 1, y: -1))
            .concatenating(.init(translationX: 0, y: height))
        let frame = picture.frame.flipped(in: height).roundedToPixels
        // Straightening comes last, so it needs the whole picture until then.
        let area = picture.lens?.picture.flipped(in: height).roundedToPixels ?? frame
        // Extending the edges first keeps the outermost pixels solid.
        var placed = raw.clampedToExtent().transformed(by: transform, highQualityDownsample: true).cropped(to: area)
        if let colors = picture.colors { placed = ColorCube.cached(colors).apply(to: placed) }
        if let stamp = picture.blur { placed = blur(stamp.flipped(in: height), of: placed, strength: area.height) }
        return picture.lens?.apply(to: placed, frame: frame, height: height) ?? placed
    }

    /// Strong enough that a stamp's letters, about 3% of the picture's height, leave no shapes behind.
    private func blur(_ area: CGRect, of image: CIImage, strength height: Double) -> CIImage {
        let area = area.integral.intersection(image.extent)
        guard !area.isEmpty else { return image }
        return image.clampedToExtent()
            .applyingGaussianBlur(sigma: height * 0.022)
            // Any transparency here would let the original show through.
            .settingAlphaOne(in: area)
            .cropped(to: area)
            .composited(over: image)
    }
}

private extension CGRect {
    func flipped(in height: Double) -> CGRect {
        CGRect(x: minX, y: height - maxY, width: width, height: self.height)
    }

    var roundedToPixels: CGRect {
        let (left, bottom) = (minX.rounded(), minY.rounded())
        return CGRect(x: left, y: bottom, width: maxX.rounded() - left, height: maxY.rounded() - bottom)
    }
}

/// White text on a translucent dark background, so it reads over any footage.
enum TextLabel {
    static func image(_ text: String, size: CGSize) -> CGImage? {
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard !text.allSatisfy(\.isWhitespace), width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.itur_709),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let radius = min(bounds.width, bounds.height) * 0.15
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.setFillColor(CGColor(gray: 0, alpha: 0.6))
        context.fillPath()

        let padding = min(bounds.width, bounds.height) * 0.12
        let area = bounds.insetBy(dx: padding, dy: padding)
        let lines = largestLines(text, fitting: area.size)
        let lineHeight = lines.first.map(Self.height) ?? 0
        var baseline = area.midY + lineHeight * Double(lines.count) / 2
        for line in lines {
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            context.textPosition = CGPoint(x: area.midX - width / 2, y: baseline - ascent)
            CTLineDraw(line, context)
            baseline -= lineHeight
        }
        return context.makeImage()
    }

    private static func height(_ line: CTLine) -> Double {
        var ascent: CGFloat = 0, descent: CGFloat = 0
        _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        return ascent + descent
    }

    /// The largest type that fits without wrapping, so only the user's own line breaks count.
    private static func largestLines(_ text: String, fitting size: CGSize) -> [CTLine] {
        func lines(_ pointSize: Double) -> [CTLine] {
            let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, pointSize, nil) ?? CTFont("Helvetica-Bold" as CFString, size: pointSize)
            let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: CGColor(gray: 1, alpha: 1)] as CFDictionary
            return text.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line in
                CFAttributedStringCreate(nil, String(line) as CFString, attributes).map(CTLineCreateWithAttributedString)
            }
        }
        // Text grows in proportion to its point size, so one measurement is enough.
        let sample = lines(100)
        let width = sample.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max() ?? 0
        let height = (sample.first.map(height) ?? 0) * Double(sample.count)
        guard width > 0, height > 0 else { return [] }
        return lines(100 * min(size.width / width, size.height / height))
    }
}
