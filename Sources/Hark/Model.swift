import AVFoundation
import AppKit
import Foundation
import HarkCore
import Observation
import UniformTypeIdentifiers

extension UTType {
    static let harkProject = UTType(filenameExtension: "hark", conformingTo: .json) ?? .json
}

/// What a `.hark` project file stores.
struct Project: Codable {
    var version = 1
    var sourceName: String?
    var mediaPath: String?
    var localeID: String
    var segments: [Segment]
    var codes: [Code]
}

@MainActor @Observable
final class TranscriptionModel {
    static let shared = TranscriptionModel()

    enum Status: Equatable {
        case idle, preparing, transcribing, recording, done
        case failed(String)
    }

    // Transcript
    var segments: [Segment] = []
    var codes: [Code] = []
    var volatileText = ""
    var status: Status = .idle
    var progress: Double = 0
    var locales: [Locale] = []
    var localeID = "en-US"
    var sourceName: String?

    // UI state (kept here because SwiftUI's @State macro isn't available without Xcode)
    var searchText = ""
    var isDropTargeted = false
    var selectedSegmentID: UUID?
    var sidebarSelection: String? = "all"   // "all" or a code's UUID string
    var showInspector = true
    var renamingCodeID: UUID?
    var renameText = ""

    // Project file
    var projectURL: URL?
    var isDirty = false

    // Playback
    var mediaURL: URL?
    var currentTime: Double = 0
    var duration: Double = 0
    var isPlaying = false
    var isScrubbing = false
    /// The recorded mic audio, which lives in a temp file until saved.
    var recordingURL: URL?

    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored private var textCheckpointID: UUID?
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

    var codeFilter: UUID? {
        guard let sel = sidebarSelection, sel != "all" else { return nil }
        return UUID(uuidString: sel)
    }

    var visibleSegments: [Segment] {
        segments.filter { seg in
            (codeFilter.map { seg.codeIDs.contains($0) } ?? true)
                && (searchText.isEmpty
                    || seg.text.localizedCaseInsensitiveContains(searchText)
                    || seg.speaker.localizedCaseInsensitiveContains(searchText)
                    || seg.memo.localizedCaseInsensitiveContains(searchText))
        }
    }

    var selectedSegment: Segment? {
        selectedSegmentID.flatMap { id in segments.first { $0.id == id } }
    }

