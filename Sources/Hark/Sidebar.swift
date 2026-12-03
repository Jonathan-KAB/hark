import HarkCore
import SwiftUI

struct Sidebar: View {
    @Environment(ProjectModel.self) private var model

    var body: some View {
        @Bindable var model = model

        List(selection: $model.selection) {
            Section {
                Label("Overview", systemImage: "square.grid.2x2")
                    .tag(SidebarItem.overview)
            }

            Section {
                ForEach(model.documents) { doc in
                    DocumentRow(document: doc)
                        .tag(SidebarItem.document(doc.id))
                        .contextMenu {
                            Button("Rename…") { model.beginRename(.document(doc.id)) }
                            if doc.kind == .transcript, model.mediaURL(for: doc) != nil {
                                Button("Save Audio As…") { model.saveRecording(doc.id) }
                                Button("Show Audio in Finder") {
                                    if let url = model.mediaURL(for: doc) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                                }
                            }
                            Divider()
                            Button("Delete…", role: .destructive) { model.deleteDocument(doc.id) }
                                .disabled(model.isLocked(doc.id))
                        }
                }
                .onMove { model.moveDocuments(from: $0, to: $1) }
            } header: {
                HStack {
                    Text("Documents")
                    Spacer()
                    Menu {
                        Button("Import Recordings or Documents…") { model.showImportPanel() }
                        Button("Record a Meeting") { model.toggleRecording() }
                            .disabled(model.isRecording || model.transcribingID != nil)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Add documents")
                }
            }

            Section {
                if model.codes.isEmpty {
                    Text("Codes appear here as you create them. Highlight text and press ⌘K.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                }
                ForEach(model.codes) { code in
                    CodeRow(code: code)
                        .tag(SidebarItem.code(code.id))
                }
            } header: {
                HStack {
                    Text("Codes")
                    Spacer()
                    Button { model.newCodeFromSidebar() } label: { Image(systemName: "plus") }
                        .buttonStyle(.borderless)
                        .help("New code")
                }
            }
        }
        .listStyle(.sidebar)
    }
}

private struct DocumentRow: View {
    @Environment(ProjectModel.self) private var model
    let document: Document

    var body: some View {
        Label {
            HStack {
                Text(document.name).lineLimit(1)
                Spacer()
                if model.recordingDocID == document.id {
                    Circle().fill(.red).frame(width: 7, height: 7)
                } else if model.transcribingID == document.id {
                    if model.isPreparing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text("\(Int(model.progress * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                } else if model.queue.contains(document.id) {
                    Image(systemName: "clock").font(.caption).foregroundStyle(.secondary).help("Waiting to be transcribed")
                } else {
                    let n = model.quotations(inDocument: document.id).count
                    if n > 0 { Text("\(n)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                }
            }
        } icon: {
            Image(systemName: document.kind == .transcript ? "waveform" : "doc.text")
        }
    }
}

private struct CodeRow: View {
    @Environment(ProjectModel.self) private var model
    let code: Code

    var body: some View {
        Label {
            HStack {
                Text(code.name).lineLimit(1)
                Spacer()
                Text("\(model.count(of: code))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        } icon: {
            Circle().fill(code.color).frame(width: 10, height: 10)
        }
        .help(code.definition.isEmpty ? code.name : code.definition)
        .contextMenu {
            Button("Rename…") { model.beginRename(.code(code.id)) }
            Menu("Color") {
                ForEach(Code.palette.indices, id: \.self) { i in
                    Button(Code.paletteNames[i]) { model.setColor(i, for: code.id) }
                }
            }
            Menu("Merge Into") {
                ForEach(model.codes.filter { $0.id != code.id }) { other in
                    Button(other.name) { model.merge(code: code.id, into: other.id) }
                }
            }
            .disabled(model.codes.count < 2)
            Divider()
            Button("Delete Code…", role: .destructive) { model.deleteCode(code.id) }
        }
    }
}
