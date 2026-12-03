import HarkCore
import SwiftUI
import UniformTypeIdentifiers

extension Code {
    static let palette: [Color] = [.red, .orange, .yellow, .green, .mint, .teal, .blue, .indigo, .purple, .pink]
    static let paletteNames = ["Red", "Orange", "Yellow", "Green", "Mint", "Teal", "Blue", "Indigo", "Purple", "Pink"]
    var color: Color { Self.palette[colorIndex % Self.palette.count] }
}

struct ContentView: View {
    @Environment(TranscriptionModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        @Bindable var model = model

        NavigationSplitView {
            CodeSidebar()
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 300)
        } detail: {
            VStack(spacing: 0) {
                if model.segments.isEmpty && model.volatileText.isEmpty && !model.isBusy {
                    EmptyStateView(isTargeted: model.isDropTargeted)
                } else {
                    TranscriptView()
                }
                if model.hasMedia {
                    Divider()
                    PlayerBar()
                }
                Divider()
                StatusBar()
            }
            .inspector(isPresented: $model.showInspector) {
                SegmentInspector()
                    .inspectorColumnWidth(min: 250, ideal: 290, max: 380)
            }
        }
        .onAppear { model.undoManager = undoManager }
        .onChange(of: undoManager) { _, new in model.undoManager = new }
        .onDrop(of: [.fileURL], isTargeted: $model.isDropTargeted) { providers in
            guard !model.isBusy, let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in model.open(url) } }
            }
            return true
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker("Language", selection: $model.localeID) {
                    ForEach(model.locales, id: \.identifier) { locale in
                        Text(Engine.displayName(locale)).tag(locale.identifier)
                    }
                }
                .frame(width: 200)
                .disabled(model.isBusy || model.locales.isEmpty)
                .help("Transcription language")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.openFile() } label: {
                    ToolbarIcon("Open", symbol: "folder")
                }
                .disabled(model.isBusy)
                .help("Transcribe audio or video, or open a project (⌘O)")

                Button { model.toggleRecording() } label: {
                    ToolbarIcon(model.status == .recording ? "Stop" : "Record",
                                symbol: model.status == .recording ? "stop.fill" : "mic")
                        .foregroundStyle(model.status == .recording ? Color.red : Color.primary)
                }
                .disabled(model.isBusy && model.status != .recording)
                .help("Live transcription from the microphone (⌘R)")

                Button { model.copyAll() } label: {
                    ToolbarIcon("Copy", symbol: "doc.on.doc")
                }
                .disabled(model.segments.isEmpty)
                .help("Copy the segments shown")

                Menu {
                    Section("Segments shown") {
                        ForEach(Exporter.Format.allCases) { f in
                            Button(f.label) { model.export(f) }
                        }
                    }
                    if model.recordingURL != nil {
                        Divider()
                        Button("Audio Recording (.m4a)…") { model.saveRecording() }
                    }
                } label: {
                    ToolbarIcon("Export", symbol: "square.and.arrow.up")
                }
                .menuIndicator(.hidden)
                .disabled(model.segments.isEmpty)
                .help("Export as text, subtitles, JSON or CSV")

                Button { model.showInspector.toggle() } label: {
                    ToolbarIcon("Inspector", symbol: "sidebar.right")
                }
                .help("Show or hide the segment inspector (⌥⌘I)")
            }
        }
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search transcript")
        .navigationTitle(model.sourceName ?? "Hark")
        .navigationSubtitle(subtitle)
        .alert("Rename Code", isPresented: Binding(
            get: { model.renamingCodeID != nil },
            set: { if !$0 { model.renamingCodeID = nil } }
        )) {
            TextField("Code name", text: $model.renameText)
            Button("Rename") { model.commitRename() }
                .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) { model.renamingCodeID = nil }
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let id = model.codeFilter, let code = model.code(id) { parts.append("Code: \(code.name)") }
        if model.isDirty { parts.append("Edited") }
        return parts.joined(separator: " · ")
    }
}

/// Toolbar symbols vary a lot in their natural size, so draw each one in the same
/// fixed box to keep them visually consistent.
struct ToolbarIcon: View {
    let title: String
    let symbol: String

    init(_ title: String, symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .resizable()
                .symbolRenderingMode(.monochrome)
                .fontWeight(.regular)
                .aspectRatio(contentMode: .fit)
                .frame(width: 17, height: 17)
        }
    }
}

// MARK: - Sidebar

