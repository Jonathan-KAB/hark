import AVFoundation
import AppKit
import Foundation
import HarkCore
import Observation
import UniformTypeIdentifiers

extension UTType {
    static let harkProject = UTType(filenameExtension: "hark", conformingTo: .json) ?? .json
}

enum SidebarItem: Hashable {
    case overview
    case document(UUID)
    case code(UUID)
    case group(UUID)
}

struct Notice: Equatable {
    var text: String
    var isError = false
}

/// What the code picker (⌘K) will apply a code to.
enum CodeTarget: Equatable {
    case selection(doc: UUID, segment: UUID, range: NSRange)
    case passage(doc: UUID, segment: UUID)
    case quotation(UUID)
    case search(String)
}

enum RenameTarget: Equatable {
    case code(UUID)
    case group(UUID)
    case document(UUID)
}

/// Code suggestions from the on-device model, waiting for the user to accept them.
struct SuggestionReview {
    var documentID: UUID
    var suggestions: [CodeSuggestion] = []
    var accepted: Set<UUID> = []
    var isRunning = true
    var progress: Double = 0
    var error: String?
}

@MainActor @Observable
final class ProjectModel {
    static let shared = ProjectModel()

    // MARK: Project content
    var documents: [Document] = []
    var codes: [Code] = []
    var groups: [CodeGroup] = []
    var quotations: [Quotation] = []
    var localeID = "en-US"
    var researchQuestion = ""

    // MARK: Navigation & selection
    var selection: SidebarItem?
    /// The passage being edited. Moving it also drops any range of passages selected with Shift.
    var selectedSegmentID: UUID? {
        didSet { if oldValue != selectedSegmentID { selectionEndID = nil } }
    }
    /// With Shift-click: the other end of a run of selected passages (for labelling speakers).
    var selectionEndID: UUID?
    var selectedQuotationID: UUID?
    /// Text selected inside the passage being edited (UTF-16 range).
    var textSelection: NSRange?
    var searchText = ""
    var showInspector = true
    var isDropTargeted = false
    var recentCodeIDs: [UUID] = []
    /// Code groups folded shut in the sidebar.
    var collapsedGroups: Set<UUID> = []

    // MARK: Sheets & prompts (kept here: SwiftUI's @State macro isn't available without Xcode)
    var codeTarget: CodeTarget?
    var codeQuery = ""
    /// The group new codes made in the picker go into.
    var pickerGroupID: UUID?
    var renameTarget: RenameTarget?
    var renameText = ""
    var suggestionReview: SuggestionReview?
    var showResearchQuestion = false

    // MARK: Files
    var projectURL: URL?
    var isDirty = false
    var notice: Notice?

    // MARK: Transcription
    var locales: [Locale] = []
    var queue: [UUID] = []
    var transcribingID: UUID?
    var progress: Double = 0
    var isPreparing = false
    var recordingDocID: UUID?
    var volatileText = ""

    // MARK: Playback
    var mediaDocID: UUID?
    var currentTime: Double = 0
    var duration: Double = 0
    var isPlaying = false
    var isScrubbing = false

    // MARK: Assistant
    var summarizingDocID: UUID?
    var summaryProgress: Double = 0
    var similar: [UUID: [(docID: UUID, segID: UUID, distance: Double)]] = [:]
    var similarRunningFor: UUID?
    var keyTermsCache: [UUID: [(term: String, count: Int)]] = [:]

    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored var textCheckpointKey: String?
    @ObservationIgnored private var transcriptionTask: Task<Void, Never>?
    @ObservationIgnored private let live = LiveTranscriber()
    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var autosaveTimer: Timer?

