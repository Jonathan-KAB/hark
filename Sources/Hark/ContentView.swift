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
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 340)
        } detail: {
            VStack(spacing: 0) {
                detail
                Divider()
                StatusBar()
            }
        }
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
            ToolbarItem(placement: .navigation) {
                Picker("Language", selection: $model.localeID) {
                    ForEach(model.locales, id: \.identifier) { locale in
                        Text(Engine.displayName(locale)).tag(locale.identifier)
                    }
                }
                .frame(width: 190)
                .disabled(model.transcribingID != nil || model.isRecording || model.locales.isEmpty)
                .help("Language for transcribing new recordings")
            }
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

                if model.currentDocument != nil {
                    Button { model.openCodePicker() } label: {
                        ToolbarIcon("Code", symbol: "tag")
                    }
                    .disabled(model.selectedSegmentID == nil)
                    .help("Code the selected text or passage (⌘K)")

                    Menu {
                        ForEach(Exporter.Format.allCases) { f in
                            if !(f.needsTiming && model.currentDocument?.kind != .transcript) {
                                Button(f.label) { model.exportDocument(f) }
                            }
                        }
                        Divider()
                        Button("Copy as Text") { model.copyDocument() }
                    } label: {
                        ToolbarIcon("Export", symbol: "square.and.arrow.up")
                    }
                    .menuIndicator(.hidden)
                    .disabled(model.currentDocument?.segments.isEmpty ?? true)
                    .help("Export this document")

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
                    .inspector(isPresented: Binding(get: { model.showInspector },
                                                    set: { model.showInspector = $0 })) {
                        Inspector().inspectorColumnWidth(min: 260, ideal: 300, max: 400)
                    }
            } else {
                WelcomeView()
            }
        case .code(let id):
            if let code = model.code(id) { CodeReportView(code: code) } else { WelcomeView() }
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

            VStack(alignment: .leading, spacing: 6) {
                Text("Then: highlight words → ⌘K → type a code → Return. Click a code in the sidebar to see every quotation for it.")
                Text("Drag files anywhere into this window to import them.")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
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
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: symbol).font(.title2).foregroundStyle(Color.accentColor)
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