struct CodeSidebar: View {
    @Environment(TranscriptionModel.self) private var model

    var body: some View {
        @Bindable var model = model

        List(selection: $model.sidebarSelection) {
            Section("Transcript") {
                Label("All Segments", systemImage: "text.alignleft")
                    .badge(model.segments.count)
                    .tag("all")
            }
            Section("Codes") {
                if model.codes.isEmpty {
                    Text("Codes tag segments by theme. Add one with +, or right-click a segment.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                }
                ForEach(model.codes) { code in
                    Label {
                        Text(code.name)
                    } icon: {
                        Circle().fill(code.color).frame(width: 10, height: 10)
                    }
                    .badge(model.count(of: code))
                    .tag(code.id.uuidString)
                    .contextMenu {
                        Button("Rename…") { model.beginRename(code) }
                        Menu("Color") {
                            ForEach(Code.palette.indices, id: \.self) { i in
                                Button(Code.paletteNames[i]) { model.setColor(i, for: code.id) }
                            }
                        }
                        Divider()
                        Button("Delete Code", role: .destructive) { model.deleteCode(code.id) }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button {
                    model.addCode(applyingTo: model.selectedSegmentID)
                } label: {
                    Label("New Code", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .help("New code (applied to the selected segment, if any)")
                Spacer()
            }
            .padding(10)
        }
    }
}

// MARK: - Transcript

struct EmptyStateView: View {
    let isTargeted: Bool

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
            Text("Drop an audio or video file here")
                .font(.title3.weight(.medium))
            Text("Or press ⌘O to choose a file or project, or ⌘R to transcribe from your microphone.\nEverything runs on your Mac — no audio leaves your computer.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .foregroundStyle(isTargeted ? Color.accentColor : Color.secondary.opacity(0.3))
                .padding(24)
        }
    }
}

struct TranscriptView: View {
    @Environment(TranscriptionModel.self) private var model

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(model.visibleSegments) { seg in
                        SegmentRow(segment: seg,
                                   isActive: seg.id == model.activeSegmentID,
                                   isSelected: seg.id == model.selectedSegmentID)
                            .id(seg.id)
                    }
                    if !model.volatileText.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Text("live")
                                .font(.caption.monospacedDigit())
                                .frame(width: 56, alignment: .trailing)
                            Text(model.volatileText)
                        }
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                        .id("volatile")
                    }
                    if model.status == .preparing {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Preparing speech model…").foregroundStyle(.secondary)
                        }
                        .padding(.leading, 70)
                    }
                    if model.visibleSegments.isEmpty && !model.segments.isEmpty {
                        Text("No segments match.")
                            .foregroundStyle(.secondary)
                            .padding(.leading, 70)
                    }
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: model.segments.count) { scrollToEnd(proxy) }
            .onChange(of: model.volatileText) { scrollToEnd(proxy) }
            .onChange(of: model.activeSegmentID) { _, id in
                // Follow the playhead while playing, unless the user is searching or filtering.
                guard let id, model.isPlaying, model.searchText.isEmpty, model.codeFilter == nil else { return }
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
            }
            .onChange(of: model.selectedSegmentID) { _, id in
                guard let id else { return }
                withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id) }
            }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        guard model.isBusy, model.searchText.isEmpty else { return }
        if !model.volatileText.isEmpty { proxy.scrollTo("volatile", anchor: .bottom) }
        else if let last = model.segments.last { proxy.scrollTo(last.id, anchor: .bottom) }
    }
}

/// One transcript segment: timestamp, speaker and text, with the codes applied to it
/// shown in a margin on the right. Click to select (and move the playhead there);
/// the selected segment's text is editable in place.
struct SegmentRow: View {
    @Environment(TranscriptionModel.self) private var model
    let segment: Segment
    let isActive: Bool
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Button { model.play(segment) } label: {
                Text(Exporter.clock(segment.start))
                    .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .font(.caption.monospacedDigit())
            .frame(width: 56, alignment: .trailing)
            .padding(.top, 3)
            .disabled(!model.hasMedia)
            .help(model.hasMedia ? "Play from here" : "")

            VStack(alignment: .leading, spacing: 3) {
                if !segment.speaker.isEmpty {
                    Text(segment.speaker)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                if isSelected {
                    TextField("Type the transcript…", text: Binding(
                        get: { segment.text },
                        set: { model.setText($0, for: segment.id) }
                    ), axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineSpacing(3)
                } else {
                    Text(segment.text.isEmpty ? "Empty segment" : segment.text)
                        .foregroundStyle(segment.text.isEmpty ? .tertiary : .primary)
                        .lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.body)
            .frame(maxWidth: .infinity, alignment: .leading)

            CodeMargin(segment: segment)
                .frame(width: 150, alignment: .leading)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 6)
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.accentColor.opacity(isSelected ? 0.16 : isActive ? 0.08 : 0))
        }
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.5))
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { model.select(segment.id) })
        .contextMenu { SegmentMenu(segment: segment) }
        .animation(.easeOut(duration: 0.15), value: isActive)
    }
}

