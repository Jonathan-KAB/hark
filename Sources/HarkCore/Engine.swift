import AVFoundation
import CoreMedia
import Foundation
import Speech

/// One chunk of transcript with its position in the audio, plus the analysis
/// metadata a person adds while working with it.
public struct Segment: Identifiable, Hashable, Codable {
    public var id = UUID()
    public var start: Double
    public var end: Double
    public var text: String
    public var speaker: String = ""
    public var codeIDs: [UUID] = []
    public var memo: String = ""

    public init(start: Double, end: Double, text: String,
                speaker: String = "", codeIDs: [UUID] = [], memo: String = "") {
        self.start = start
        self.end = end
        self.text = text
        self.speaker = speaker
        self.codeIDs = codeIDs
        self.memo = memo
    }

    private enum CodingKeys: String, CodingKey { case id, start, end, text, speaker, codeIDs, memo }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        start = try c.decode(Double.self, forKey: .start)
        end = try c.decode(Double.self, forKey: .end)
        text = try c.decode(String.self, forKey: .text)
        speaker = try c.decodeIfPresent(String.self, forKey: .speaker) ?? ""
        codeIDs = try c.decodeIfPresent([UUID].self, forKey: .codeIDs) ?? []
        memo = try c.decodeIfPresent(String.self, forKey: .memo) ?? ""
    }
}

/// A label applied to segments during qualitative analysis.
public struct Code: Identifiable, Hashable, Codable {
    public var id = UUID()
    public var name: String
    public var colorIndex: Int

    public init(name: String, colorIndex: Int) {
        self.name = name
        self.colorIndex = colorIndex
    }
}

public enum EngineError: LocalizedError {
    case unsupportedLocale(String)
    case noAudioFormat
    case unreadableFile(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedLocale(let id): "On-device transcription doesn't support \(id)."
        case .noAudioFormat: "Couldn't find a compatible audio format for the speech model."
        case .unreadableFile(let name): "Couldn't read audio from \(name)."
        }
    }
}

public enum Engine {
    public static func supportedLocales() async -> [Locale] {
        await SpeechTranscriber.supportedLocales
            .sorted { displayName($0) < displayName($1) }
    }

    public static func defaultLocale() async -> Locale {
        await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) ?? Locale(identifier: "en-US")
    }

    public static func displayName(_ locale: Locale) -> String {
        Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    public static func makeTranscriber(locale: Locale, volatile: Bool) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: volatile ? [.volatileResults] : [],
            attributeOptions: [.audioTimeRange]
        )
    }

    /// Downloads the on-device language model the first time a language is used.
    public static func ensureAssets(for transcriber: SpeechTranscriber, locale: Locale) async throws {
        guard await SpeechTranscriber.supportedLocale(equivalentTo: locale) != nil else {
            throw EngineError.unsupportedLocale(locale.identifier)
        }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
    }

    /// Transcribes an audio or video file. `onSegment` gets each finalized segment
    /// plus overall progress (0...1).
    public static func transcribe(
        url: URL,
        locale: Locale,
        onSegment: @escaping @MainActor (Segment, Double) -> Void
    ) async throws {
        let transcriber = makeTranscriber(locale: locale, volatile: false)
        try await ensureAssets(for: transcriber, locale: locale)

        let (audioURL, cleanup) = try await audioFileURL(for: url)
        defer { cleanup() }

        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: audioURL) }
        catch { throw EngineError.unreadableFile(url.lastPathComponent) }
        let duration = Double(file.length) / file.processingFormat.sampleRate

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collector = Task {
            for try await result in transcriber.results {
                let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let seg = Segment(start: result.range.start.seconds,
                                  end: result.range.end.seconds,
                                  text: text)
                let progress = duration > 0 ? min(seg.end / duration, 1) : 0
                await onSegment(seg, progress)
            }
        }

        try await withTaskCancellationHandler {
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            try await collector.value
        } onCancel: {
            collector.cancel()
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    /// AVAudioFile reads most audio formats directly. For video containers it can't open,
    /// export the audio track to a temporary .m4a first.
    private static func audioFileURL(for url: URL) async throws -> (URL, () -> Void) {
        if (try? AVAudioFile(forReading: url)) != nil { return (url, {}) }

        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw EngineError.unreadableFile(url.lastPathComponent)
        }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("m4a")
        do { try await session.export(to: tmp, as: .m4a) }
        catch { throw EngineError.unreadableFile(url.lastPathComponent) }
        return (tmp, { try? FileManager.default.removeItem(at: tmp) })
    }
}

/// Streams microphone audio into the speech analyzer for live transcription.
public final class LiveTranscriber {
    public init() {}

    private let audioEngine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Error>?
    private var converter: AVAudioConverter?
    private var recording: AVAudioFile?
    private var recordingURL: URL?

    public static func requestMicAccess() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    /// `onResult(text, start, end, isFinal)`: volatile results are provisional and get replaced.
    public func start(
        locale: Locale,
        onResult: @escaping @MainActor (String, Double, Double, Bool) -> Void
    ) async throws {
        let transcriber = Engine.makeTranscriber(locale: locale, volatile: true)
        try await Engine.ensureAssets(for: transcriber, locale: locale)

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw EngineError.noAudioFormat
        }
        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.analyzer = analyzer
        self.continuation = continuation

        resultsTask = Task {
            for try await result in transcriber.results {
                let text = String(result.text.characters)
                await onResult(text, result.range.start.seconds, result.range.end.seconds, result.isFinal)
            }
        }
        try await analyzer.start(inputSequence: stream)

        let input = audioEngine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        converter = AVAudioConverter(from: inFormat, to: target)

        // Keep a copy of the audio so the transcript can be played back afterwards.
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Hark-\(UUID().uuidString)")
            .appendingPathExtension("m4a")
        recording = try? AVAudioFile(
            forWriting: url,
            settings: [AVFormatIDKey: kAudioFormatMPEG4AAC,
                       AVSampleRateKey: inFormat.sampleRate,
                       AVNumberOfChannelsKey: inFormat.channelCount],
            commonFormat: inFormat.commonFormat,
            interleaved: inFormat.isInterleaved)
        recordingURL = recording == nil ? nil : url

        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { [weak self] buffer, _ in
            guard let self else { return }
            try? self.recording?.write(from: buffer)
            guard let out = self.convert(buffer, to: target) else { return }
            continuation.yield(AnalyzerInput(buffer: out))
        }
        audioEngine.prepare()
        try audioEngine.start()
    }

    /// Stops listening and returns the recorded audio file, if one was written.
    @discardableResult
    public func stop() async -> URL? {
        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()
        recording = nil  // closes the file
        let url = recordingURL
        recordingURL = nil
        continuation?.finish()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        _ = try? await resultsTask?.value
        analyzer = nil
        continuation = nil
        resultsTask = nil
        return url
    }

    private func convert(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        guard let converter else { return nil }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 1)
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil ? out : nil
    }
}
