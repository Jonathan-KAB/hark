import AppKit
import HarkCore
import SwiftUI

/// Right-hand panel for the selected passage: its quotations (codes and comments),
/// speaker, timing and note.
struct Inspector: View {
    @Environment(ProjectModel.self) private var model

    var body: some View {
        let ids = model.selectedSegmentIDs
        if let doc = model.currentDocument, ids.count > 1 {
            Form {
                Section {
                    Text("\(ids.count) passages selected").font(.headline)
                    Text("Shift-click another passage to change the run, or click one passage to go back.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                SpeakerSection(document: doc, ids: ids)
            }
            .formStyle(.grouped)
        } else if let doc = model.currentDocument, let seg = model.selectedSegment {
            Form {
                QuotationsSection(segment: seg)
                SpeakerSection(document: doc, ids: [seg.id])
                if doc.kind == .transcript {
                    TimingSection(segment: seg)
                }
                Section("Note") {
                    TextField("Note", text: Binding(get: { seg.memo }, set: { model.setNote($0, for: seg.id) }),
                              prompt: Text("Add a note about this passage"), axis: .vertical)
                    .lineLimit(2...6)
                    .labelsHidden()
                }
                Section("Passage") {
                    ActionRow(title: "Split Passage", symbol: "scissors", shortcut: "⌥⌘K") { model.split(seg.id) }
                        .disabled(!(model.canSplitAtCursor(seg.id) || model.canSplitAtPlayhead(seg.id)))
                        .help("Splits at the text cursor, or else at the playhead")
                    ActionRow(title: "Merge with Next", symbol: "arrow.down.to.line", shortcut: "⇧⌘M") { model.mergeWithNext(seg.id) }
                        .disabled(!model.canMergeWithNext(seg.id))
                    ActionRow(title: "Insert Passage After", symbol: "plus", shortcut: "⇧⌘↩") { model.insertSegment(after: seg.id) }
                        .disabled(model.isLocked(doc.id))
                    ActionRow(title: "Delete Passage", symbol: "trash", shortcut: "⇧⌘⌫", destructive: true) { model.deleteSegment(seg.id) }
                        .disabled(model.isLocked(doc.id))
                }
            }
            .formStyle(.grouped)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Text("How to code").font(.headline)
                Step(n: 1, text: "Click a passage to select it. You can edit its text right there.")
                Step(n: 2, text: "Highlight the words that matter.")
                Step(n: 3, text: "Press ⌘K, type a code name and press Return. New codes are created as you type.")
                Step(n: 4, text: "Click a code in the sidebar to see every quotation for it, across all documents.")
                Divider()
                Text("In a recording, click any word to play from the moment it was said. The word being spoken is highlighted as it plays. While editing, Option-click a word.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("Tip: search for a word, then use “Code All Matches” to code every sentence that mentions it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(18)
        }
    }
}

/// A full-width, borderless action in a form: icon, title and its shortcut, all aligned.
private struct ActionRow: View {
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let symbol: String
    var shortcut = ""
    var destructive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 18)
                Text(title)
                Spacer()
                Text(shortcut).font(.callout).foregroundStyle(.tertiary)
            }
            .foregroundStyle(destructive && isEnabled ? AnyShapeStyle(Color.red) : AnyShapeStyle(.primary))
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .opacity(isEnabled ? 1 : 0.45)
    }
}

private struct Step: View {
    let n: Int
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)")
                .font(.caption.weight(.bold))
                .frame(width: 20, height: 20)
                .background(Color.accentColor.opacity(0.15), in: Circle())
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct QuotationsSection: View {
    @Environment(ProjectModel.self) private var model
    let segment: Segment

    var body: some View {
        let quotes = model.quotations(inSegment: segment.id)
        Section {
            if quotes.isEmpty {
                Text("Nothing coded in this passage yet. Highlight words and press ⌘K.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(quotes) { q in
                QuotationCard(quote: q, isSelected: q.id == model.selectedQuotationID)
            }
            ActionRow(title: "Code Whole Passage…", symbol: "tag", shortcut: "⌘K") {
                model.textSelection = nil
                model.selectedQuotationID = nil
                model.openCodePicker()
            }
        } header: {
            Text("Quotations")
        }
    }
}

/// A quotation with its codes (click × to remove) and a comment field.
struct QuotationCard: View {
    @Environment(ProjectModel.self) private var model
    let quote: Quotation
    var isSelected = false
    var showSource = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("“\(quote.text)”")
                .font(.callout)
                .lineLimit(isSelected ? nil : 3)
                .textSelection(.enabled)
            if showSource {
                Text(model.citation(quote)).font(.caption).foregroundStyle(.secondary)
            }
            FlowLayout(spacing: 4) {
                ForEach(quote.codeIDs.compactMap(model.code)) { code in
                    HStack(spacing: 2) {
                        CodeChip(code: code, compact: true)
                        Button { model.removeCode(code.id, from: quote.id) } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .help("Remove “\(code.name)” from this quotation")
                    }
                }
                Button {
                    model.selectedQuotationID = quote.id
                    model.codeTarget = .quotation(quote.id)
                    model.codeQuery = ""
                } label: {
                    Image(systemName: "plus.circle")
                }
                .buttonStyle(.borderless)
                .help("Add another code")
            }
            TextField("Comment", text: Binding(get: { quote.comment },
                                               set: { model.setComment($0, for: quote.id) }),
                      prompt: Text("Add a comment"), axis: .vertical)
                .labelsHidden()
                .font(.caption)
                .textFieldStyle(.plain)
                .lineLimit(1...4)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { model.selectedQuotationID = quote.id }
        .contextMenu {
            Button("Delete Quotation", role: .destructive) { model.deleteQuotation(quote.id) }
        }
        .listRowBackground(isSelected ? Color.accentColor.opacity(0.10) : nil)
    }
}