/// The right-hand margin: one bar per applied code, plus a memo marker.
struct CodeMargin: View {
    @Environment(TranscriptionModel.self) private var model
    let segment: Segment

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(segment.codeIDs, id: \.self) { id in
                if let code = model.code(id) {
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(code.color)
                            .frame(width: 3, height: 13)
                        Text(code.name)
                            .font(.caption)
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if !segment.memo.isEmpty {
                Label("Memo", systemImage: "note.text")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .help(segment.memo)
            }
        }
        .padding(.leading, 10)
        .overlay(alignment: .leading) {
            Rectangle().fill(.separator).frame(width: 1)
        }
    }
}

/// Shared by the right-click menu on each segment.
struct SegmentMenu: View {
    @Environment(TranscriptionModel.self) private var model
    let segment: Segment

    var body: some View {
        Button("Play from Here") { model.play(segment) }
            .disabled(!model.hasMedia)
        Divider()
        Menu("Codes") {
            ForEach(model.codes) { code in
                Toggle(code.name, isOn: Binding(
                    get: { segment.codeIDs.contains(code.id) },
                    set: { _ in model.toggle(code: code.id, on: segment.id) }
                ))
            }
            if !model.codes.isEmpty { Divider() }
            Button("New Code…") { model.addCode(applyingTo: segment.id) }
        }
        Menu("Speaker") {
            ForEach(model.speakers, id: \.self) { name in
                Toggle(name, isOn: Binding(
                    get: { segment.speaker == name },
                    set: { _ in model.setSpeaker(segment.speaker == name ? "" : name, for: segment.id) }
                ))
            }
            if !model.speakers.isEmpty { Divider() }
            Button("Edit in Inspector…") {
                model.select(segment.id)
                model.showInspector = true
            }
        }
        Divider()
        Button("Split at Playhead") { model.splitAtPlayhead(segment.id) }
            .disabled(!model.canSplitAtPlayhead(segment.id))
        Button("Merge with Next") { model.mergeWithNext(segment.id) }
            .disabled(!model.canMergeWithNext(segment.id))
        Button("Insert Segment After") { model.insertSegment(after: segment.id) }
            .disabled(model.isBusy)
        Divider()
        Button("Delete Segment", role: .destructive) { model.delete(segment.id) }
            .disabled(model.isBusy)
    }
}

// MARK: - Inspector

struct SegmentInspector: View {
    @Environment(TranscriptionModel.self) private var model

