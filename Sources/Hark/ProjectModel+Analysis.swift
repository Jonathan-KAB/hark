import AppKit
import Foundation
import HarkCore
import UniformTypeIdentifiers

extension ProjectModel {

    // MARK: - Assistant

    var aiUnavailableReason: String? { Assistant.languageModelUnavailableReason }

    func summarize(_ docID: UUID) {
        guard let doc = document(docID), summarizingDocID == nil else { return }
        summarizingDocID = docID
        summaryProgress = 0
        Task {
            defer { summarizingDocID = nil }
            do {
                let summary = try await Assistant.summarize(doc.segments) { p in
                    Task { @MainActor in self.summaryProgress = p }
                }
                guard let i = docIndex(docID) else { return }
                checkpoint("Summarize", doc: docID)
                let header = "Summary (on-device AI, \(Date().formatted(date: .abbreviated, time: .omitted))):\n"
                documents[i].memo = header + summary + (documents[i].memo.isEmpty ? "" : "\n\n" + documents[i].memo)
            } catch {
                notice = Notice(text: error.localizedDescription, isError: true)
            }
        }
    }

    func suggestCodes(for docID: UUID) {
        guard let doc = document(docID) else { return }
        suggestionReview = SuggestionReview(documentID: docID)
        let existing = codes.map(\.name)
        let question = researchQuestion
        Task {
            do {
                let found = try await Assistant.suggestCodes(doc.segments, existingCodes: existing,
                                                             researchQuestion: question) { p in
                    Task { @MainActor in self.suggestionReview?.progress = p }
                }
                suggestionReview?.suggestions = found
                suggestionReview?.accepted = Set(found.map(\.id))
            } catch {
                suggestionReview?.error = error.localizedDescription
            }
            suggestionReview?.isRunning = false
        }
    }

    func applySuggestions() {
        guard let review = suggestionReview else { return }
        let chosen = review.suggestions.filter { review.accepted.contains($0.id) }
        suggestionReview = nil
        guard !chosen.isEmpty else { return }
        checkpoint("Apply Suggested Codes")
        for s in chosen {
            let code = codes.first { $0.name.caseInsensitiveCompare(s.codeName) == .orderedSame }
                ?? {
                    let c = Code(name: s.codeName, colorIndex: codes.count % Code.palette.count)
                    codes.append(c)
                    return c
                }()
            if let i = quotations.firstIndex(where: { $0.segmentID == s.segmentID && $0.range == s.range }) {
                if !quotations[i].codeIDs.contains(code.id) { quotations[i].codeIDs.append(code.id) }
            } else {
                quotations.append(Quotation(documentID: review.documentID, segmentID: s.segmentID,
                                            range: s.range, text: s.quote, codeIDs: [code.id]))
            }
        }
        notice = Notice(text: "Applied \(chosen.count) suggested code\(chosen.count == 1 ? "" : "s"). Check them: AI suggestions are a starting point, not an analysis.")
    }

    /// Passages across the project that read like this code's quotations but aren't coded with it.
    func findSimilar(to codeID: UUID) {
        let examples = quotations(withCode: codeID).map(\.text)
        guard !examples.isEmpty else {
            notice = Notice(text: "Code at least one quotation first, then Hark can find passages like it.")
            return
        }
        let coded = Set(quotations(withCode: codeID).map(\.segmentID))
        var lookup: [UUID: UUID] = [:]
        var candidates: [(id: UUID, text: String)] = []
        for doc in documents {
            for seg in doc.segments where !coded.contains(seg.id) {
                candidates.append((seg.id, seg.text))
                lookup[seg.id] = doc.id
            }
        }
        similarRunningFor = codeID
        Task.detached(priority: .userInitiated) {
            let ranked = Assistant.similarPassages(to: examples, candidates: candidates, limit: 12)
            await MainActor.run {
                self.similar[codeID] = ranked.compactMap { r in
                    lookup[r.id].map { (docID: $0, segID: r.id, distance: r.distance) }
                }
                self.similarRunningFor = nil
            }
        }
    }

    func keyTerms(for docID: UUID) -> [(term: String, count: Int)] {
        if let cached = keyTermsCache[docID] { return cached }
        let all = Assistant.keyTerms(documents: documents.map { $0.segments.map(\.text) })
        for (i, doc) in documents.enumerated() { keyTermsCache[doc.id] = all[i] }
        return keyTermsCache[docID] ?? []
    }

