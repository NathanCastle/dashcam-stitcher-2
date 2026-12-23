import AVFoundation
import DashcamCore
import Speech

/// Turns a clip's sound into text on this device, in the user's language.
public struct Transcriber: Sendable {
    /// Whether the speech model is on this device. The system shares it between apps.
    public let isInstalled: Bool
    private let locale: Locale

    /// Nil when this device or language isn't supported.
    public init?() async {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else { return nil }
        self.locale = locale
        let identifier = locale.identifier(.bcp47)
        isInstalled = await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == identifier }
    }

    private func module() -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
    }

    /// Downloads the model if it's missing. Needed even when it isn't, because each app has to claim it once.
    public func prepare() async throws {
        try await AssetInventory.assetInstallationRequest(supporting: [module()])?.downloadAndInstall()
    }

    @concurrent
    public func lines(in clip: ClipStore.LoadedClip) async throws -> [SpokenLine] {
        let module = module()
        guard let track = clip.audio, let offset = clip.audioRange?.start.seconds,
              let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { return [] }
        let sound = try await Self.read(track, of: clip.asset, as: format)
        guard !sound.isEmpty else { return [] }

        // Clips are analysed one after another, so keep the model loaded between them.
        let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .utility, modelRetention: .lingering))
        return try await withTaskCancellationHandler {
            async let words = Self.words(from: module)
            let (input, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
            for buffer in sound { feed.yield(buffer) }
            feed.finish()
            do {
                if let end = try await analyzer.analyzeSequence(input) {
                    try await analyzer.finalizeAndFinish(through: end)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
            } catch {
                await analyzer.cancelAndFinishNow()
                throw error
            }
            let lines = SpokenLine.lines(from: try await words)
            try Task.checkCancellation()
            return lines.map { SpokenLine(start: $0.start + offset, end: $0.end + offset, text: $0.text) }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    private static func words(from module: SpeechTranscriber) async throws -> [SpokenLine] {
        var words: [SpokenLine] = []
        for try await result in module.results {
            for run in result.text.runs {
                let range = run.audioTimeRange
                let last = words.last?.end ?? 0
                words.append(SpokenLine(
                    start: range?.start.seconds ?? last, end: range?.end.seconds ?? last,
                    text: String(result.text[run.range].characters)))
            }
        }
        return words
    }

    private static func read(_ track: AVAssetTrack, of asset: AVAsset, as format: AVAudioFormat) async throws -> [AnalyzerInput] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: format.settings)
        nonisolated(unsafe) let source = reader.outputProvider(for: output)
        try reader.start()
        defer { reader.cancelReading() }
        var sound: [AnalyzerInput] = []
        while let sample = try await source.next() {
            try Task.checkCancellation()
            let input = sample.withUnsafeSampleBuffer { sample -> AnalyzerInput? in
                let count = AVAudioFrameCount(sample.numSamples)
                guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return nil }
                buffer.frameLength = count
                let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
                    sample, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList)
                return status == noErr ? AnalyzerInput(buffer: buffer) : nil
            }
            if let input { sound.append(input) }
        }
        if reader.status == .failed { throw reader.error ?? ClipStore.Failure.unavailable }
        return sound
    }
}