    var speakers: [String] {
        var seen = Set<String>()
        return segments.compactMap { s in
            guard !s.speaker.isEmpty, seen.insert(s.speaker).inserted else { return nil }
            return s.speaker
        }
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

    func count(of code: Code) -> Int {
        segments.reduce(0) { $0 + ($1.codeIDs.contains(code.id) ? 1 : 0) }
    }

    func code(_ id: UUID) -> Code? { codes.first { $0.id == id } }

    func loadLocales() async {
        locales = await Engine.supportedLocales()
        if projectURL == nil { localeID = await Engine.defaultLocale().identifier }
    }

    // MARK: Opening & transcription

    func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie, .audiovisualContent, .harkProject]
        panel.allowsMultipleSelection = false
        panel.message = "Choose audio or video to transcribe, or a Hark project"
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        if url.pathExtension.lowercased() == "hark" { openProject(url) } else { transcribe(url) }
    }

    func transcribe(_ url: URL) {
        guard !isBusy, confirmDiscardChanges() else { return }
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
                isDirty = !segments.isEmpty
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
        guard !isBusy, confirmDiscardChanges() else { return }
        reset(source: "Recording \(Date().formatted(date: .abbreviated, time: .shortened))")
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
            isDirty = !segments.isEmpty
            if let url {
                recordingURL = url
                loadMedia(url)
            }
        }
    }

    private func reset(source: String) {
        segments = []
        codes = []
        volatileText = ""
        progress = 0
        searchText = ""
        sidebarSelection = "all"
        selectedSegmentID = nil
        sourceName = source
        projectURL = nil
        isDirty = false
        undoManager?.removeAllActions()
        unloadMedia()
        recordingURL = nil
    }

    // MARK: Selection

    /// Select a segment and move the playhead to it (keeps playing if already playing).
    func select(_ id: UUID?) {
        guard id != selectedSegmentID else { return }
        selectedSegmentID = id
        textCheckpointID = nil
        if let id, let seg = segments.first(where: { $0.id == id }) { seek(to: seg.start) }
    }

    func selectAdjacent(_ offset: Int) {
        let list = visibleSegments
        guard !list.isEmpty else { return }
        guard let current = selectedSegmentID, let i = list.firstIndex(where: { $0.id == current }) else {
            select((offset > 0 ? list.first : list.last)?.id)
            return
        }
        select(list[max(0, min(list.count - 1, i + offset))].id)
    }

    // MARK: Editing

    private func index(_ id: UUID) -> Int? { segments.firstIndex { $0.id == id } }

    /// Record the current state so the next change can be undone with ⌘Z.
    private func checkpoint(_ action: String) {
        let snapshot = (segments, codes)
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { model.restore(snapshot, action) }
        }
        undoManager?.setActionName(action)
        isDirty = true
    }

    private func restore(_ snapshot: ([Segment], [Code]), _ action: String) {
        checkpoint(action) // registers the redo
        segments = snapshot.0
        codes = snapshot.1
        textCheckpointID = nil
        if let sel = selectedSegmentID, index(sel) == nil { selectedSegmentID = nil }
    }

    func setText(_ text: String, for id: UUID) {
        guard let i = index(id), segments[i].text != text else { return }
        // One undo step per editing session on a segment, not per keystroke.
        if textCheckpointID != id {
            checkpoint("Edit Text")
            textCheckpointID = id
        }
        segments[i].text = text
        isDirty = true
    }

    func setSpeaker(_ speaker: String, for id: UUID) {
        guard let i = index(id), segments[i].speaker != speaker else { return }
        checkpoint("Change Speaker")
        segments[i].speaker = speaker
    }

    func setMemo(_ memo: String, for id: UUID) {
        guard let i = index(id), segments[i].memo != memo else { return }
        if textCheckpointID != id {
            checkpoint("Edit Memo")
            textCheckpointID = id
        }
        segments[i].memo = memo
        isDirty = true
    }

    func setStart(_ t: Double, for id: UUID) {
        guard let i = index(id) else { return }
        checkpoint("Change Timing")
        segments[i].start = max(0, min(t, segments[i].end - 0.1))
    }

    func setEnd(_ t: Double, for id: UUID) {
        guard let i = index(id) else { return }
        checkpoint("Change Timing")
        let upper = duration > 0 ? duration : .greatestFiniteMagnitude
        segments[i].end = min(upper, max(t, segments[i].start + 0.1))
    }

    func toggle(code codeID: UUID, on id: UUID) {
        guard let i = index(id) else { return }
        let applying = !segments[i].codeIDs.contains(codeID)
        checkpoint(applying ? "Apply Code" : "Remove Code")
        if applying { segments[i].codeIDs.append(codeID) } else { segments[i].codeIDs.removeAll { $0 == codeID } }
    }

    func delete(_ id: UUID) {
        guard !isBusy, let i = index(id) else { return }
        checkpoint("Delete Segment")
        segments.remove(at: i)
        selectedSegmentID = segments.indices.contains(i) ? segments[i].id : segments.last?.id
    }

    func canMergeWithNext(_ id: UUID) -> Bool {
        guard let i = index(id) else { return false }
        return !isBusy && i + 1 < segments.count
    }

    func mergeWithNext(_ id: UUID) {
        guard canMergeWithNext(id), let i = index(id) else { return }
        checkpoint("Merge Segments")
        let next = segments.remove(at: i + 1)
        segments[i].text = [segments[i].text, next.text].filter { !$0.isEmpty }.joined(separator: " ")
        segments[i].end = max(segments[i].end, next.end)
        segments[i].codeIDs += next.codeIDs.filter { !segments[i].codeIDs.contains($0) }
        segments[i].memo = [segments[i].memo, next.memo].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    func canSplitAtPlayhead(_ id: UUID) -> Bool {
        guard !isBusy, hasMedia, let seg = segments.first(where: { $0.id == id }) else { return false }
        return currentTime > seg.start + 0.1 && currentTime < seg.end - 0.1
            && seg.text.split(separator: " ").count > 1
    }

    /// Split a segment at the playhead. Word timings aren't kept, so the text is
    /// divided in proportion to where the playhead falls within the segment.
    func splitAtPlayhead(_ id: UUID) {
        guard canSplitAtPlayhead(id), let i = index(id) else { return }
        checkpoint("Split Segment")
        let seg = segments[i]
        let words = seg.text.split(separator: " ", omittingEmptySubsequences: true)
        let fraction = (currentTime - seg.start) / (seg.end - seg.start)
        let cut = max(1, min(words.count - 1, Int((Double(words.count) * fraction).rounded())))
        segments[i].text = words[..<cut].joined(separator: " ")
        segments[i].end = currentTime
        var tail = Segment(start: currentTime, end: seg.end, text: words[cut...].joined(separator: " "),
                           speaker: seg.speaker, codeIDs: seg.codeIDs)
        tail.memo = ""
        segments.insert(tail, at: i + 1)
        selectedSegmentID = tail.id
    }

    func insertSegment(after id: UUID?) {
        guard !isBusy else { return }
        checkpoint("Insert Segment")
        let i = id.flatMap(index) ?? (segments.count - 1)
        let start = segments.indices.contains(i) ? segments[i].end : currentTime
        let nextStart = segments.indices.contains(i + 1) ? segments[i + 1].start : start + 3
        let seg = Segment(start: start, end: max(start + 0.5, nextStart), text: "",
                          speaker: segments.indices.contains(i) ? segments[i].speaker : "")
        segments.insert(seg, at: i + 1)
        selectedSegmentID = seg.id
        textCheckpointID = seg.id
    }

    // MARK: Codes

    static let codePalette = 10

    @discardableResult
    func addCode(applyingTo segmentID: UUID? = nil) -> Code {
        checkpoint("New Code")
        let code = Code(name: "New Code", colorIndex: codes.count % Self.codePalette)
        codes.append(code)
        if let segmentID, let i = index(segmentID) { segments[i].codeIDs.append(code.id) }
        beginRename(code)
        return code
    }

    func beginRename(_ code: Code) {
        renameText = code.name
        renamingCodeID = code.id
    }

    func commitRename() {
        defer { renamingCodeID = nil }
        let name = renameText.trimmingCharacters(in: .whitespaces)
        guard let id = renamingCodeID, !name.isEmpty,
              let i = codes.firstIndex(where: { $0.id == id }), codes[i].name != name else { return }
        checkpoint("Rename Code")
        codes[i].name = name
    }

    func setColor(_ colorIndex: Int, for codeID: UUID) {
        guard let i = codes.firstIndex(where: { $0.id == codeID }) else { return }
        checkpoint("Change Code Color")
        codes[i].colorIndex = colorIndex
    }

    func deleteCode(_ codeID: UUID) {
        checkpoint("Delete Code")
        codes.removeAll { $0.id == codeID }
        for i in segments.indices { segments[i].codeIDs.removeAll { $0 == codeID } }
        if codeFilter == codeID { sidebarSelection = "all" }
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
        selectedSegmentID = segment.id
        seek(to: segment.start)
        if !isPlaying { togglePlay() }
    }

    // MARK: Project files

    /// Returns false if the user cancelled.
    @discardableResult
    func saveProject(as saveAs: Bool = false) -> Bool {
        var url = projectURL
        if saveAs || url == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.harkProject]
            let base = (sourceName.map { ($0 as NSString).deletingPathExtension } ?? "Transcript")
                .replacingOccurrences(of: "/", with: "-")
            panel.nameFieldStringValue = "\(base).hark"
            guard panel.runModal() == .OK, let chosen = panel.url else { return false }
            url = chosen
        }
        guard let url else { return false }

        // A mic recording lives in a temp folder: keep it next to the project instead.
        if let media = mediaURL, media.path.hasPrefix(FileManager.default.temporaryDirectory.path) {
            let dest = url.deletingPathExtension().appendingPathExtension("m4a")
            do {
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.copyItem(at: media, to: dest)
                let time = currentTime
                loadMedia(dest)
                seek(to: time)
                recordingURL = dest
            } catch {
                status = .failed("Couldn't save the recording: \(error.localizedDescription)")
                return false
            }
        }

        let project = Project(sourceName: sourceName, mediaPath: mediaURL?.path,
                              localeID: localeID, segments: segments, codes: codes)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(project).write(to: url, options: .atomic)
            projectURL = url
            isDirty = false
            return true
        } catch {
            status = .failed("Couldn't save: \(error.localizedDescription)")
            return false
        }
    }

    func openProject(_ url: URL) {
        guard !isBusy, confirmDiscardChanges() else { return }
        do {
            let project = try JSONDecoder().decode(Project.self, from: Data(contentsOf: url))
            reset(source: project.sourceName ?? url.deletingPathExtension().lastPathComponent)
            segments = project.segments
            codes = project.codes
            localeID = project.localeID
            projectURL = url
            if let path = project.mediaPath, FileManager.default.fileExists(atPath: path) {
                loadMedia(URL(fileURLWithPath: path))
                status = .done
            } else if project.mediaPath != nil {
                status = .failed("The audio file for this project has moved or been deleted, so playback is off.")
            } else {
                status = .done
            }
            isDirty = false
        } catch {
            status = .failed("Couldn't open \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    /// Asks before throwing away unsaved edits. Returns false if the user cancels.
    func confirmDiscardChanges() -> Bool {
        guard isDirty, !segments.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to “\(sourceName ?? "this transcript")”?"
        alert.informativeText = "Your edits will be lost if you don't save them."
        alert.addButton(withTitle: "Save…")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return saveProject()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    // MARK: Export

    func copyAll() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Exporter.plainText(visibleSegments), forType: .string)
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
            try Exporter.render(visibleSegments, codes: codes, as: format)
                .write(to: url, atomically: true, encoding: .utf8)
        } catch {
            status = .failed("Couldn't save: \(error.localizedDescription)")
        }
    }
}
