import HarkCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(ProjectModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        @Bindable var model = model

        NavigationSplitView {
            Sidebar()
                .pageSizing()
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 340)
        } detail: {
            VStack(spacing: 0) {
                detail.pageSizing()
                Divider()
                StatusBar()
            }
        }
        // A fixed ideal size: a scroll view's ideal height is all of its content.
        .frame(minWidth: 900, idealWidth: 1280, maxWidth: .infinity,
               minHeight: 520, idealHeight: 800, maxHeight: .infinity)
        .onAppear { model.undoManager = undoManager }
        .onChange(of: undoManager) { _, new in model.undoManager = new }
        .onChange(of: model.selection) { model.selectionDidChange() }
        .onDrop(of: [.fileURL], isTargeted: $model.isDropTargeted) { providers in
            let group = DispatchGroup()
            var urls: [URL] = []
            for p in providers {
                group.enter()
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { DispatchQueue.main.async { urls.append(url) } }
                    group.leave()
                }
            }
            group.notify(queue: .main) { model.open(urls) }
            return true
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.showImportPanel() } label: {
                    ToolbarIcon("Import", symbol: "plus")
                }
                .help("Import recordings, Word documents, PDFs or text (⌘I)")

                Button { model.toggleRecording() } label: {
                    ToolbarIcon(model.isRecording ? "Stop" : "Record",
                                symbol: model.isRecording ? "stop.fill" : "mic")
                        .foregroundStyle(model.isRecording ? Color.red : Color.primary)
                }
                .disabled(!model.isRecording && model.transcribingID != nil)
                .help("Record and transcribe a meeting from the microphone (⌘R)")

                Menu {
                    Picker("Transcription Language", selection: $model.localeID) {
                        ForEach(model.locales, id: \.identifier) { locale in
                            Text(Engine.displayName(locale)).tag(locale.identifier)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    ToolbarIcon("Language", symbol: "globe")
                }
                .menuIndicator(.hidden)
                .disabled(model.transcribingID != nil || model.isRecording || model.locales.isEmpty)
                .help("Transcription language: \(model.locales.first { $0.identifier == model.localeID }.map(Engine.displayName) ?? model.localeID)")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if model.currentDocument != nil {
                    Button { model.openCodePicker() } label: {
                        ToolbarIcon("Code", symbol: "tag")
                    }
                    .disabled(model.selectedSegmentID == nil)
                    .help("Code the selected text or passage (⌘K)")
                }

                Menu { ExportMenuItems() } label: {
                    ToolbarIcon("Export", symbol: "square.and.arrow.up")
                }
                .menuIndicator(.hidden)
                .disabled(model.documents.isEmpty)
                .help("Export this document, code or the whole project")

                if model.currentDocument != nil {
                    Button { model.showInspector.toggle() } label: {
                        ToolbarIcon("Inspector", symbol: "sidebar.right")
                    }
                    .help("Show or hide the inspector (⌥⌘I)")
                }
            }
        }
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search")
        .navigationTitle(model.projectName)
        .navigationSubtitle(model.isDirty && model.projectURL == nil ? "Not saved" : "")
        .sheet(isPresented: Binding(get: { model.codeTarget != nil },
                                    set: { if !$0 { model.codeTarget = nil } })) {
            CodePickerSheet().environment(model)
        }
        .sheet(isPresented: Binding(get: { model.suggestionReview != nil },
                                    set: { if !$0 { model.suggestionReview = nil } })) {
            SuggestionsSheet().environment(model)
        }
        .alert(renameTitle, isPresented: Binding(get: { model.renameTarget != nil },
                                                 set: { if !$0 { model.renameTarget = nil } })) {
            TextField("Name", text: $model.renameText)
            Button("Rename") { model.commitRename() }.keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) { model.renameTarget = nil }
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.selection {
        case .document(let id):
            if let doc = model.document(id) {
                DocumentView(document: doc)
                    .pageSizing()
                    .inspector(isPresented: Binding(get: { model.showInspector },
                                                    set: { model.showInspector = $0 })) {
                        Inspector()
                            .pageSizing()
                            .inspectorColumnWidth(min: 260, ideal: 300, max: 400)
                    }
            } else {
                WelcomeView()
            }
        case .code(let id):
            if let code = model.code(id) { CodeReportView(code: code) } else { WelcomeView() }
        case .group(let id):
            if let group = model.group(id) { GroupReportView(group: group) } else { WelcomeView() }
        case .overview:
            if model.documents.isEmpty { WelcomeView() } else { OverviewView() }
        case nil:
            WelcomeView()
        }
    }

    private var renameTitle: String {
        switch model.renameTarget {
        case .code: "Rename Code"
        case .document: "Rename Document"
        case .group: "Rename Group"
        case nil: ""
        }
    }
}

