import HarkCore
import AVFoundation
import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

@MainActor @Observable
final class TranscriptionModel {
    static let shared = TranscriptionModel()

    enum Status: Equatable {
        case idle, preparing, transcribing, recording, done
        case failed(String)
    }

    var segments: [Segment] = []
    var volatileText = ""
    var status: Status = .idle
    var progress: Double = 0
    var locales: [Locale] = []
    var localeID = "en-US"
    var sourceName: String?
    var searchText = ""
    var isDropTargeted = false

    // Playback
    var mediaURL: URL?
    var currentTime: Double = 0
    var duration: Double = 0
    var isPlaying = false
    var isScrubbing = false
    /// The recorded mic audio, which lives in a temp file until saved.
    var recordingURL: URL?

    private var task: Task<Void, Never>?
    private let live = LiveTranscriber()
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var timeObserver: Any?

    var isBusy: Bool {
        switch status {
        case .preparing, .transcribing, .recording: true
        default: false
        }
    }

    var locale: Locale { Locale(identifier: localeID) }

    var visibleSegments: [Segment] {
        guard !searchText.isEmpty else { return segments }
        return segments.filter { $0.text.localizedCaseInsensitiveContains(searchText) }
    }

    var hasMedia: Bool { mediaURL != nil }

    /// The segment under the playhead, if playback has started.
    var activeSegmentID: UUID? {
        guard hasMedia, isPlaying || currentTime > 0 else { return nil }
        guard let seg = segments.last(where: { $0.start <= currentTime + 0.05 }) else { return nil }
        // Leave nothing highlighted in long silences after a segment ends.
        return currentTime <= seg.end + 1.5 ? seg.id : nil
    }

    var wordCount: Int {
        segments.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
    }

    func loadLocales() async {
        locales = await Engine.supportedLocales()
        localeID = await Engine.defaultLocale().identifier
    }

    // MARK: File transcription

    func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie, .audiovisualContent]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { transcribe(url) }
    }

    func transcribe(_ url: URL) {
        guard !isBusy else { return }
        reset(source: url.lastPathComponent)
        status = .preparing
        loadMedia(url)
        let locale = self.locale
        task = Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                try await Engine.transcribe(url: url, locale: locale) { seg, progress in
                    self.status = .transcribing
                    self.segments.append(seg)
                    self.progress = progress
                }
                status = Task.isCancelled ? .idle : .done
                progress = 1
            } catch is CancellationError {
                status = .idle
            } catch {
                status = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        if status == .recording { stopRecording(); return }
        task?.cancel()
        task = nil
        status = .idle
    }

    // MARK: Live microphone

    func toggleRecording() {
        status == .recording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        guard !isBusy else { return }
        reset(source: "Microphone · \(Date().formatted(date: .abbreviated, time: .shortened))")
        status = .preparing
        let locale = self.locale
        task = Task {
            guard await LiveTranscriber.requestMicAccess() else {
                status = .failed("Microphone access was denied. Enable it in System Settings → Privacy & Security → Microphone.")
                return
            }
            do {
                try await live.start(locale: locale) { text, start, end, isFinal in
                    if isFinal {
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty { self.segments.append(Segment(start: start, end: end, text: trimmed)) }
                        self.volatileText = ""
                    } else {
                        self.volatileText = text
                    }
                }
                status = .recording
            } catch {
                status = .failed(error.localizedDescription)
            }
        }
    }

    private func stopRecording() {
        Task {
            let url = await live.stop()
            volatileText = ""
            status = .done
            if let url {
                recordingURL = url
                loadMedia(url)
            }
        }
    }

    private func reset(source: String) {
        segments = []
        volatileText = ""
        progress = 0
        searchText = ""
        sourceName = source
        unloadMedia()
        recordingURL = nil
    }

    // MARK: Playback

    private func loadMedia(_ url: URL) {
        mediaURL = url
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        currentTime = 0
        isPlaying = false
        duration = 0
        Task {
            if let d = try? await AVURLAsset(url: url).load(.duration).seconds, d.isFinite {
                duration = d
            }
        }
        if timeObserver == nil {
            timeObserver = player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.05, preferredTimescale: 600), queue: .main
            ) { [weak self] time in
                MainActor.assumeIsolated { self?.tick(time.seconds) }
            }
        }
    }

    private func unloadMedia() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        mediaURL = nil
        currentTime = 0
        duration = 0
        isPlaying = false
    }

    private func tick(_ t: Double) {
        if !isScrubbing, t.isFinite { currentTime = t }
        isPlaying = player.rate != 0
    }

    func togglePlay() {
        guard hasMedia else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if duration > 0, currentTime >= duration - 0.05 { seek(to: 0) }
            player.play()
            isPlaying = true
        }
    }

    func seek(to t: Double, exact: Bool = true) {
        guard hasMedia else { return }
        let clamped = max(0, duration > 0 ? min(t, duration) : t)
        currentTime = clamped
        let time = CMTime(seconds: clamped, preferredTimescale: 600)
        if exact {
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        } else {
            player.seek(to: time)
        }
    }

    func skip(_ delta: Double) { seek(to: currentTime + delta) }

    /// Jump to a segment and start playing from there.
    func play(_ segment: Segment) {
        seek(to: segment.start)
        if !isPlaying { togglePlay() }
    }

    // MARK: Export

    func copyAll() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Exporter.plainText(segments), forType: .string)
    }

    func saveRecording() {
        guard let recordingURL else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Recording \(Date().formatted(.iso8601.year().month().day())).m4a"
        panel.allowedContentTypes = [.mpeg4Audio]
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: recordingURL, to: dest)
        } catch {
            status = .failed("Couldn't save recording: \(error.localizedDescription)")
        }
    }

    func export(_ format: Exporter.Format) {
        let panel = NSSavePanel()
        let base = (sourceName.map { ($0 as NSString).deletingPathExtension } ?? "Transcript")
            .replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(base).\(format.ext)"
        panel.allowedContentTypes = [format.type]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Exporter.render(segments, as: format).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            status = .failed("Couldn't save: \(error.localizedDescription)")
        }
    }
}
