import HarkCore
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

    private var task: Task<Void, Never>?
    private let live = LiveTranscriber()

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
            await live.stop()
            volatileText = ""
            status = .done
        }
    }

    private func reset(source: String) {
        segments = []
        volatileText = ""
        progress = 0
        searchText = ""
        sourceName = source
    }

    // MARK: Export

    func copyAll() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Exporter.plainText(segments), forType: .string)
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