/// First screen: what you can do, in three steps.
struct WelcomeView: View {
    @Environment(ProjectModel.self) private var model

    var body: some View {
        VStack(spacing: 26) {
            VStack(spacing: 8) {
                Image(systemName: "waveform.and.magnifyingglass")
                    .font(.system(size: 46, weight: .light))
                    .foregroundStyle(model.isDropTargeted ? Color.accentColor : .secondary)
                Text(model.documents.isEmpty ? "Start a project" : "Pick a document or code in the sidebar")
                    .font(.title2.weight(.semibold))
                Text("Transcribe interviews and meetings, then code them to find the themes. Everything stays on your Mac.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 14) {
                StartCard(symbol: "square.and.arrow.down", title: "Import",
                          text: "Audio or video to transcribe, or Word, PDF and text files. Drop several at once.") {
                    model.showImportPanel()
                }
                StartCard(symbol: "mic", title: "Record a meeting",
                          text: "Transcribes live from your microphone and keeps the audio.") {
                    model.toggleRecording()
                }
                StartCard(symbol: "folder", title: "Open a project",
                          text: "Continue where you left off with a .hark project.") {
                    model.showOpenProjectPanel()
                }
            }

            VStack(spacing: 4) {
                Text("Then highlight words, press ⌘K, type a code and press Return.")
                Text("Drag files anywhere into this window to import them.")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if model.isDropTargeted {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .padding(20)
            }
        }
    }
}

private struct StartCard: View {
    let symbol: String
    let title: String
    let text: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 20))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 26, height: 26, alignment: .leading)
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(width: 200, height: 150, alignment: .topLeading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The Export menu's items depend on what's open: a document, a code, a group or the project.
struct ExportMenuItems: View {
    @Environment(ProjectModel.self) private var model

    var body: some View {
        if let doc = model.currentDocument {
            Section("This Document") {
                ForEach(Exporter.Format.allCases) { f in
                    if !(f.needsTiming && doc.kind != .transcript) {
                        Button(f.label) { model.exportDocument(f) }
                    }
                }
                Button("Copy as Text") { model.copyDocument() }
            }
            .disabled(doc.segments.isEmpty)
        }
        if case .code(let id) = model.selection, let code = model.code(id) {
            Section("This Code") {
                Button("Report for “\(code.name)” (Word)…") { model.exportReport(codes: [id]) }
                Button("Quotations (CSV)…") { model.exportQuotationsCSV(code: id) }
            }
            .disabled(model.count(of: code) == 0)
        }
        if case .group(let id) = model.selection, let group = model.group(id) {
            Section("This Group") {
                Button("Report for “\(group.name)” (Word)…") {
                    model.exportReport(codes: model.codes(inGroup: id).map(\.id), title: group.name)
                }
                Button("Quotations (CSV)…") { model.exportQuotationsCSV(group: id) }
            }
            .disabled(model.count(ofGroup: id) == 0)
        }
        Section("Whole Project") {
            Button("All Codes Report (Word)…") { model.exportReport(codes: model.codes.map(\.id)) }
            Button("All Quotations (CSV)…") { model.exportQuotationsCSV() }
            Button("Codebook (CSV)…") { model.exportCodebookCSV() }
            Button("Code-Document Table (CSV)…") { model.exportMatrixCSV() }
        }
        .disabled(model.codes.isEmpty)
    }
}