private struct SpeakerSection: View {
    @Environment(ProjectModel.self) private var model
    let document: Document
    /// The passages being labelled: one, or a Shift-click run.
    let ids: [UUID]

    /// The passages' speaker if they share one, otherwise empty.
    private var current: String {
        let names = Set(document.segments.filter { ids.contains($0.id) }.map(\.speaker))
        return names.count == 1 ? names.first! : ""
    }

    var body: some View {
        let speakers = document.speakers
        Section {
            TextField("Speaker", text: Binding(get: { current },
                                               set: { model.setSpeaker($0, forPassages: ids) }),
                      prompt: Text(ids.count > 1 && current.isEmpty ? "Several speakers" : "Unnamed"))
                .labelsHidden()
            ForEach(Array(speakers.prefix(9).enumerated()), id: \.element) { i, name in
                Button {
                    model.setSpeaker(name, forPassages: ids)
                    model.textCheckpointKey = nil
                } label: {
                    HStack {
                        Image(systemName: name == current ? "person.fill" : "person")
                            .foregroundStyle(name == current ? Color.accentColor : .secondary)
                            .frame(width: 18)
                        Text(name).lineLimit(1)
                        Spacer()
                        Text("⌘\(i + 1)").foregroundStyle(.tertiary).monospacedDigit()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Rename “\(name)” Everywhere…") { renameEverywhere(name) }
                }
            }
        } header: {
            Text("Speaker")
        } footer: {
            Text(speakers.isEmpty
                 ? "Press ⌘1 to label this passage Speaker 1 and move to the next; ⌘2 for Speaker 2. Rename them here afterwards."
                 : speakers.count < 9
                 ? "⌘1–⌘\(min(speakers.count, 9)) label the passage and move to the next. ⌘\(speakers.count + 1) adds a speaker. Shift-click to select several passages. Right-click a speaker to rename it."
                 : "⌘1–⌘9 label the passage and move to the next. Shift-click to select several passages. Right-click a speaker to rename it.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func renameEverywhere(_ old: String) {
        let alert = NSAlert()
        alert.messageText = "Rename “\(old)” in this document"
        let field = NSTextField(string: old)
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            model.renameSpeaker(old, to: field.stringValue.trimmingCharacters(in: .whitespaces), in: document.id)
        }
    }
}

private struct TimingSection: View {
    @Environment(ProjectModel.self) private var model
    let segment: Segment

    var body: some View {
        Section("Timing") {
            TimingRow(label: "Start", time: segment.start) { model.setStart($0, for: segment.id) }
            TimingRow(label: "End", time: segment.end) { model.setEnd($0, for: segment.id) }
        }
    }
}

/// A time to the tenth of a second, with nudge buttons and "set to playhead".
struct TimingRow: View {
    @Environment(ProjectModel.self) private var model
    let label: String
    let time: Double
    let set: (Double) -> Void

    var body: some View {
        LabeledContent(label) {
            HStack(spacing: 6) {
                Text(Exporter.preciseClock(time)).monospacedDigit().frame(minWidth: 52, alignment: .trailing)
                Stepper("", value: Binding(get: { time }, set: { set($0) }), step: 0.1).labelsHidden()
                Button { set(model.currentTime) } label: { Image(systemName: "scope") }
                    .buttonStyle(.borderless)
                    .disabled(!model.hasMedia)
                    .help("Set \(label.lowercased()) to the playhead (\(Exporter.preciseClock(model.currentTime)))")
            }
        }
    }
}
