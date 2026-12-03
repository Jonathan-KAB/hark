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
                if model.documents.isEmpty {
                    SidebarHint(text: "Import recordings, Word files or PDFs, or record a meeting.")
                }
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
                SidebarHeader(title: "Documents", help: "Add documents") {
                    Button("Import Recordings or Documents…") { model.showImportPanel() }
                    Button("Record a Meeting") { model.toggleRecording() }
                        .disabled(model.isRecording || model.transcribingID != nil)
                }
            }

            Section {
                if model.codes.isEmpty && model.groups.isEmpty {
                    SidebarHint(text: "Highlight words in a document and press ⌘K. Your codes appear here.")
                }
                ForEach(model.groups) { group in
                    DisclosureGroup(isExpanded: Binding(
                        get: { !model.collapsedGroups.contains(group.id) },
                        set: { open in
                            if open { model.collapsedGroups.remove(group.id) } else { model.collapsedGroups.insert(group.id) }
                        }
                    )) {
                        let members = model.codes(inGroup: group.id)
                        if members.isEmpty {
                            SidebarHint(text: "Drag codes here.")
                        }
                        ForEach(members) { code in
                            CodeRow(code: code).tag(SidebarItem.code(code.id))
                        }
                    } label: {
                        GroupRow(group: group).tag(SidebarItem.group(group.id))
                    }
                }
                ForEach(model.codes(inGroup: nil)) { code in
                    CodeRow(code: code).tag(SidebarItem.code(code.id))
                }
            } header: {
                SidebarHeader(title: "Codes", help: "New code or group") {
                    Button("New Code") { model.newCodeFromSidebar() }
                    Button("New Group") { model.newGroupFromSidebar() }
                }
            }
        }
        .listStyle(.sidebar)
    }
}

/// Section title with a + menu. Both sections use this so the buttons line up.
private struct SidebarHeader<Items: View>: View {
    let title: String
    let help: String
    @ViewBuilder let items: () -> Items

    var body: some View {
        HStack(spacing: 0) {
            Text(title)
            Spacer(minLength: 8)
            Menu { items() } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(help)
        }
    }
}

/// Grey explanatory text inside a sidebar section. Wraps rather than truncating.
private struct SidebarHint: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .selectionDisabled()
    }
}

/// Right-aligned count used by every sidebar row, so the numbers line up.
private struct RowCount: View {
    let value: Int

    var body: some View {
        Text(value > 0 ? "\(value)" : "")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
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
                    RowCount(value: model.quotations(inDocument: document.id).count)
                }
            }
        } icon: {
            Image(systemName: document.kind == .transcript ? "waveform" : "doc.text")
        }
    }
}

private struct GroupRow: View {
    @Environment(ProjectModel.self) private var model
    let group: CodeGroup

    var body: some View {
        Label {
            HStack {
                Text(group.name).lineLimit(1)
                Spacer()
                RowCount(value: model.count(ofGroup: group.id))
            }
        } icon: {
            Image(systemName: "folder")
        }
        .help(group.memo.isEmpty ? "Code group: \(group.name)" : group.memo)
        .dropDestination(for: String.self) { items, _ in
            let ids = items.compactMap(UUID.init(uuidString:))
            model.move(codes: ids, to: group.id)
            return !ids.isEmpty
        }
        .contextMenu {
            Button("Rename…") { model.beginRename(.group(group.id)) }
            Button("New Code in Group") { model.newCodeFromSidebar(in: group.id) }
            Divider()
            Button("Delete Group", role: .destructive) { model.deleteGroup(group.id) }
                .help("The codes in it are kept, without a group")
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
                RowCount(value: model.count(of: code))
            }
        } icon: {
            Circle().fill(code.color).frame(width: 9, height: 9)
                .frame(width: 16, height: 16)
        }
        .help(code.definition.isEmpty ? code.name : code.definition)
        .draggable(code.id.uuidString)
        .contextMenu {
            Button("Rename…") { model.beginRename(.code(code.id)) }
            GroupMenu(code: code)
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

/// "Group ▸" menu: file a code under a group, take it out, or start a new group with it.
struct GroupMenu: View {
    @Environment(ProjectModel.self) private var model
    let code: Code
    var title = "Group"

    var body: some View {
        Menu(title) { GroupMenuItems(code: code) }
    }
}

struct GroupMenuItems: View {
    @Environment(ProjectModel.self) private var model
    let code: Code

    var body: some View {
        Group {
            ForEach(model.groups) { g in
                Toggle(g.name, isOn: Binding(get: { code.groupID == g.id },
                                             set: { _ in model.move(codes: [code.id], to: g.id) }))
            }
            if !model.groups.isEmpty { Divider() }
            Button("No Group") { model.move(codes: [code.id], to: nil) }
                .disabled(code.groupID == nil)
            Button("New Group…") { model.newGroupFromSidebar(with: code.id) }
        }
    }
}