    // MARK: - Export

    private func savePanel(_ name: String, _ type: UTType) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-")
        panel.allowedContentTypes = [type]
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func write(_ text: String, to url: URL) {
        do { try text.write(to: url, atomically: true, encoding: .utf8) }
        catch { notice = Notice(text: "Couldn't save: \(error.localizedDescription)", isError: true) }
    }

    func exportDocument(_ format: Exporter.Format) {
        guard let doc = currentDocument,
              let url = savePanel("\(doc.name).\(format.ext)", format.type) else { return }
        write(Exporter.render(doc.segments, as: format, codes: { self.codeNames(for: $0) }), to: url)
    }

    func copyDocument() {
        guard let doc = currentDocument else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Exporter.plainText(doc.segments), forType: .string)
        notice = Notice(text: "Copied “\(doc.name)”.")
    }

    func saveRecording(_ docID: UUID) {
        guard let doc = document(docID), let src = mediaURL(for: doc),
              let dest = savePanel("\(doc.name).\(src.pathExtension)", UTType(filenameExtension: src.pathExtension) ?? .audio)
        else { return }
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: src, to: dest)
        } catch {
            notice = Notice(text: "Couldn't save the recording: \(error.localizedDescription)", isError: true)
        }
    }

    /// Where a quotation sits, for reports: "Interview 3, 12:04, Participant 2" or "Policy.pdf, p. 4".
    func citation(_ q: Quotation) -> String {
        guard let doc = document(q.documentID) else { return "" }
        var parts = [doc.name]
        if let seg = segment(q.segmentID) {
            if doc.kind == .transcript { parts.append(Exporter.clock(seg.start)) }
            if let page = seg.page { parts.append("p. \(page)") }
            if !seg.speaker.isEmpty { parts.append(seg.speaker) }
        }
        return parts.joined(separator: ", ")
    }

    private func sortedForReport(_ qs: [Quotation]) -> [Quotation] {
        let docOrder = Dictionary(uniqueKeysWithValues: documents.enumerated().map { ($1.id, $0) })
        let segOrder = Dictionary(uniqueKeysWithValues: documents.flatMap { d in
            d.segments.enumerated().map { ($1.id, $0) }
        })
        return qs.sorted {
            (docOrder[$0.documentID] ?? 0, segOrder[$0.segmentID] ?? 0, $0.location)
                < (docOrder[$1.documentID] ?? 0, segOrder[$1.segmentID] ?? 0, $1.location)
        }
    }

    /// A Word report: for each code, its definition and every quotation with its source.
    func exportReport(codes codeIDs: [UUID], title customTitle: String? = nil) {
        let title = customTitle ?? (codeIDs.count == 1 ? (code(codeIDs[0])?.name ?? "Code") : "\(projectName) – Codes")
        guard let url = savePanel("\(title).docx", UTType(filenameExtension: "docx") ?? .data) else { return }

        let doc = NSMutableAttributedString()
        func add(_ text: String, _ font: NSFont, color: NSColor = .black, spacing: CGFloat = 6, indent: CGFloat = 0) {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacing = spacing
            p.headIndent = indent
            p.firstLineHeadIndent = indent
            doc.append(NSAttributedString(string: text + "\n",
                                          attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p]))
        }
        let body = NSFont(name: "Helvetica", size: 11) ?? .systemFont(ofSize: 11)
        let italic = NSFontManager.shared.convert(body, toHaveTrait: .italicFontMask)
        let bold = NSFontManager.shared.convert(body, toHaveTrait: .boldFontMask)
        let grey = NSColor(white: 0.4, alpha: 1)

        add(title, .boldSystemFont(ofSize: 20), spacing: 4)
        add("\(projectName) · \(documents.count) document\(documents.count == 1 ? "" : "s") · exported \(Date().formatted(date: .long, time: .omitted))",
            body, color: grey, spacing: 14)
        if !researchQuestion.isEmpty { add("Research question: \(researchQuestion)", italic, spacing: 14) }

        // Codes in codebook order, under a heading for each group.
        let wanted = Set(codeIDs)
        var lastGroup: UUID?? = .none
        for c in codesInBookOrder where wanted.contains(c.id) {
            let id = c.id
            if wanted.count > 1, lastGroup != .some(c.groupID) {
                lastGroup = .some(c.groupID)
                if let g = c.groupID.flatMap(group) {
                    add(g.name.uppercased(), .boldSystemFont(ofSize: 13), color: grey, spacing: g.memo.isEmpty ? 10 : 2)
                    if !g.memo.isEmpty { add(g.memo, italic, color: grey, spacing: 10) }
                } else if !groups.isEmpty {
                    add("UNGROUPED CODES", .boldSystemFont(ofSize: 13), color: grey, spacing: 10)
                }
            }
            let qs = sortedForReport(quotations(withCode: id))
            let docsWith = Set(qs.map(\.documentID)).count
            add(c.name, .boldSystemFont(ofSize: 15), spacing: 2)
            add("\(qs.count) quotation\(qs.count == 1 ? "" : "s") in \(docsWith) document\(docsWith == 1 ? "" : "s")",
                body, color: grey, spacing: 6)
            if !c.definition.isEmpty { add("Definition: \(c.definition)", italic, spacing: 8) }
            for q in qs {
                add("“\(q.text)”", body, spacing: 1, indent: 18)
                add("— \(citation(q))", body, color: grey, spacing: q.comment.isEmpty ? 10 : 2, indent: 18)
                if !q.comment.isEmpty { add("Comment: \(q.comment)", italic, color: grey, spacing: 10, indent: 18) }
            }
            add("", bold, spacing: 10)
        }

        do {
            let data = try doc.data(from: NSRange(location: 0, length: doc.length),
                                    documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
            try data.write(to: url)
        } catch {
            notice = Notice(text: "Couldn't write the report: \(error.localizedDescription)", isError: true)
        }
    }

    func groupNames(for q: Quotation) -> [String] {
        var seen: [String] = []
        for id in q.codeIDs {
            if let g = code(id)?.groupID.flatMap(group), !seen.contains(g.name) { seen.append(g.name) }
        }
        return seen
    }

    func exportQuotationsCSV(code codeID: UUID? = nil, group groupID: UUID? = nil) {
        let name = codeID.flatMap(code)?.name ?? groupID.flatMap(group)?.name ?? "\(projectName) – Quotations"
        guard let url = savePanel("\(name).csv", .commaSeparatedText) else { return }
        let qs = sortedForReport(codeID.map(quotations(withCode:)) ?? groupID.map(quotations(inGroup:)) ?? quotations)
        let rows = qs.map { q -> [String] in
            let seg = segment(q.segmentID)
            let doc = document(q.documentID)
            return [doc?.name ?? "",
                    doc?.kind == .transcript ? Exporter.clock(seg?.start ?? 0) : "",
                    seg?.page.map(String.init) ?? "",
                    seg?.speaker ?? "",
                    q.codeIDs.compactMap { code($0)?.name }.joined(separator: "; "),
                    groupNames(for: q).joined(separator: "; "),
                    q.text, q.comment]
        }
        write(Exporter.csv(header: ["document", "time", "page", "speaker", "codes", "groups", "quotation", "comment"], rows: rows), to: url)
    }

    func exportCodebookCSV() {
        guard let url = savePanel("\(projectName) – Codebook.csv", .commaSeparatedText) else { return }
        let rows = codesInBookOrder.map { c in
            [c.groupID.flatMap(group)?.name ?? "", c.name, c.definition, String(count(of: c)),
             String(Set(quotations(withCode: c.id).map(\.documentID)).count)]
        }
        write(Exporter.csv(header: ["group", "code", "definition", "quotations", "documents"], rows: rows), to: url)
    }

    /// Code × document table of quotation counts.
    func exportMatrixCSV() {
        guard let url = savePanel("\(projectName) – Code-Document Table.csv", .commaSeparatedText) else { return }
        let rows = codesInBookOrder.map { c in
            [c.groupID.flatMap(group)?.name ?? "", c.name] + documents.map { String(count(of: c, in: $0.id)) } + [String(count(of: c))]
        }
        write(Exporter.csv(header: ["group", "code"] + documents.map(\.name) + ["total"], rows: rows), to: url)
    }
}
