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
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("Report for “\(code.name)” (Word)…") { model.exportReport(codes: [code.id]) }
                    Button("Quotations (CSV)…") { model.exportQuotationsCSV(code: code.id) }
                } label: {
                    ToolbarIcon("Export", symbol: "square.and.arrow.up")
                }
                .menuIndicator(.hidden)
                .disabled(quotes.isEmpty)
                .help("Export this code's quotations")
            }
        }
    }

    private func sorted(_ qs: [Quotation], in doc: Document) -> [Quotation] {
        let order = Dictionary(uniqueKeysWithValues: doc.segments.enumerated().map { ($1.id, $0) })
        return qs.sorted { (order[$0.segmentID] ?? 0, $0.location) < (order[$1.segmentID] ?? 0, $1.location) }
    }

    private func header(_ count: Int, docs: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle().fill(code.color).frame(width: 14, height: 14)
            Text(code.name).font(.largeTitle.weight(.semibold))
            Button { model.beginRename(.code(code.id)) } label: { Image(systemName: "pencil") }
                .buttonStyle(.borderless)
                .help("Rename")
            Spacer()
            Text("\(count) quotation\(count == 1 ? "" : "s") · \(docs) of \(model.documents.count) document\(model.documents.count == 1 ? "" : "s")")
                .foregroundStyle(.secondary)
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
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(byDoc, id: \.0.id) { doc, qs in
                HStack(spacing: 8) {
                    Text(doc.name).font(.caption).lineLimit(1).frame(width: 160, alignment: .trailing)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(code.color.opacity(0.7))
                        .frame(width: max(4, 240 * CGFloat(qs.count) / CGFloat(maxCount)), height: 10)
                    Text("\(qs.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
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
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("All Codes Report (Word)…") { model.exportReport(codes: model.codes.map(\.id)) }
                    Button("All Quotations (CSV)…") { model.exportQuotationsCSV() }
                    Button("Codebook (CSV)…") { model.exportCodebookCSV() }
                    Button("Code-Document Table (CSV)…") { model.exportMatrixCSV() }
                } label: {
                    ToolbarIcon("Export", symbol: "square.and.arrow.up")
                }
                .menuIndicator(.hidden)
                .disabled(model.codes.isEmpty)
                .help("Export reports for your write-up")
            }
        }
    }

    /// Codebook rows × document columns, cells shaded by count.
    private var matrix: some View {
        let docs = model.documents
        let maxCell = max(1, model.codes.flatMap { c in docs.map { model.count(of: c, in: $0.id) } }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Codes by document").font(.headline)
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 4, verticalSpacing: 4) {
                    GridRow {
                        Text("Code").font(.caption.weight(.semibold)).frame(width: 220, alignment: .leading)
                        ForEach(docs) { d in
                            Text(d.name)
                                .font(.caption)
                                .lineLimit(2)
                                .frame(width: 76)
                                .multilineTextAlignment(.center)
                                .help(d.name)
                        }
                        Text("Total").font(.caption.weight(.semibold)).frame(width: 50)
                    }
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(model.codes) { c in
                        GridRow {
                            Button { model.selection = .code(c.id) } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        Circle().fill(c.color).frame(width: 9, height: 9)
                                        Text(c.name).lineLimit(1)
                                    }
                                    if !c.definition.isEmpty {
                                        Text(c.definition).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                                .frame(width: 220, alignment: .leading)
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
                            Text("\(model.count(of: c))").font(.callout.monospacedDigit().weight(.medium)).frame(width: 50)
                        }
                    }
                }
                .padding(.bottom, 6)
            }
        }
    }
}