    init() {
        autosaveTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.autosave() }
        }
    }

    // MARK: - Lookups

    var projectName: String {
        projectURL?.deletingPathExtension().lastPathComponent ?? "Untitled Project"
    }

    var currentDocumentID: UUID? {
        if case .document(let id) = selection { return id }
        return nil
    }

    var currentDocument: Document? {
        currentDocumentID.flatMap { id in documents.first { $0.id == id } }
    }

    func document(_ id: UUID) -> Document? { documents.first { $0.id == id } }
    func code(_ id: UUID) -> Code? { codes.first { $0.id == id } }
    func quotation(_ id: UUID) -> Quotation? { quotations.first { $0.id == id } }

    func docIndex(_ id: UUID) -> Int? { documents.firstIndex { $0.id == id } }

    /// Finds a passage, looking in the open document first.
    func locate(_ segID: UUID) -> (doc: Int, seg: Int)? {
        let order = documents.indices.sorted { a, _ in documents[a].id == currentDocumentID }
        for d in order {
            if let s = documents[d].segments.firstIndex(where: { $0.id == segID }) { return (d, s) }
        }
        return nil
    }

    func segment(_ id: UUID) -> Segment? { locate(id).map { documents[$0.doc].segments[$0.seg] } }

    var visibleSegments: [Segment] {
        guard let doc = currentDocument else { return [] }
        guard !searchText.isEmpty else { return doc.segments }
        return doc.segments.filter {
            $0.text.localizedCaseInsensitiveContains(searchText)
                || $0.speaker.localizedCaseInsensitiveContains(searchText)
        }
    }

    var selectedSegment: Segment? { selectedSegmentID.flatMap(segment) }

    func quotations(inSegment id: UUID) -> [Quotation] {
        quotations.filter { $0.segmentID == id }.sorted { $0.location < $1.location }
    }

    func quotations(inDocument id: UUID) -> [Quotation] {
        quotations.filter { $0.documentID == id }
    }

    func quotations(withCode id: UUID) -> [Quotation] {
        quotations.filter { $0.codeIDs.contains(id) }
    }

    func count(of code: Code) -> Int { quotations.reduce(0) { $0 + ($1.codeIDs.contains(code.id) ? 1 : 0) } }

    func count(of code: Code, in docID: UUID) -> Int {
        quotations.reduce(0) { $0 + ($1.documentID == docID && $1.codeIDs.contains(code.id) ? 1 : 0) }
    }

    func codeNames(for segment: Segment) -> [String] {
        var seen = Set<UUID>()
        return quotations(inSegment: segment.id).flatMap(\.codeIDs)
            .filter { seen.insert($0).inserted }
            .compactMap { code($0)?.name }
    }

    /// A document's speakers, in the order they first speak (the order of ⌘1, ⌘2…).
    func speakers(in docID: UUID?) -> [String] {
        docID.flatMap(document)?.speakers ?? []
    }

    /// The selected passages, in document order: one, or a run made with Shift-click.
    var selectedSegmentIDs: [UUID] {
        guard let first = selectedSegmentID else { return [] }
        let list = visibleSegments
        guard let end = selectionEndID, let a = list.firstIndex(where: { $0.id == first }),
              let b = list.firstIndex(where: { $0.id == end }) else { return [first] }
        return list[min(a, b)...max(a, b)].map(\.id)
    }

    /// A document that's still being transcribed or recorded can't be restructured.
    func isLocked(_ docID: UUID?) -> Bool {
        guard let docID else { return false }
        return docID == transcribingID || docID == recordingDocID || queue.contains(docID)
    }

    var isRecording: Bool { recordingDocID != nil }

    // MARK: - Importing

    func loadLocales() async {
        locales = await Engine.supportedLocales()
        if projectURL == nil, documents.isEmpty { localeID = await Engine.defaultLocale().identifier }
    }

    func showImportPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie, .audiovisualContent, .harkProject] + Importer.textTypes
        panel.allowsMultipleSelection = true
        panel.message = "Choose recordings to transcribe, documents (Word, PDF, text) to import, or a Hark project"
        panel.prompt = "Import"
        if panel.runModal() == .OK { open(panel.urls) }
    }

    func open(_ urls: [URL]) {
        if let project = urls.first(where: { $0.pathExtension.lowercased() == "hark" }) {
            openProject(project)
            return
        }
        importFiles(urls)
    }

    func importFiles(_ urls: [URL]) {
        var firstNew: UUID?
        var failures: [String] = []
        if !documents.isEmpty { checkpointAll("Import") }
        for url in urls {
            let name = url.deletingPathExtension().lastPathComponent
            if Importer.isTextDocument(url) {
                do {
                    let segs = try Importer.importDocument(url)
                    let doc = Document(name: name, kind: .text, sourcePath: url.path, segments: segs)
                    documents.append(doc)
                    firstNew = firstNew ?? doc.id
                } catch {
                    failures.append(error.localizedDescription)
                }
            } else {
                let doc = Document(name: name, kind: .transcript, mediaPath: url.path)
                documents.append(doc)
                queue.append(doc.id)
                firstNew = firstNew ?? doc.id
            }
        }
        if let firstNew { selection = .document(firstNew) }
        isDirty = true
        keyTermsCache = [:]
        if !failures.isEmpty { notice = Notice(text: failures.joined(separator: " "), isError: true) }
        runQueue()
    }

    private func runQueue() {
        guard transcribingID == nil, recordingDocID == nil, !queue.isEmpty else { return }
        let id = queue.removeFirst()
        guard let doc = document(id), let path = doc.mediaPath else { runQueue(); return }
        let url = URL(fileURLWithPath: path)
        transcribingID = id
        progress = 0
        isPreparing = true
        let locale = Locale(identifier: localeID)
        transcriptionTask = Task {
            do {
                try await Engine.transcribe(url: url, locale: locale) { seg, progress in
                    self.isPreparing = false
                    self.progress = progress
                    if let i = self.docIndex(id) { self.documents[i].segments.append(seg) }
                }
            } catch is CancellationError {
            } catch {
                notice = Notice(text: "\(doc.name): \(error.localizedDescription)", isError: true)
            }
            isPreparing = false
            transcribingID = nil
            isDirty = true
            keyTermsCache[id] = nil
            runQueue()
        }
    }

    func cancelTranscription() {
        transcriptionTask?.cancel()
        queue.removeAll()
    }

    // MARK: Recording

    func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        guard recordingDocID == nil, transcribingID == nil else {
            notice = Notice(text: "Wait for the current transcription to finish before recording.", isError: true)
            return
        }
        if !documents.isEmpty { checkpointAll("Record") }
        let doc = Document(name: "Recording \(Date().formatted(date: .abbreviated, time: .shortened))", kind: .transcript)
        documents.append(doc)
        selection = .document(doc.id)
        recordingDocID = doc.id
        isPreparing = true
        isDirty = true
        let locale = Locale(identifier: localeID)
        transcriptionTask = Task {
            guard await LiveTranscriber.requestMicAccess() else {
                notice = Notice(text: "Microphone access was denied. Enable it in System Settings → Privacy & Security → Microphone.", isError: true)
                recordingDocID = nil
                isPreparing = false
                return
            }
            do {
                try await live.start(locale: locale) { text, start, end, isFinal, words in
                    self.isPreparing = false
                    if isFinal {
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty, let i = self.docIndex(doc.id) {
                            self.documents[i].segments.append(Segment(start: start, end: end, text: trimmed, words: words))
                        }
                        self.volatileText = ""
                    } else {
                        self.volatileText = text
                    }
                }
                isPreparing = false
            } catch {
                notice = Notice(text: error.localizedDescription, isError: true)
                recordingDocID = nil
                isPreparing = false
            }
        }
    }

    private func stopRecording() {
        guard let id = recordingDocID else { return }
        Task {
            let url = await live.stop()
            volatileText = ""
            recordingDocID = nil
            if let url, let i = docIndex(id) {
                documents[i].mediaPath = url.path
                if currentDocumentID == id { loadMedia(for: id) }
            }
            isDirty = true
            runQueue()
        }
    }

    // MARK: - Navigation

    @ObservationIgnored private var lastSelection: SidebarItem?

    /// Called whenever the sidebar selection changes. Safe to call twice.
    func selectionDidChange() {
        guard selection != lastSelection else { return }
        lastSelection = selection
        selectedSegmentID = nil
        selectedQuotationID = nil
        textSelection = nil
        textCheckpointKey = nil
        if let id = currentDocumentID {
            if mediaDocID != id { loadMedia(for: id) }
        }
    }

    /// Select a passage and move the playhead there (keeps playing if already playing).
    func select(_ segID: UUID?) {
        guard segID != selectedSegmentID else { return }
        selectedSegmentID = segID
        selectedQuotationID = nil
        textSelection = nil
        textCheckpointKey = nil
        if let segID, let seg = segment(segID), seg.end > 0 { seek(to: seg.start) }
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

    /// Jump to a quotation in its document (from a code report, say).
    func reveal(_ q: Quotation) {
        selection = .document(q.documentID)
        selectionDidChange()
        selectedSegmentID = q.segmentID
        selectedQuotationID = q.id
        if let seg = segment(q.segmentID), seg.end > 0 { seek(to: seg.start) }
    }

    func reveal(doc: UUID, segment segID: UUID) {
        selection = .document(doc)
        selectionDidChange()
        select(segID)
    }

    // MARK: - Playback

    var hasMedia: Bool { mediaDocID != nil && mediaDocID == currentDocumentID }

    func mediaURL(for doc: Document) -> URL? {
        if let rel = doc.mediaRelativePath, let dir = projectURL?.deletingLastPathComponent() {
            let url = dir.appendingPathComponent(rel)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        if let path = doc.mediaPath, FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    private func loadMedia(for docID: UUID) {
        player.pause()
        isPlaying = false
        currentTime = 0
        duration = 0
        guard let doc = document(docID), let url = mediaURL(for: doc) else {
            player.replaceCurrentItem(with: nil)
            mediaDocID = nil
            return
        }
        mediaDocID = docID
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        Task {
            if let d = try? await AVURLAsset(url: url).load(.duration).seconds, d.isFinite, mediaDocID == docID {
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

    private func tick(_ t: Double) {
        if !isScrubbing, t.isFinite { currentTime = t }
        isPlaying = player.rate != 0
    }

    /// The word being spoken in a passage, while its recording plays.
    func spokenWord(in seg: Segment) -> NSRange? {
        guard hasMedia, isPlaying || currentTime > 0,
              seg.start <= currentTime + 0.05, currentTime <= seg.end + 0.3 else { return nil }
        return seg.timedWords.last { $0.start <= currentTime + 0.03 }?.range
    }

    /// Clicking a word: select its passage and play from when the word was said.
    func playWord(_ segID: UUID, at time: Double) {
        if selectedSegmentID != segID {
            // Set directly, so select() doesn't also jump to the start of the passage.
            selectedSegmentID = segID
            selectedQuotationID = nil
            textSelection = nil
            textCheckpointKey = nil
        }
        seek(to: time)
        if !isPlaying { togglePlay() }
    }

    /// Option-click or "Play from This Word" in the passage being edited.
    func playWord(_ segID: UUID, atCharacter index: Int) {
        guard let seg = segment(segID) else { return }
        let words = seg.timedWords
        guard let w = words.last(where: { $0.range.location <= index }) ?? words.first else { return }
        playWord(segID, at: w.start)
    }

    /// The passage under the playhead.
    var activeSegmentID: UUID? {
        guard hasMedia, isPlaying || currentTime > 0, let doc = currentDocument else { return nil }
        guard let seg = doc.segments.last(where: { $0.start <= currentTime + 0.05 }) else { return nil }
        return currentTime <= seg.end + 1.5 ? seg.id : nil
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

    func play(_ segment: Segment) {
        selectedSegmentID = segment.id
        seek(to: segment.start)
        if !isPlaying { togglePlay() }
    }

    // MARK: - Project files

    func newProject() {
        guard confirmDiscardChanges() else { return }
        cancelTranscription()
        if isRecording { toggleRecording() }
        documents = []
        codes = []
        groups = []
        quotations = []
        researchQuestion = ""
        projectURL = nil
        selection = nil
        selectionDidChange()
        mediaDocID = nil
        player.replaceCurrentItem(with: nil)
        similar = [:]
        keyTermsCache = [:]
        recentCodeIDs = []
        isDirty = false
        undoManager?.removeAllActions()
    }

    func showOpenProjectPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.harkProject]
        if panel.runModal() == .OK, let url = panel.url { openProject(url) }
    }

    func openProject(_ url: URL) {
        guard url != projectURL else { return }
        guard confirmDiscardChanges() else { return }
        do {
            let file = try ProjectFile.load(Data(contentsOf: url))
            newProjectState()
            documents = file.documents
            codes = file.codes
            groups = file.groups
            quotations = file.quotations
            localeID = file.localeID
            researchQuestion = file.researchQuestion
            projectURL = url
            isDirty = false
            selection = documents.first.map { .document($0.id) } ?? .overview
            selectionDidChange()
            let missing = documents.filter { $0.kind == .transcript && $0.mediaPath != nil && mediaURL(for: $0) == nil }
            if !missing.isEmpty {
                notice = Notice(text: "Audio for \(missing.map(\.name).joined(separator: ", ")) has moved or been deleted, so playback is off for \(missing.count == 1 ? "it" : "them").", isError: true)
            }
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        } catch {
            notice = Notice(text: "Couldn't open \(url.lastPathComponent): \(error.localizedDescription)", isError: true)
        }
    }

    private func newProjectState() {
        cancelTranscription()
        documents = []; codes = []; groups = []; quotations = []; collapsedGroups = []
        similar = [:]; keyTermsCache = [:]; recentCodeIDs = []
        mediaDocID = nil
        player.replaceCurrentItem(with: nil)
        undoManager?.removeAllActions()
    }

    /// Returns false if the user cancelled.
    @discardableResult
    func saveProject(as saveAs: Bool = false) -> Bool {
        var url = projectURL
        if saveAs || url == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.harkProject]
            panel.nameFieldStringValue = projectURL?.lastPathComponent
                ?? "\(documents.count == 1 ? documents[0].name : "My Project").hark"
            panel.message = "Recordings made in Hark are saved in a folder next to the project."
            guard panel.runModal() == .OK, let chosen = panel.url else { return false }
            url = chosen
        }
        guard let url else { return false }
        return write(to: url)
    }

    private func write(to url: URL) -> Bool {
        let dir = url.deletingLastPathComponent()
        let mediaDir = dir.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent) Media")
        let tmp = FileManager.default.temporaryDirectory.standardizedFileURL.path

        // Move recordings out of the temp folder into the project's media folder,
        // and store media paths relative to the project where possible.
        for i in documents.indices {
            guard let path = documents[i].mediaPath else { continue }
            if URL(fileURLWithPath: path).standardizedFileURL.path.hasPrefix(tmp) {
                do {
                    try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
                    let name = documents[i].name.replacingOccurrences(of: "/", with: "-")
                    var dest = mediaDir.appendingPathComponent("\(name).m4a")
                    var n = 2
                    while FileManager.default.fileExists(atPath: dest.path) {
                        dest = mediaDir.appendingPathComponent("\(name) \(n).m4a"); n += 1
                    }
                    try FileManager.default.copyItem(atPath: path, toPath: dest.path)
                    documents[i].mediaPath = dest.path
                    if mediaDocID == documents[i].id {
                        let t = currentTime
                        loadMedia(for: documents[i].id)
                        seek(to: t)
                    }
                } catch {
                    notice = Notice(text: "Couldn't save the recording for \(documents[i].name): \(error.localizedDescription)", isError: true)
                    return false
                }
            }
            let p = documents[i].mediaPath ?? ""
            documents[i].mediaRelativePath = p.hasPrefix(dir.path + "/") ? String(p.dropFirst(dir.path.count + 1)) : nil
        }

        let file = ProjectFile(documents: documents, codes: codes, groups: groups, quotations: quotations,
                               localeID: localeID, researchQuestion: researchQuestion)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(file).write(to: url, options: .atomic)
            projectURL = url
            isDirty = false
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            return true
        } catch {
            notice = Notice(text: "Couldn't save: \(error.localizedDescription)", isError: true)
            return false
        }
    }

    private func autosave() {
        guard isDirty, let url = projectURL, transcribingID == nil, recordingDocID == nil else { return }
        _ = write(to: url)
    }

    /// Asks before throwing away unsaved work. Returns false if the user cancels.
    func confirmDiscardChanges() -> Bool {
        guard isDirty, !documents.isEmpty else { return true }
        if let url = projectURL { return write(to: url) }
        let alert = NSAlert()
        alert.messageText = "Save this project first?"
        alert.informativeText = "Your transcripts, codes and edits haven't been saved yet. Once saved, Hark saves changes automatically."
        alert.addButton(withTitle: "Save…")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return saveProject()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
}