    var body: some View {
        if let seg = model.selectedSegment {
            Form {
                Section("Timing") {
                    TimingRow(label: "Start", time: seg.start,
                              set: { model.setStart($0, for: seg.id) })
                    TimingRow(label: "End", time: seg.end,
                              set: { model.setEnd($0, for: seg.id) })
                    HStack {
                        Button("Play") { model.play(seg) }
                        Button("Split at Playhead") { model.splitAtPlayhead(seg.id) }
                            .disabled(!model.canSplitAtPlayhead(seg.id))
                    }
                    .disabled(!model.hasMedia)
                }

                Section("Speaker") {
                    HStack {
                        TextField("Speaker", text: Binding(
                            get: { seg.speaker },
                            set: { model.setSpeaker($0, for: seg.id) }
                        ), prompt: Text("Unnamed"))
                        .labelsHidden()
                        if !model.speakers.isEmpty {
                            Menu {
                                ForEach(model.speakers, id: \.self) { name in
                                    Button(name) { model.setSpeaker(name, for: seg.id) }
                                }
                            } label: {
                                Image(systemName: "person.2")
                            }
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help("Use an existing speaker")
                        }
                    }
                }

                Section("Text") {
                    TextEditor(text: Binding(
                        get: { seg.text },
                        set: { model.setText($0, for: seg.id) }
                    ))
                    .font(.body)
                    .frame(minHeight: 90)
                    .scrollContentBackground(.hidden)
                }

                Section {
                    ForEach(model.codes) { code in
                        Toggle(isOn: Binding(
                            get: { seg.codeIDs.contains(code.id) },
                            set: { _ in model.toggle(code: code.id, on: seg.id) }
                        )) {
                            Label {
                                Text(code.name)
                            } icon: {
                                Circle().fill(code.color).frame(width: 9, height: 9)
                            }
                        }
                    }
                    Button("New Code…") { model.addCode(applyingTo: seg.id) }
                } header: {
                    Text("Codes")
                }

                Section("Memo") {
                    TextEditor(text: Binding(
                        get: { seg.memo },
                        set: { model.setMemo($0, for: seg.id) }
                    ))
                    .frame(minHeight: 70)
                    .scrollContentBackground(.hidden)
                }

                Section {
                    Button("Merge with Next") { model.mergeWithNext(seg.id) }
                        .disabled(!model.canMergeWithNext(seg.id))
                    Button("Insert Segment After") { model.insertSegment(after: seg.id) }
                        .disabled(model.isBusy)
                    Button("Delete Segment", role: .destructive) { model.delete(seg.id) }
                        .disabled(model.isBusy)
                }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView(
                "No Segment Selected",
                systemImage: "text.cursor",
                description: Text("Click a line in the transcript to edit it, set its speaker, or code it.")
            )
        }
    }
}

/// Shows a time to a tenth of a second, with nudge buttons and "set to playhead".
struct TimingRow: View {
    @Environment(TranscriptionModel.self) private var model
    let label: String
    let time: Double
    let set: (Double) -> Void

    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 6) {
                Text(Exporter.preciseClock(time))
                    .monospacedDigit()
                    .frame(minWidth: 52, alignment: .trailing)
                Stepper("", value: Binding(get: { time }, set: { set($0) }), step: 0.1)
                    .labelsHidden()
                Button {
                    set(model.currentTime)
                } label: {
                    Image(systemName: "scope")
                }
                .buttonStyle(.borderless)
                .disabled(!model.hasMedia)
                .help("Set \(label.lowercased()) to the playhead (\(Exporter.preciseClock(model.currentTime)))")
            }
        }
    }
}

// MARK: - Player & status

struct PlayerBar: View {
    @Environment(TranscriptionModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Button { model.skip(-5) } label: {
                Image(systemName: "gobackward.5")
            }
            .help("Back 5 seconds (⌥⌘←)")

            Button { model.togglePlay() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 18)
            }
            .help(model.isPlaying ? "Pause (⌘P)" : "Play (⌘P)")

            Button { model.skip(5) } label: {
                Image(systemName: "goforward.5")
            }
            .help("Forward 5 seconds (⌥⌘→)")

            Text(Exporter.clock(model.currentTime))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, alignment: .trailing)

            Slider(
                value: Binding(get: { model.currentTime },
                               set: { model.seek(to: $0, exact: false) }),
                in: 0...max(model.duration, 0.1)
            ) { editing in
                model.isScrubbing = editing
                if !editing { model.seek(to: model.currentTime) }
            }
            .controlSize(.small)
            .disabled(model.duration <= 0)

            Text(Exporter.clock(model.duration))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, alignment: .leading)
        }
        .buttonStyle(.borderless)
        .font(.system(size: 15))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

struct StatusBar: View {
    @Environment(TranscriptionModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            switch model.status {
            case .idle:
                Text("Ready").foregroundStyle(.secondary)
            case .preparing:
                ProgressView().controlSize(.small)
                Text("Preparing… (the first run in a language downloads its model)")
                    .foregroundStyle(.secondary)
            case .transcribing:
                ProgressView(value: model.progress).frame(width: 160)
                Text("Transcribing \(Int(model.progress * 100))%").foregroundStyle(.secondary)
            case .recording:
                Circle().fill(.red).frame(width: 8, height: 8)
                Text("Listening…").foregroundStyle(.secondary)
            case .done:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(model.projectURL?.lastPathComponent ?? "Done").foregroundStyle(.secondary)
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if !model.segments.isEmpty {
                Text("\(model.segments.count) segments · \(model.wordCount) words").foregroundStyle(.tertiary)
            }
            if model.isBusy && model.status != .recording {
                Button("Cancel") { model.cancel() }.controlSize(.small)
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}
