import HarkCore
import SwiftUI

/// Everything coded with one code, across all documents.
struct CodeReportView: View {
    @Environment(ProjectModel.self) private var model
    let code: Code

    var body: some View {
        let quotes = model.quotations(withCode: code.id)
        let byDoc = model.documents.compactMap { doc -> (Document, [Quotation])? in
            let qs = quotes.filter { $0.documentID == doc.id }
            return qs.isEmpty ? nil : (doc, sorted(qs, in: doc))
        }

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(quotes.count, docs: byDoc.count)
                definition
                if !byDoc.isEmpty { distribution(byDoc) }

                if quotes.isEmpty {
                    ContentUnavailableView("No quotations yet",
                                           systemImage: "highlighter",
                                           description: Text("Open a document, highlight some words and press ⌘K to code them as “\(code.name)”."))
                }

                ForEach(byDoc, id: \.0.id) { doc, qs in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: doc.kind == .transcript ? "waveform" : "doc.text")
                            Text(doc.name).font(.headline)
                            Text("\(qs.count)").foregroundStyle(.secondary)
                        }
                        ForEach(qs) { q in QuoteCard(quote: q, code: code) }
                    }
                }

                SimilarSection(code: code)
            }
            .padding(24)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func sorted(_ qs: [Quotation], in doc: Document) -> [Quotation] {
        let order = Dictionary(uniqueKeysWithValues: doc.segments.enumerated().map { ($1.id, $0) })
        return qs.sorted { (order[$0.segmentID] ?? 0, $0.location) < (order[$1.segmentID] ?? 0, $1.location) }
    }

    private func header(_ count: Int, docs: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 10) {
                Circle().fill(code.color).frame(width: 14, height: 14)
                Text(code.name).font(.largeTitle.weight(.semibold)).lineLimit(1)
                Button { model.beginRename(.code(code.id)) } label: { Image(systemName: "pencil") }
                    .buttonStyle(.borderless)
                    .help("Rename")
                Spacer()
            }
            HStack(spacing: 6) {
                Text("\(count) quotation\(count == 1 ? "" : "s") · \(docs) of \(model.documents.count) document\(model.documents.count == 1 ? "" : "s")")
                    .foregroundStyle(.secondary)
                Text("·").foregroundStyle(.tertiary)
                Menu {
                    GroupMenuItems(code: code)
                } label: {
                    Label(code.groupID.flatMap(model.group)?.name ?? "No group", systemImage: "folder")
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .fixedSize()
                .help("The group (category) this code is filed under")
            }
            .font(.callout)
        }
    }

    private var definition: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Definition").font(.callout.weight(.medium))
            TextField("What does this code mean, and when should it be applied? A clear definition keeps your coding consistent.",
                      text: Binding(get: { code.definition }, set: { model.setDefinition($0, for: code.id) }),
                      axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...6)
        }
    }

    private func distribution(_ byDoc: [(Document, [Quotation])]) -> some View {
        let maxCount = byDoc.map(\.1.count).max() ?? 1
        return Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
            ForEach(byDoc, id: \.0.id) { doc, qs in
                GridRow {
                    Text(doc.name).font(.callout).lineLimit(1).frame(maxWidth: 200, alignment: .leading)
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(code.color.opacity(0.7))
                            .frame(width: max(4, geo.size.width * CGFloat(qs.count) / CGFloat(maxCount)))
                    }
                    .frame(height: 10)
                    Text("\(qs.count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        .gridColumnAlignment(.trailing)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct QuoteCard: View {
    @Environment(ProjectModel.self) private var model
    let quote: Quotation
    let code: Code

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5).fill(code.color).frame(width: 3)
            VStack(alignment: .leading, spacing: 5) {
                Text("“\(quote.text)”").textSelection(.enabled)
                HStack(spacing: 8) {
                    Text(model.citation(quote)).font(.caption).foregroundStyle(.secondary)
                    ForEach(quote.codeIDs.filter { $0 != code.id }.compactMap(model.code)) { other in
                        CodeChip(code: other, compact: true)
                    }
                    Spacer()
                    Button("Show in Context") { model.reveal(quote) }
                        .buttonStyle(.link)
                        .font(.caption)
                }
                if !quote.comment.isEmpty {
                    Label(quote.comment, systemImage: "text.bubble").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
        .contextMenu {
            Button("Show in Context") { model.reveal(quote) }
            Button("Remove “\(code.name)” from This Quotation") { model.removeCode(code.id, from: quote.id) }
        }
    }
}

/// Passages that read like this code's quotations but aren't coded with it yet.
private struct SimilarSection: View {
    @Environment(ProjectModel.self) private var model
    let code: Code

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Similar passages").font(.headline)
                    Text("Passages that resemble this code's quotations but aren't coded with it yet. Found by meaning, not just matching words. Runs on this Mac.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if model.similarRunningFor == code.id {
                    ProgressView().controlSize(.small)
                } else {
                    Button(model.similar[code.id] == nil ? "Find Similar" : "Search Again") {
                        model.findSimilar(to: code.id)
                    }
                    .disabled(model.count(of: code) == 0)
                }
            }
            if let results = model.similar[code.id] {
                if results.isEmpty {
                    Text("Nothing similar found.").foregroundStyle(.secondary)
                }
                ForEach(results, id: \.segID) { r in
                    if let seg = model.segment(r.segID), let doc = model.document(r.docID) {
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(seg.text).lineLimit(4).textSelection(.enabled)
                                Text(doc.name + (seg.speaker.isEmpty ? "" : ", \(seg.speaker)"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Button("Add to Code") {
                                    model.apply(code.id, to: .passage(doc: doc.id, segment: seg.id))
                                    model.similar[code.id]?.removeAll { $0.segID == seg.id }
                                }
                                Button("Show") { model.reveal(doc: doc.id, segment: seg.id) }
                                    .buttonStyle(.link)
                                    .font(.caption)
                            }
                        }
                        .padding(10)
                        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }
}

/// Project at a glance: documents, the codebook, and a code × document table.
struct OverviewView: View {
    @Environment(ProjectModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.projectName).font(.largeTitle.weight(.semibold))
                    let words = model.documents.reduce(0) { $0 + $1.wordCount }
                    Text("\(model.documents.count) documents · \(words.formatted()) words · \(model.codes.count) codes · \(model.quotations.count) quotations")
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Research question").font(.callout.weight(.medium))
                    TextField("What are you trying to find out? (Optional. It helps AI code suggestions focus.)",
                              text: Binding(get: { model.researchQuestion },
                                            set: { model.researchQuestion = $0; model.isDirty = true }),
                              axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)
                }

                if model.codes.isEmpty {
                    ContentUnavailableView("No codes yet", systemImage: "tag",
                                           description: Text("Open a document, highlight words and press ⌘K. Your codebook and a code-by-document table will appear here."))
                } else {
                    matrix
                }
            }
            .padding(24)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    /// Codebook rows × document columns, cells shaded by count. Groups get a subtotal row
    /// (quotations with any of the group's codes) above their codes.
    private var matrix: some View {
        let docs = model.documents
        let maxCell = max(1, model.codes.flatMap { c in docs.map { model.count(of: c, in: $0.id) } }.max() ?? 1)
        let sections: [(group: CodeGroup?, codes: [Code])] =
            model.groups.map { ($0, model.codes(inGroup: $0.id)) } + [(nil, model.codes(inGroup: nil))]
        return VStack(alignment: .leading, spacing: 8) {
            Text("Codes by document").font(.headline)
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 4, verticalSpacing: 4) {
                    GridRow {
                        Text("Code").font(.caption.weight(.semibold)).frame(width: 240, alignment: .leading)
                        ForEach(docs) { d in
                            Text(d.name)
                                .font(.caption)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .frame(width: 76)
                                .help(d.name)
                        }
                        Text("Total").font(.caption.weight(.semibold)).frame(width: 50)
                    }
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(sections, id: \.group?.id) { section in
                        if let g = section.group {
                            GridRow {
                                Button { model.selection = .group(g.id) } label: {
                                    Label(g.name, systemImage: "folder")
                                        .font(.callout.weight(.semibold))
                                        .lineLimit(1)
                                        .frame(width: 240, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                ForEach(docs) { d in
                                    let n = model.count(ofGroup: g.id, in: d.id)
                                    Text(n == 0 ? "" : "\(n)")
                                        .font(.callout.monospacedDigit().weight(.semibold))
                                        .frame(width: 76, height: 26)
                                        .background(Color.primary.opacity(n == 0 ? 0.03 : 0.07), in: RoundedRectangle(cornerRadius: 4))
                                }
                                Text("\(model.count(ofGroup: g.id))")
                                    .font(.callout.monospacedDigit().weight(.semibold)).frame(width: 50)
                            }
                            .padding(.top, 6)
                        } else if !model.groups.isEmpty && !section.codes.isEmpty {
                            GridRow {
                                Text("Not in a group").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                                    .frame(width: 240, alignment: .leading)
                            }
                            .padding(.top, 6)
                        }
                        ForEach(section.codes) { c in
                            GridRow {
                                Button { model.selection = .code(c.id) } label: {
                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 6) {
                                            Circle().fill(c.color).frame(width: 9, height: 9)
                                            Text(c.name).lineLimit(1)
                                        }
                                        if !c.definition.isEmpty {
                                            Text(c.definition).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                                .padding(.leading, 15)
                                        }
                                    }
                                    .padding(.leading, section.group == nil ? 0 : 18)
                                    .frame(width: 240, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                ForEach(docs) { d in
                                    let n = model.count(of: c, in: d.id)
                                    Text(n == 0 ? "" : "\(n)")
                                        .font(.callout.monospacedDigit())
                                        .frame(width: 76, height: 26)
                                        .background(c.color.opacity(n == 0 ? 0.04 : 0.12 + 0.5 * Double(n) / Double(maxCell)),
                                                    in: RoundedRectangle(cornerRadius: 4))
                                }
                                Text("\(model.count(of: c))").font(.callout.monospacedDigit()).frame(width: 50)
                            }
                        }
                    }
                }
                .padding(.bottom, 6)
            }
        }
    }
}

/// A group (category) of codes: its description, its codes, and every quotation under it.
struct GroupReportView: View {
    @Environment(ProjectModel.self) private var model
    let group: CodeGroup

    var body: some View {
        let members = model.codes(inGroup: group.id)
        let total = model.count(ofGroup: group.id)
        let docs = Set(model.quotations(inGroup: group.id).map(\.documentID)).count

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "folder").font(.title).foregroundStyle(.secondary)
                        Text(group.name).font(.largeTitle.weight(.semibold)).lineLimit(1)
                        Button { model.beginRename(.group(group.id)) } label: { Image(systemName: "pencil") }
                            .buttonStyle(.borderless)
                            .help("Rename")
                        Spacer()
                    }
                    Text("Code group · \(members.count) code\(members.count == 1 ? "" : "s") · \(total) quotation\(total == 1 ? "" : "s") · \(docs) of \(model.documents.count) document\(model.documents.count == 1 ? "" : "s")")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Description").font(.callout.weight(.medium))
                    TextField("What ties these codes together? This becomes the theme's description in your report.",
                              text: Binding(get: { group.memo }, set: { model.setGroupMemo($0, for: group.id) }),
                              axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(2...6)
                }

                if members.isEmpty {
                    ContentUnavailableView("No codes in this group yet", systemImage: "folder",
                                           description: Text("Drag codes onto “\(group.name)” in the sidebar, or right-click a code and choose Group."))
                } else {
                    codeTable(members)
                    ForEach(members) { c in
                        let qs = model.quotations(withCode: c.id)
                        if !qs.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    Circle().fill(c.color).frame(width: 10, height: 10)
                                    Text(c.name).font(.headline)
                                    Text("\(qs.count)").foregroundStyle(.secondary)
                                }
                                ForEach(qs) { q in QuoteCard(quote: q, code: c) }
                            }
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func codeTable(_ members: [Code]) -> some View {
        let maxCount = max(1, members.map { model.count(of: $0) }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(members) { c in
                let n = model.count(of: c)
                Button { model.selection = .code(c.id) } label: {
                    HStack(spacing: 10) {
                        Circle().fill(c.color).frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.name)
                            if !c.definition.isEmpty {
                                Text(c.definition).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer()
                        RoundedRectangle(cornerRadius: 2)
                            .fill(c.color.opacity(n == 0 ? 0 : 0.7))
                            .frame(width: 160 * CGFloat(n) / CGFloat(maxCount), height: 8)
                            .frame(width: 160, alignment: .leading)
                        Text("\(n)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width: 30, alignment: .trailing)
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Remove from “\(group.name)”") { model.move(codes: [c.id], to: nil) }
                }
                if c.id != members.last?.id { Divider().padding(.leading, 31) }
            }
        }
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }
}
