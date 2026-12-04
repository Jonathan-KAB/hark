import AppKit
import HarkCore
import SwiftUI

struct DocumentView: View {
    @Environment(ProjectModel.self) private var model
    let document: Document

    var body: some View {
        VStack(spacing: 0) {
            DocumentHeader(document: document)
            Divider()
            if !model.searchText.isEmpty { SearchBanner() }
            ZStack(alignment: .bottom) {
                PassageList(document: document)
                if let sel = model.textSelection, sel.length > 0 {
                    SelectionBar().padding(12)
                }
            }
            if model.hasMedia {
                Divider()
                PlayerBar()
            }
        }
    }
}

// MARK: - Header

struct DocumentHeader: View {
    @Environment(ProjectModel.self) private var model
    let document: Document

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: document.kind == .transcript ? "waveform" : "doc.text")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                Text(document.name)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                Text(details).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                AssistMenu(document: document)
            }
            MemoDisclosure(document: document)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private var details: String {
        var parts: [String] = []
        if document.kind == .transcript, document.duration > 0 { parts.append(Exporter.clock(document.duration)) }
        if let pages = document.segments.compactMap(\.page).max() { parts.append("\(pages) pages") }
        let speakers = model.speakers(in: document.id).count
        if speakers > 0 { parts.append("\(speakers) speaker\(speakers == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }
}

struct MemoDisclosure: View {
    @Environment(ProjectModel.self) private var model
    let document: Document

    var body: some View {
        if !document.memo.isEmpty || model.summarizingDocID == document.id {
            DisclosureGroup {
                TextEditor(text: Binding(get: { document.memo },
                                         set: { model.setDocumentMemo($0, for: document.id) }))
                    .font(.callout)
                    .frame(minHeight: 60, maxHeight: 180)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            } label: {
                HStack(spacing: 6) {
                    Text("Document memo").font(.callout.weight(.medium))
                    if model.summarizingDocID == document.id {
                        ProgressView(value: model.summaryProgress).frame(width: 80).controlSize(.small)
                        Text("Summarizing…").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct AssistMenu: View {
    @Environment(ProjectModel.self) private var model
    let document: Document

    var body: some View {
        Menu {
            let reason = model.aiUnavailableReason
            Section(reason == nil ? "On-device AI" : "On-device AI (unavailable on this Mac)") {
                Button("Summarize into Memo") { model.summarize(document.id) }
                    .disabled(reason != nil || model.summarizingDocID != nil || document.segments.isEmpty)
                Button("Suggest Codes…") { model.suggestCodes(for: document.id) }
                    .disabled(reason != nil || document.segments.isEmpty)
            }
            Section("Explore") {
                Menu("Key Terms") {
                    let terms = model.keyTerms(for: document.id)
                    if terms.isEmpty { Text("Not enough text yet") }
                    ForEach(terms, id: \.term) { t in
                        Button("\(t.term)  (\(t.count))") { model.searchText = t.term }
                    }
                }
                .disabled(document.segments.isEmpty)
                Button("Add Memo") { model.setDocumentMemo("Notes: ", for: document.id) }
                    .disabled(!document.memo.isEmpty)
            }
            if let reason {
                Section { Text(reason) }
            }
        } label: {
            Label("Assist", systemImage: "sparkles")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Summaries, code suggestions and key terms. Everything runs on this Mac.")
    }
}

// MARK: - Search banner

struct SearchBanner: View {
    @Environment(ProjectModel.self) private var model

    var body: some View {
        let here = model.visibleSegments.count
        let all = model.searchMatches(model.searchText).count
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            Text("\(here) passage\(here == 1 ? "" : "s") here · \(all) matching sentence\(all == 1 ? "" : "s") across the project")
                .foregroundStyle(.secondary)
            Spacer()
            Button("Code All Matches…") { model.beginAutoCode() }
                .disabled(all == 0)
                .help("Auto-code: apply a code to every sentence containing “\(model.searchText)” in every document")
        }
        .font(.callout)
        .padding(.horizontal, 18)
        .padding(.vertical, 7)
        .background(.quaternary.opacity(0.4))
    }
}

// MARK: - Selection bar

/// Appears when words are selected: one click applies a recent code, ⌘K for any code.
struct SelectionBar: View {
    @Environment(ProjectModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "highlighter").foregroundStyle(.secondary)
            ForEach(model.recentCodeIDs.prefix(4).compactMap(model.code)) { code in
                Button {
                    model.openCodePicker()
                    model.commitCodePicker(code.id)
                } label: {
                    CodeChip(code: code)
                }
                .buttonStyle(.plain)
                .help("Code the selection as “\(code.name)”")
            }
            Button {
                model.openCodePicker()
            } label: {
                Label("Code…", systemImage: "tag")
            }
            .help("Choose or create a code (⌘K)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
    }
}

// MARK: - Passages

struct PassageList: View {
    @Environment(ProjectModel.self) private var model
    let document: Document

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    let segments = model.visibleSegments
                    let hasCodes = !model.quotations(inDocument: document.id).isEmpty
                    let run = model.selectionEndID == nil ? [] : Set(model.selectedSegmentIDs)
                    ForEach(Array(segments.enumerated()), id: \.element.id) { index, seg in
                        PassageRow(document: document, segment: seg, index: index,
                                   isActive: seg.id == model.activeSegmentID,
                                   isSelected: seg.id == model.selectedSegmentID,
                                   isInRun: run.contains(seg.id),
                                   hasCodes: hasCodes)
                            .id(seg.id)
                    }
                    if model.recordingDocID == document.id, !model.volatileText.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Text("live").font(.caption.monospacedDigit()).frame(width: 56, alignment: .trailing)
                            Text(model.volatileText)
                        }
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                        .id("volatile")
                    }
                    if document.segments.isEmpty {
                        EmptyDocumentNote(document: document)
                    } else if segments.isEmpty {
                        Text("No passages match “\(model.searchText)” in this document.")
                            .foregroundStyle(.secondary)
                            .padding(.leading, 76)
                            .padding(.top, 10)
                    }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 12)
                .padding(.bottom, 50)
                .frame(maxWidth: 860, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onAppear {
                if let id = model.selectedSegmentID { proxy.scrollTo(id, anchor: .center) }
            }
            .onChange(of: document.segments.count) {
                guard model.isLocked(document.id), model.searchText.isEmpty, model.selectedSegmentID == nil else { return }
                if let last = document.segments.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
            .onChange(of: model.volatileText) { proxy.scrollTo("volatile", anchor: .bottom) }
            .onChange(of: model.activeSegmentID) { _, id in
                guard let id, model.isPlaying, model.searchText.isEmpty else { return }
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
            }
            .onChange(of: model.selectedSegmentID) { _, id in
                guard let id else { return }
                withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id) }
            }
        }
    }
}

struct EmptyDocumentNote: View {
    @Environment(ProjectModel.self) private var model
    let document: Document

    var body: some View {
        HStack(spacing: 8) {
            if model.isLocked(document.id) {
                ProgressView().controlSize(.small)
                Text(model.recordingDocID == document.id ? "Listening… start speaking."
                     : model.transcribingID == document.id ? "Transcribing… text appears here as it's ready."
                     : "Waiting to be transcribed…")
            } else {
                Text("This document is empty.")
                Button("Add a Passage") { model.insertSegment(after: nil) }
            }
        }
        .foregroundStyle(.secondary)
        .padding(.leading, 76)
        .padding(.top, 10)
    }
}

/// One passage: time or paragraph number, speaker and text, with coded ranges tinted,
/// and the codes applied in it listed in a margin on the right.
struct PassageRow: View {
    @Environment(ProjectModel.self) private var model
    let document: Document
    let segment: Segment
    let index: Int
    let isActive: Bool
    let isSelected: Bool
    /// Part of a run of passages selected with Shift-click.
    var isInRun = false
    var hasCodes = true

    var body: some View {
        let quotes = model.quotations(inSegment: segment.id)
        HStack(alignment: .top, spacing: 14) {
            gutter
            VStack(alignment: .leading, spacing: 3) {
                if !segment.speaker.isEmpty {
                    Text(segment.speaker)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                if isSelected {
                    PassageEditor(
                        text: segment.text,
                        highlights: quotes.compactMap { q in
                            q.codeIDs.first.flatMap(model.code).map { (q.range, $0.nsColor, q.id == model.selectedQuotationID) }
                        },
                        onChange: { model.setText($0, for: segment.id) },
                        onSelectionChange: { range in
                            model.textSelection = range
                            if range.length == 0 {
                                // Clicking inside a coded range selects that quotation.
                                model.selectedQuotationID = quotes.last {
                                    range.location >= $0.location && range.location <= NSMaxRange($0.range)
                                }?.id
                            }
                        },
                        onCode: { model.openCodePicker() },
                        onSplit: { model.split(segment.id) },
                        spokenWord: canPlayWords ? model.spokenWord(in: segment) : nil,
                        onPlayAt: canPlayWords ? { model.playWord(segment.id, atCharacter: $0) } : nil
                    )
                } else {
                    Text(highlighted(quotes))
                        .tint(.primary)   // words are links (click to play); keep them looking like text
                        .environment(\.openURL, OpenURLAction { url in
                            if NSEvent.modifierFlags.contains(.shift) {
                                model.extendSelection(to: segment.id)
                            } else if url.scheme == "hark-word", let t = Double(url.host() ?? "") {
                                model.playWord(segment.id, at: t)
                            }
                            return .handled
                        })
                        .lineSpacing(3)
                        .foregroundStyle(segment.text.isEmpty ? .tertiary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !segment.memo.isEmpty {
                    Label(segment.memo, systemImage: "note.text")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .font(.body)
            .frame(maxWidth: .infinity, alignment: .leading)

            // The code margin only takes room once the document has codes.
            if hasCodes {
                QuotationMargin(quotes: quotes)
                    .padding(.top, firstLineInset)
                    .frame(width: 140, alignment: .leading)
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 6)
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.accentColor.opacity(isSelected || isInRun ? 0.10 : isActive ? 0.08 : 0))
        }
        .overlay {
            if isSelected || isInRun { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.45)) }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded {
            if NSEvent.modifierFlags.contains(.shift) {
                // Shift inside the passage being edited extends the text selection instead.
                if !isSelected { model.extendSelection(to: segment.id) }
            } else {
                model.select(segment.id)
            }
        })
        .contextMenu { PassageMenu(document: document, segment: segment) }
    }

    @ViewBuilder private var gutter: some View {
        Group {
            if document.kind == .transcript {
                Button { model.play(segment) } label: {
                    Text(Exporter.clock(segment.start))
                        .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(!model.hasMedia)
                .help(model.hasMedia ? "Play from here" : "")
            } else {
                Text(segment.page.map { "p. \($0)" } ?? "¶ \(index + 1)")
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.caption.monospacedDigit())
        .frame(width: 56, alignment: .trailing)
        .padding(.top, firstLineInset)
    }

    /// Caption-sized text sits this far down to share a baseline with body text;
    /// none when the passage starts with its (caption-sized) speaker label.
    private var firstLineInset: CGFloat { segment.speaker.isEmpty ? 3 : 0 }

    /// Words can be clicked to play from them in transcripts with their recording loaded.
    private var canPlayWords: Bool {
        document.kind == .transcript && model.hasMedia && segment.end > segment.start
    }

    /// The passage text: coded ranges tinted in their first code's colour, each word a link
    /// that plays from when it was said, and the word being spoken highlighted.
    private func highlighted(_ quotes: [Quotation]) -> AttributedString {
        var out = tinted(quotes)
        guard canPlayWords, !segment.text.isEmpty else { return out }
        for w in segment.timedWords {
            if let r = Range(w.range, in: out) {
                out[r].link = URL(string: "hark-word://\(w.start)")
            }
        }
        // Only the passage under the playhead watches the clock, so only it redraws as words go by.
        if isActive || isSelected, let spoken = model.spokenWord(in: segment), let r = Range(spoken, in: out) {
            out[r].backgroundColor = Color.accentColor.opacity(0.32)
        }
        return out
    }

    private func tinted(_ quotes: [Quotation]) -> AttributedString {
        let text = segment.text.isEmpty ? "Empty passage" : segment.text
        guard !quotes.isEmpty, !segment.text.isEmpty else { return AttributedString(text) }
        let ns = text as NSString
        var cuts = Set([0, ns.length])
        for q in quotes where NSMaxRange(q.range) <= ns.length {
            cuts.insert(q.location)
            cuts.insert(NSMaxRange(q.range))
        }
        let points = cuts.sorted()
        var out = AttributedString()
        for (a, b) in zip(points, points.dropFirst()) where b > a {
            var piece = AttributedString(ns.substring(with: NSRange(location: a, length: b - a)))
            if let q = quotes.last(where: { $0.location <= a && NSMaxRange($0.range) >= b }),
               let code = q.codeIDs.first.flatMap(model.code) {
                piece.backgroundColor = code.color.opacity(q.id == model.selectedQuotationID ? 0.45 : 0.22)
            }
            out += piece
        }
        return out
    }
}

/// The right-hand margin: one entry per quotation, with a bar in its codes' colours.
struct QuotationMargin: View {
    @Environment(ProjectModel.self) private var model
    let quotes: [Quotation]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(quotes) { q in
                let codes = q.codeIDs.compactMap(model.code)
                Button {
                    model.select(q.segmentID)
                    model.selectedQuotationID = q.id
                } label: {
                    HStack(alignment: .top, spacing: 5) {
                        VStack(spacing: 1) {
                            ForEach(codes) { c in
                                RoundedRectangle(cornerRadius: 1.5).fill(c.color).frame(width: 3, height: 12)
                            }
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(codes) { c in
                                Text(c.name).lineLimit(1)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(q.id == model.selectedQuotationID ? .primary : .secondary)
                        if !q.comment.isEmpty {
                            Image(systemName: "text.bubble").font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help("“\(q.text)”" + (q.comment.isEmpty ? "" : "\n\n\(q.comment)"))
            }
        }
        .frame(minHeight: 16, alignment: .top)
    }
}

struct PassageMenu: View {
    @Environment(ProjectModel.self) private var model
    let document: Document
    let segment: Segment

    var body: some View {
        Button("Code Whole Passage…") {
            model.select(segment.id)
            model.textSelection = nil
            model.selectedQuotationID = nil
            model.openCodePicker()
        }
        if document.kind == .transcript {
            Button("Play from Here") { model.play(segment) }.disabled(!model.hasMedia)
        }
        Menu("Speaker") {
            // Right-clicking inside a Shift-click run labels the whole run.
            let run = model.selectedSegmentIDs
            let ids = run.contains(segment.id) ? run : [segment.id]
            ForEach(document.speakers, id: \.self) { name in
                Button(name) { model.setSpeaker(name, forPassages: ids); model.textCheckpointKey = nil }
            }
            if let next = document.speakerForKey(document.speakers.count + 1) {
                Button("New: \(next)") { model.setSpeaker(next, forPassages: ids); model.textCheckpointKey = nil }
            }
            if ids.contains(where: { id in document.segments.contains { $0.id == id && !$0.speaker.isEmpty } }) {
                Button("No Speaker") { model.setSpeaker("", forPassages: ids); model.textCheckpointKey = nil }
            }
            Divider()
            Button("Edit in Inspector") {
                model.select(segment.id)
                model.showInspector = true
            }
        }
        Divider()
        Button("Merge with Next") { model.mergeWithNext(segment.id) }
            .disabled(!model.canMergeWithNext(segment.id))
        Button("Insert Passage After") { model.insertSegment(after: segment.id) }
            .disabled(model.isLocked(document.id))
        Divider()
        Button("Delete Passage", role: .destructive) { model.deleteSegment(segment.id) }
            .disabled(model.isLocked(document.id))
    }
}
