import AppKit
import Foundation
import HarkCore
import NaturalLanguage

extension ProjectModel {

    // MARK: - Undo

    /// Saves the state an edit is about to change, so ⌘Z can restore it.
    /// `doc` limits the snapshot to one document; nil snapshots codes & quotations only.
    func checkpoint(_ action: String, doc docID: UUID? = nil) {
        let snapshot = Snapshot(documents: nil, document: docID.flatMap(document), codes: codes, groups: groups, quotations: quotations)
        register(snapshot, action)
    }

    /// Snapshot of every document, for changes to the document list itself.
    func checkpointAll(_ action: String) {
        register(Snapshot(documents: documents, document: nil, codes: codes, groups: groups, quotations: quotations), action)
    }

    struct Snapshot {
        var documents: [Document]?
        var document: Document?
        var codes: [Code]
        var groups: [CodeGroup]
        var quotations: [Quotation]
    }

    private func register(_ snapshot: Snapshot, _ action: String) {
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { model.restore(snapshot, action) }
        }
        undoManager?.setActionName(action)
        isDirty = true
    }

    private func restore(_ s: Snapshot, _ action: String) {
        // Register the inverse first, so redo works.
        let inverse = Snapshot(documents: s.documents == nil ? nil : documents,
                               document: s.document.flatMap { document($0.id) },
                               codes: codes, groups: groups, quotations: quotations)
        register(inverse, action)
        if let docs = s.documents {
            documents = docs
        } else if let doc = s.document, let i = docIndex(doc.id), !isLocked(doc.id) {
            documents[i] = doc
        }
        codes = s.codes
        groups = s.groups
        quotations = s.quotations
        textCheckpointKey = nil
        if let sel = selectedSegmentID, segment(sel) == nil { selectedSegmentID = nil }
        if let q = selectedQuotationID, quotation(q) == nil { selectedQuotationID = nil }
        if case .document(let id) = selection, document(id) == nil { selection = .overview }
        if case .code(let id) = selection, code(id) == nil { selection = .overview }
        if case .group(let id) = selection, group(id) == nil { selection = .overview }
    }

    /// One undo step per typing session in a field, rather than one per keystroke.
    func typingCheckpoint(_ key: String, _ action: String, doc: UUID? = nil) {
        guard textCheckpointKey != key else { return }
        checkpoint(action, doc: doc)
        textCheckpointKey = key
    }

    // MARK: - Passages

    func setText(_ text: String, for segID: UUID) {
        guard let (d, s) = locate(segID), documents[d].segments[s].text != text else { return }
        typingCheckpoint("text-\(segID)", "Typing", doc: documents[d].id)
        documents[d].segments[s].text = text
        relocateQuotations(in: segID, newText: text)
        isDirty = true
    }

    /// Keep quotation ranges pointing at the same words after the passage text changes.
    private func relocateQuotations(in segID: UUID, newText: String) {
        let ns = newText as NSString
        for i in quotations.indices where quotations[i].segmentID == segID {
            let q = quotations[i]
            if NSMaxRange(q.range) <= ns.length, ns.substring(with: q.range) == q.text { continue }
            let found = ns.range(of: q.text)
            if found.location != NSNotFound {
                quotations[i].range = found
            } else {
                // The quoted words themselves were edited: keep the span, refresh the copy.
                let loc = min(q.location, ns.length)
                let len = min(q.length, ns.length - loc)
                quotations[i].range = NSRange(location: loc, length: len)
                quotations[i].text = ns.substring(with: quotations[i].range)
            }
        }
        quotations.removeAll { $0.segmentID == segID && $0.length == 0 }
    }

    func setSpeaker(_ speaker: String, for segID: UUID) {
        guard let (d, s) = locate(segID), documents[d].segments[s].speaker != speaker else { return }
        typingCheckpoint("speaker-\(segID)", "Change Speaker", doc: documents[d].id)
        documents[d].segments[s].speaker = speaker
    }

    /// Renames a speaker everywhere in the document.
    func renameSpeaker(_ old: String, to new: String, in docID: UUID) {
        guard let d = docIndex(docID), !new.isEmpty, old != new else { return }
        checkpoint("Rename Speaker", doc: docID)
        for s in documents[d].segments.indices where documents[d].segments[s].speaker == old {
            documents[d].segments[s].speaker = new
        }
    }

    /// Labels several passages at once (a Shift-click run), as one undo step.
    func setSpeaker(_ speaker: String, forPassages ids: [UUID]) {
        guard ids.count > 1 else {
            if let id = ids.first { setSpeaker(speaker, for: id) }
            return
        }
        guard let (d, _) = locate(ids[0]) else { return }
        let targets = Set(ids)
        guard documents[d].segments.contains(where: { targets.contains($0.id) && $0.speaker != speaker }) else { return }
        typingCheckpoint("speaker-\(ids[0])-\(ids.count)", "Change Speaker", doc: documents[d].id)
        for s in documents[d].segments.indices where targets.contains(documents[d].segments[s].id) {
            documents[d].segments[s].speaker = speaker
        }
    }

    /// The passages a speaker shortcut labels: the selection, or while playing with nothing
    /// selected, the passage being heard.
    var speakerTargets: [UUID] {
        let ids = selectedSegmentIDs
        if !ids.isEmpty { return ids }
        return activeSegmentID.map { [$0] } ?? []
    }

    /// ⌘1–⌘9: label the selected passages with the document's nth speaker (the next number
    /// up starts a new speaker), then move on to the next passage, ready for the next label.
    func labelSpeaker(key n: Int) {
        guard let doc = currentDocument else { return }
        let targets = speakerTargets
        guard !targets.isEmpty else {
            notice = Notice(text: "Select a passage to label who's speaking.")
            return
        }
        guard let name = doc.speakerForKey(n) else {
            let next = doc.speakers.count + 1
            notice = Notice(text: "This document has \(doc.speakers.count) speaker\(doc.speakers.count == 1 ? "" : "s"). Press ⌘\(next) to add speaker \(next).")
            return
        }
        textCheckpointKey = nil   // each press is its own undo step
        setSpeaker(name, forPassages: targets)
        textCheckpointKey = nil
        guard selectedSegmentID != nil else { return }   // labelling what's playing: stay with the recording
        let list = visibleSegments
        if let last = targets.last, let i = list.firstIndex(where: { $0.id == last }), i + 1 < list.count {
            // Set directly rather than select(), so the recording doesn't jump.
            selectedSegmentID = list[i + 1].id
            selectedQuotationID = nil
            textSelection = nil
        } else {
            selectionEndID = nil
        }
    }

    /// Shift-click: select every passage from the selected one to this one.
    func extendSelection(to segID: UUID) {
        guard let anchor = selectedSegmentID else { select(segID); return }
        guard segID != anchor else { selectionEndID = nil; return }
        selectionEndID = segID
        textSelection = nil
        selectedQuotationID = nil
    }

    /// ⇧⌥⌘↑ / ⇧⌥⌘↓: grow or shrink the run of selected passages.
    func extendSelection(by offset: Int) {
        let list = visibleSegments
        guard let anchor = selectedSegmentID,
              let i = list.firstIndex(where: { $0.id == (selectionEndID ?? anchor) }) else { selectAdjacent(offset); return }
        extendSelection(to: list[max(0, min(list.count - 1, i + offset))].id)
    }

    func setNote(_ memo: String, for segID: UUID) {
        guard let (d, s) = locate(segID), documents[d].segments[s].memo != memo else { return }
        typingCheckpoint("note-\(segID)", "Edit Note", doc: documents[d].id)
        documents[d].segments[s].memo = memo
    }

    func setStart(_ t: Double, for segID: UUID) {
        guard let (d, s) = locate(segID) else { return }
        checkpoint("Change Timing", doc: documents[d].id)
        documents[d].segments[s].start = max(0, min(t, documents[d].segments[s].end - 0.1))
    }

    func setEnd(_ t: Double, for segID: UUID) {
        guard let (d, s) = locate(segID) else { return }
        checkpoint("Change Timing", doc: documents[d].id)
        let upper = duration > 0 ? duration : .greatestFiniteMagnitude
        documents[d].segments[s].end = min(upper, max(t, documents[d].segments[s].start + 0.1))
    }

    func deleteSegment(_ segID: UUID) {
        guard let (d, s) = locate(segID), !isLocked(documents[d].id) else { return }
        checkpoint("Delete Passage", doc: documents[d].id)
        documents[d].segments.remove(at: s)
        quotations.removeAll { $0.segmentID == segID }
        let segs = documents[d].segments
        selectedSegmentID = segs.indices.contains(s) ? segs[s].id : segs.last?.id
    }

    func canMergeWithNext(_ segID: UUID) -> Bool {
        guard let (d, s) = locate(segID) else { return false }
        return !isLocked(documents[d].id) && s + 1 < documents[d].segments.count
    }

    func mergeWithNext(_ segID: UUID) {
        guard canMergeWithNext(segID), let (d, s) = locate(segID) else { return }
        checkpoint("Merge Passages", doc: documents[d].id)
        let next = documents[d].segments.remove(at: s + 1)
        let first = documents[d].segments[s]
        let joiner = first.text.isEmpty || next.text.isEmpty ? "" : " "
        let offset = (first.text as NSString).length + (joiner as NSString).length
        documents[d].segments[s].text = first.text + joiner + next.text
        documents[d].segments[s].end = max(first.end, next.end)
        documents[d].segments[s].words = first.words + next.words
        documents[d].segments[s].memo = [first.memo, next.memo].filter { !$0.isEmpty }.joined(separator: "\n")
        for i in quotations.indices where quotations[i].segmentID == next.id {
            quotations[i].segmentID = first.id
            quotations[i].location += offset
        }
    }

    func canSplitAtPlayhead(_ segID: UUID) -> Bool {
        guard hasMedia, let seg = segment(segID), !isLocked(currentDocumentID) else { return false }
        return currentTime > seg.start + 0.1 && currentTime < seg.end - 0.1 && seg.text.contains(" ")
    }

    func canSplitAtCursor(_ segID: UUID) -> Bool {
        guard let seg = segment(segID), let sel = textSelection, !isLocked(currentDocumentID) else { return false }
        return sel.location > 0 && sel.location < (seg.text as NSString).length
    }

    /// Split at the text cursor if there is one, otherwise at the playhead.
    func split(_ segID: UUID) {
        if canSplitAtCursor(segID), let sel = textSelection {
            split(segID, at: sel.location, time: nil)
        } else if canSplitAtPlayhead(segID), let seg = segment(segID) {
            // Cut before the first word spoken after the playhead (but keep a word on each side).
            let words = seg.timedWords
            guard words.count > 1 else { return }
            let i = max(1, min(words.count - 1, words.firstIndex { $0.start >= currentTime - 0.02 } ?? words.count - 1))
            split(segID, at: words[i].range.location, time: nil)
        }
    }

    private func split(_ segID: UUID, at utf16Offset: Int, time: Double?) {
        guard let (d, s) = locate(segID) else { return }
        checkpoint("Split Passage", doc: documents[d].id)
        let seg = documents[d].segments[s]
        let ns = seg.text as NSString
        let headText = ns.substring(to: utf16Offset)
        let tailRaw = ns.substring(from: utf16Offset)
        let tailText = tailRaw.trimmingCharacters(in: .whitespaces)
        let trimmed = (tailRaw as NSString).length - (tailText as NSString).length
        let headTrimmed = headText.trimmingCharacters(in: .whitespaces)

        // With word timings, the cut falls exactly where the first word after it was spoken.
        let timed = seg.timedWords
        let tailWords = timed.filter { $0.range.location >= utf16Offset }
        let headWords = timed.filter { $0.range.location < utf16Offset }
        let splitTime: Double
        if let time { splitTime = time }
        else if let first = tailWords.first { splitTime = first.start }
        else if seg.end > seg.start {
            splitTime = seg.start + (seg.end - seg.start) * Double(utf16Offset) / Double(max(ns.length, 1))
        } else { splitTime = seg.start }

        // Recorded word timings go with their words (estimated ones are recomputed anyway).
        func stored(_ ws: [TimedWord]) -> [Word] {
            seg.words.isEmpty ? [] : ws.map { Word(text: ns.substring(with: $0.range), start: $0.start, end: $0.end) }
        }
        documents[d].segments[s].text = headTrimmed
        documents[d].segments[s].end = splitTime
        documents[d].segments[s].words = stored(headWords)
        var tail = Segment(start: splitTime, end: seg.end, text: tailText, speaker: seg.speaker, page: seg.page,
                           words: stored(tailWords))
        tail.memo = ""
        documents[d].segments.insert(tail, at: s + 1)

        // Quotations after the cut move to the new passage; ones spanning it are clipped.
        let headLen = (headTrimmed as NSString).length
        for i in quotations.indices where quotations[i].segmentID == segID {
            let q = quotations[i]
            if q.location >= utf16Offset {
                quotations[i].segmentID = tail.id
                quotations[i].location = max(0, q.location - utf16Offset - trimmed)
            } else if NSMaxRange(q.range) > headLen {
                quotations[i].length = max(0, headLen - q.location)
                quotations[i].text = (headTrimmed as NSString).substring(with: quotations[i].range)
            }
        }
        quotations.removeAll { $0.length == 0 }
        selectedSegmentID = tail.id
        textSelection = nil
    }

    func insertSegment(after segID: UUID?) {
        guard let docID = currentDocumentID, let d = docIndex(docID), !isLocked(docID) else { return }
        checkpoint("Insert Passage", doc: docID)
        let segs = documents[d].segments
        let i = segID.flatMap { id in segs.firstIndex { $0.id == id } } ?? (segs.count - 1)
        let prev = segs.indices.contains(i) ? segs[i] : nil
        let start = prev?.end ?? currentTime
        let nextStart = segs.indices.contains(i + 1) ? segs[i + 1].start : start + 3
        let timed = documents[d].kind == .transcript
        let seg = Segment(start: timed ? start : 0, end: timed ? max(start + 0.5, nextStart) : 0,
                          text: "", speaker: prev?.speaker ?? "", page: prev?.page)
        documents[d].segments.insert(seg, at: i + 1)
        selectedSegmentID = seg.id
        textCheckpointKey = "text-\(seg.id)"
    }

    // MARK: - Documents

    func beginRename(_ target: RenameTarget) {
        switch target {
        case .code(let id): renameText = code(id)?.name ?? ""
        case .document(let id): renameText = document(id)?.name ?? ""
        case .group(let id): renameText = group(id)?.name ?? ""
        }
        renameTarget = target
    }

    func commitRename() {
        defer { renameTarget = nil }
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let target = renameTarget else { return }
        switch target {
        case .code(let id):
            guard let i = codes.firstIndex(where: { $0.id == id }), codes[i].name != name else { return }
            checkpoint("Rename Code")
            codes[i].name = name
        case .group(let id):
            guard let i = groups.firstIndex(where: { $0.id == id }), groups[i].name != name else { return }
            checkpoint("Rename Group")
            groups[i].name = name
        case .document(let id):
            guard let i = docIndex(id), documents[i].name != name else { return }
            checkpointAll("Rename Document")
            documents[i].name = name
        }
    }

    func setDocumentMemo(_ memo: String, for docID: UUID) {
        guard let i = docIndex(docID), documents[i].memo != memo else { return }
        typingCheckpoint("docmemo-\(docID)", "Edit Memo", doc: docID)
        documents[i].memo = memo
    }

    func deleteDocument(_ docID: UUID) {
        guard let doc = document(docID), !isLocked(docID) else { return }
        let n = quotations(inDocument: docID).count
        let alert = NSAlert()
        alert.messageText = "Delete “\(doc.name)”?"
        alert.informativeText = (n > 0 ? "Its \(n) coded quotation\(n == 1 ? "" : "s") will be removed too. " : "")
            + "The original audio or document file isn't deleted. You can undo this with ⌘Z."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        checkpointAll("Delete Document")
        documents.removeAll { $0.id == docID }
        quotations.removeAll { $0.documentID == docID }
        keyTermsCache = [:]
        if currentDocumentID == docID { selection = documents.first.map { .document($0.id) } ?? .overview }
    }

    func moveDocuments(from source: IndexSet, to destination: Int) {
        checkpointAll("Reorder Documents")
        documents.move(fromOffsets: source, toOffset: destination)
    }

    // MARK: - Codes

    @discardableResult
    func createCode(named name: String, in groupID: UUID? = nil) -> Code {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = codes.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return existing
        }
        checkpoint("New Code")
        let code = Code(name: trimmed.isEmpty ? "New Code" : trimmed, colorIndex: codes.count % Code.palette.count,
                        groupID: groupID.flatMap { group($0)?.id })
        codes.append(code)
        return code
    }

    func newCodeFromSidebar(in groupID: UUID? = nil) {
        let code = createCode(named: uniqueName("New Code"), in: groupID)
        selection = .code(code.id)
        beginRename(.code(code.id))
    }

    func uniqueName(_ base: String) -> String {
        var name = base, n = 2
        while codes.contains(where: { $0.name == name }) { name = "\(base) \(n)"; n += 1 }
        return name
    }

    func setColor(_ colorIndex: Int, for codeID: UUID) {
        guard let i = codes.firstIndex(where: { $0.id == codeID }) else { return }
        checkpoint("Change Color")
        codes[i].colorIndex = colorIndex
    }

    func setDefinition(_ text: String, for codeID: UUID) {
        guard let i = codes.firstIndex(where: { $0.id == codeID }), codes[i].definition != text else { return }
        typingCheckpoint("def-\(codeID)", "Edit Definition")
        codes[i].definition = text
    }

    func deleteCode(_ codeID: UUID) {
        guard let code = code(codeID) else { return }
        let n = count(of: code)
        if n > 0 {
            let alert = NSAlert()
            alert.messageText = "Delete the code “\(code.name)”?"
            alert.informativeText = "It's applied to \(n) quotation\(n == 1 ? "" : "s"). The text stays; only the code is removed. You can undo this with ⌘Z."
            alert.addButton(withTitle: "Delete")
            alert.addButton(withTitle: "Cancel")
            alert.buttons.first?.hasDestructiveAction = true
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        checkpoint("Delete Code")
        codes.removeAll { $0.id == codeID }
        for i in quotations.indices { quotations[i].codeIDs.removeAll { $0 == codeID } }
        quotations.removeAll { $0.codeIDs.isEmpty }
        recentCodeIDs.removeAll { $0 == codeID }
        if selection == .code(codeID) { selection = .overview }
    }

    /// Merge one code into another: every quotation coded `from` gets `into`.
    func merge(code from: UUID, into: UUID) {
        guard from != into, code(from) != nil, code(into) != nil else { return }
        checkpoint("Merge Codes")
        for i in quotations.indices where quotations[i].codeIDs.contains(from) {
            quotations[i].codeIDs.removeAll { $0 == from }
            if !quotations[i].codeIDs.contains(into) { quotations[i].codeIDs.append(into) }
        }
        codes.removeAll { $0.id == from }
        recentCodeIDs.removeAll { $0 == from }
        if selection == .code(from) { selection = .code(into) }
    }

    // MARK: - Coding

    /// ⌘K: code the selected words, else the selected quotation, else the whole passage.
    func openCodePicker() {
        guard let docID = currentDocumentID else { return }
        if let segID = selectedSegmentID, let sel = textSelection, sel.length > 0 {
            codeTarget = .selection(doc: docID, segment: segID, range: sel)
        } else if let q = selectedQuotationID {
            codeTarget = .quotation(q)
        } else if let segID = selectedSegmentID {
            codeTarget = .passage(doc: docID, segment: segID)
        } else {
            notice = Notice(text: "Select some text (or a passage) to code it.")
            return
        }
        codeQuery = ""
    }

    var codeTargetPreview: String {
        switch codeTarget {
        case .selection(_, let seg, let range):
            guard let s = segment(seg) else { return "" }
            let ns = s.text as NSString
            return NSMaxRange(range) <= ns.length ? ns.substring(with: range) : ""
        case .passage(_, let seg): return segment(seg)?.text ?? ""
        case .quotation(let q): return quotation(q)?.text ?? ""
        case .search(let term): return "Every sentence containing “\(term)” in all documents (\(searchMatches(term).count) found)"
        case nil: return ""
        }
    }

    func pickerCodes(_ query: String) -> [Code] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let recent = recentCodeIDs.compactMap(code)
        let rest = codes.filter { c in !recent.contains(where: { $0.id == c.id }) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let all = recent + rest
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || ($0.groupID.flatMap(group)?.name.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    /// Apply the picked code (or create one named after the query) to the target.
    func commitCodePicker(_ codeID: UUID?) {
        guard let target = codeTarget else { return }
        let id = codeID ?? {
            let q = codeQuery.trimmingCharacters(in: .whitespaces)
            return q.isEmpty ? nil : createCode(named: q, in: pickerGroupID).id
        }()
        codeTarget = nil
        guard let id else { return }
        apply(id, to: target)
    }

    func apply(_ codeID: UUID, to target: CodeTarget) {
        recentCodeIDs.removeAll { $0 == codeID }
        recentCodeIDs.insert(codeID, at: 0)
        if recentCodeIDs.count > 6 { recentCodeIDs.removeLast() }

        switch target {
        case .selection(let doc, let seg, let range):
            addQuotation(doc: doc, segment: seg, range: range, code: codeID)
            textSelection = nil
        case .passage(let doc, let seg):
            guard let s = segment(seg) else { return }
            addQuotation(doc: doc, segment: seg, range: NSRange(location: 0, length: (s.text as NSString).length), code: codeID)
        case .quotation(let qid):
            guard let i = quotations.firstIndex(where: { $0.id == qid }), !quotations[i].codeIDs.contains(codeID) else { return }
            checkpoint("Apply Code")
            quotations[i].codeIDs.append(codeID)
        case .search(let term):
            autoCode(term, with: codeID)
        }
    }

    private func addQuotation(doc: UUID, segment segID: UUID, range: NSRange, code codeID: UUID) {
        guard let seg = segment(segID) else { return }
        let ns = seg.text as NSString
        // Trim surrounding spaces from the selection.
        var r = range
        while r.length > 0, ns.character(at: r.location) == 32 { r.location += 1; r.length -= 1 }
        while r.length > 0, ns.character(at: NSMaxRange(r) - 1) == 32 { r.length -= 1 }
        guard r.length > 0, NSMaxRange(r) <= ns.length else { return }

        if let i = quotations.firstIndex(where: { $0.segmentID == segID && $0.range == r }) {
            guard !quotations[i].codeIDs.contains(codeID) else { return }
            checkpoint("Apply Code")
            quotations[i].codeIDs.append(codeID)
            selectedQuotationID = quotations[i].id
        } else {
            checkpoint("Code Selection")
            let q = Quotation(documentID: doc, segmentID: segID, range: r, text: ns.substring(with: r), codeIDs: [codeID])
            quotations.append(q)
            selectedQuotationID = q.id
        }
    }

    func toggle(code codeID: UUID, onQuotation qid: UUID) {
        guard let i = quotations.firstIndex(where: { $0.id == qid }) else { return }
        if quotations[i].codeIDs.contains(codeID) {
            removeCode(codeID, from: qid)
        } else {
            checkpoint("Apply Code")
            quotations[i].codeIDs.append(codeID)
        }
    }

    /// Removing a quotation's last code removes the quotation.
    func removeCode(_ codeID: UUID, from qid: UUID) {
        guard let i = quotations.firstIndex(where: { $0.id == qid }) else { return }
        checkpoint("Remove Code")
        quotations[i].codeIDs.removeAll { $0 == codeID }
        if quotations[i].codeIDs.isEmpty {
            quotations.remove(at: i)
            if selectedQuotationID == qid { selectedQuotationID = nil }
        }
    }

    func deleteQuotation(_ qid: UUID) {
        checkpoint("Delete Quotation")
        quotations.removeAll { $0.id == qid }
        if selectedQuotationID == qid { selectedQuotationID = nil }
    }

    func setComment(_ text: String, for qid: UUID) {
        guard let i = quotations.firstIndex(where: { $0.id == qid }), quotations[i].comment != text else { return }
        typingCheckpoint("comment-\(qid)", "Edit Comment")
        quotations[i].comment = text
    }

    // MARK: - Search & auto-coding

    /// Every sentence in the project that contains `term`.
    func searchMatches(_ term: String) -> [(doc: UUID, seg: UUID, range: NSRange)] {
        let t = term.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return [] }
        let tokenizer = NLTokenizer(unit: .sentence)
        var out: [(UUID, UUID, NSRange)] = []
        for doc in documents {
            for seg in doc.segments where seg.text.localizedCaseInsensitiveContains(t) {
                tokenizer.string = seg.text
                var seen = Set<Int>()
                for r in tokenizer.tokens(for: seg.text.startIndex..<seg.text.endIndex) {
                    let sentence = seg.text[r]
                    guard sentence.localizedCaseInsensitiveContains(t) else { continue }
                    var ns = NSRange(r, in: seg.text)
                    // Drop trailing whitespace from the sentence range.
                    let str = seg.text as NSString
                    while ns.length > 0, CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(str.character(at: NSMaxRange(ns) - 1)) ?? " ") {
                        ns.length -= 1
                    }
                    if seen.insert(ns.location).inserted { out.append((doc.id, seg.id, ns)) }
                }
            }
        }
        return out
    }

    func beginAutoCode() {
        let term = searchText.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return }
        codeTarget = .search(term)
        codeQuery = ""
    }

    private func autoCode(_ term: String, with codeID: UUID) {
        let matches = searchMatches(term)
        guard !matches.isEmpty else { return }
        checkpoint("Auto-code “\(term)”")
        var added = 0
        for m in matches {
            guard let seg = segment(m.seg) else { continue }
            if let i = quotations.firstIndex(where: { $0.segmentID == m.seg && $0.range == m.range }) {
                if !quotations[i].codeIDs.contains(codeID) { quotations[i].codeIDs.append(codeID); added += 1 }
            } else {
                quotations.append(Quotation(documentID: m.doc, segmentID: m.seg, range: m.range,
                                            text: (seg.text as NSString).substring(with: m.range), codeIDs: [codeID]))
                added += 1
            }
        }
        notice = Notice(text: "Coded \(added) sentence\(added == 1 ? "" : "s") containing “\(term)” as \(code(codeID)?.name ?? "").")
    }
}
