// Headless checks of the project model: run scripts/test.sh
import AppKit
import Foundation

@MainActor func check(_ cond: Bool, _ msg: String) { print(cond ? "  ✓ \(msg)" : "  ✗ FAIL: \(msg)"); if !cond { failures += 1 } }
@MainActor var failures = 0

@main struct Harness { @MainActor static func main() async {
  let m = ProjectModel()
  let dir = ProcessInfo.processInfo.environment["HARK_FIXTURES"] ?? "."
  print("Import")
  m.importFiles([URL(fileURLWithPath: "\(dir)/interview.docx"), URL(fileURLWithPath: "\(dir)/interview.pdf"), URL(fileURLWithPath: "\(dir)/interview.txt")])
  check(m.documents.count == 3, "3 documents imported")
  check(m.documents[0].segments.count == 4 && m.documents[0].segments[1].speaker == "Participant 1", "docx passages + speakers")
  check(m.documents[1].segments.first?.page == 1, "pdf page numbers")
  guard case .document(let d0) = m.selection else { print("no selection"); return }
  m.selectionDidChange()
  let seg = m.documents[0].segments[3]   // "They didn't, really. I don't trust management ..."
  m.select(seg.id)

  print("Highlight-to-code")
  let ns = seg.text as NSString
  let r = ns.range(of: "I don't trust management")
  m.textSelection = r
  m.openCodePicker()
  check(m.codeTarget == .selection(doc: d0, segment: seg.id, range: r), "⌘K targets the selection")
  check(m.codeTargetPreview == "I don't trust management", "picker previews selected words")
  m.codeQuery = "Distrust"
  m.commitCodePicker(nil)
  check(m.codes.count == 1 && m.codes[0].name == "Distrust", "code created from typed name")
  check(m.quotations.count == 1 && m.quotations[0].text == "I don't trust management", "quotation created on exact words")
  let distrust = m.codes[0].id
  // Applying again with the same range adds to the same quotation, not a duplicate
  m.textSelection = r; m.openCodePicker(); m.codeQuery = "Management"; m.commitCodePicker(nil)
  check(m.quotations.count == 1 && m.quotations[0].codeIDs.count == 2, "second code joins the same quotation")
  check(m.recentCodeIDs.first == m.codes[1].id, "recent codes tracked")

  print("Editing keeps quotations attached")
  m.setText("Well, they didn't, really. I don't trust management to follow through on anything they promise.", for: seg.id)
  let q = m.quotations[0]
  check((m.segment(seg.id)!.text as NSString).substring(with: q.range) == "I don't trust management", "quotation range moved with edit before it")
  m.setText("Well, they didn't, really. I do not trust management to follow through on anything they promise.", for: seg.id)
  let q2 = m.quotations[0]
  check(q2.length > 0 && (m.segment(seg.id)!.text as NSString).substring(with: q2.range) == q2.text, "edit inside quotation keeps a consistent span")

  print("Split & merge")
  let text = m.segment(seg.id)!.text as NSString
  m.textSelection = NSRange(location: text.range(of: "I do not").location, length: 0)
  check(m.canSplitAtCursor(seg.id), "can split at cursor")
  let before = m.documents[0].segments.count
  m.split(seg.id)
  check(m.documents[0].segments.count == before + 1, "split adds a passage")
  let tail = m.documents[0].segments[4]
  check(tail.text.hasPrefix("I do not trust"), "tail starts at cursor: \(tail.text.prefix(20))")
  check(m.quotations[0].segmentID == tail.id && (tail.text as NSString).substring(with: m.quotations[0].range) == m.quotations[0].text, "quotation moved to new passage with correct range")
  m.mergeWithNext(seg.id)
  let merged = m.segment(seg.id)!
  check(m.documents[0].segments.count == before && m.quotations[0].segmentID == seg.id, "merge restores passage")
  check((merged.text as NSString).substring(with: m.quotations[0].range) == m.quotations[0].text, "quotation range correct after merge")

  print("Auto-code search matches")
  let matches = m.searchMatches("colleagues")
  check(matches.count == 3, "found 'colleagues' sentence in all 3 docs (\(matches.count))")
  m.searchText = "colleagues"
  m.beginAutoCode(); m.codeQuery = "Peer support"; m.commitCodePicker(nil)
  let peer = m.codes.first { $0.name == "Peer support" }!
  check(m.quotations(withCode: peer.id).count == 3, "auto-coded 3 sentences")
  check(m.quotations(withCode: peer.id).allSatisfy { $0.text.hasPrefix("Nobody explained") }, "codes whole sentence: \(m.quotations(withCode: peer.id)[0].text.prefix(40))")
  m.searchText = ""

  print("Counts & citation")
  check(m.count(of: peer, in: m.documents[1].id) == 1, "per-document count")
  check(m.citation(m.quotations(withCode: peer.id).first { $0.documentID == m.documents[1].id }!).contains("p. 1"), "pdf citation has page")

  print("Similar passages + key terms")
  let ex = m.quotations(withCode: distrust).map(\.text)
  let cands = m.documents.flatMap { d in d.segments.map { (id: $0.id, text: $0.text) } }
  let sim = Assistant.similarPassages(to: ex, candidates: cands, limit: 3)
  check(!sim.isEmpty, "similar passages ranked (\(sim.count))")
  let terms = m.keyTerms(for: m.documents[0].id)
  check(terms.contains { $0.term == "management" }, "key terms include 'management': \(terms.map(\.term))")

  print("Code groups")
  m.pickerGroupID = nil
  let g = m.createGroup(named: "Workplace", with: [distrust])
  check(m.code(distrust)?.groupID == g.id && m.codes(inGroup: g.id).count == 1, "group created holding a code")
  check(m.count(ofGroup: g.id) == m.quotations(withCode: distrust).count, "group counts its codes' quotations")
  check(m.createGroup(named: "workplace").id == g.id, "same name reuses the group")
  m.pickerGroupID = g.id
  m.select(m.documents[0].segments[1].id); m.textSelection = NSRange(location: 0, length: 8)
  m.openCodePicker(); m.codeQuery = "Scheduling"; m.commitCodePicker(nil)
  let sched = m.codes.first { $0.name == "Scheduling" }!
  check(sched.groupID == g.id, "picker files new codes in the chosen group")
  check(m.pickerCodes("work").contains { $0.id == sched.id }, "picker search matches group names")
  check(m.codesInBookOrder.first?.groupID == g.id, "codebook lists grouped codes first")
  m.move(codes: [sched.id], to: nil)
  check(m.code(sched.id)?.groupID == nil, "remove code from group")
  let um = UndoManager(); um.groupsByEvent = false; m.undoManager = um
  m.undoManager?.beginUndoGrouping(); m.deleteGroup(g.id); m.undoManager?.endUndoGrouping()
  check(m.groups.isEmpty && m.code(distrust)?.groupID == nil && m.code(distrust) != nil, "deleting a group keeps its codes")
  um.undo()
  check(m.groups.count == 1 && m.code(distrust)?.groupID == g.id, "undo restores the group")
  m.undoManager = nil
  m.pickerGroupID = nil

  print("Labelling speakers")
  do {
    let s = ProjectModel()
    let um = UndoManager(); um.groupsByEvent = false; s.undoManager = um
    let segs = (0..<6).map { Segment(start: Double($0 * 5), end: Double($0 * 5 + 5), text: "Line \($0)") }
    let doc = Document(name: "Untitled call", kind: .transcript, segments: segs)
    s.documents = [doc]
    s.selection = .document(doc.id); s.selectionDidChange()
    let ids = segs.map(\.id)
    check(doc.speakerForKey(1) == "Speaker 1" && doc.speakerForKey(2) == nil, "⌘1 starts Speaker 1; a skipped number does nothing")
    s.select(ids[0])
    um.beginUndoGrouping(); s.labelSpeaker(key: 1); um.endUndoGrouping()
    check(s.segment(ids[0])?.speaker == "Speaker 1" && s.selectedSegmentID == ids[1], "⌘1 labels the passage and moves to the next")
    um.beginUndoGrouping(); s.labelSpeaker(key: 2); um.endUndoGrouping()
    check(s.segment(ids[1])?.speaker == "Speaker 2" && s.selectedSegmentID == ids[2], "⌘2 adds Speaker 2")
    s.labelSpeaker(key: 5)
    check(s.segment(ids[2])?.speaker == "" && s.notice != nil && s.selectedSegmentID == ids[2], "⌘5 with two speakers explains instead of labelling")
    s.extendSelection(to: ids[4])
    check(s.selectedSegmentIDs == [ids[2], ids[3], ids[4]], "Shift-click selects a run of passages")
    s.extendSelection(by: 1)
    check(s.selectedSegmentIDs == Array(ids[2...5]), "⇧⌥⌘↓ grows the run")
    s.extendSelection(by: -1)
    um.beginUndoGrouping(); s.labelSpeaker(key: 1); um.endUndoGrouping()
    check([2, 3, 4].allSatisfy { s.segment(ids[$0])?.speaker == "Speaker 1" } && s.segment(ids[5])?.speaker == "",
          "a speaker key labels the whole run")
    check(s.selectedSegmentID == ids[5] && s.selectionEndID == nil, "…then moves past it, back to one passage")
    um.undo()
    check([2, 3, 4].allSatisfy { s.segment(ids[$0])?.speaker == "" } && s.segment(ids[1])?.speaker == "Speaker 2",
          "labelling a run is one undo step")
    um.undo()
    check(s.segment(ids[1])?.speaker == "" && s.segment(ids[0])?.speaker == "Speaker 1", "each key press is its own undo step")
    s.select(ids[0])
    s.extendSelection(to: ids[3])
    s.select(ids[1])
    check(s.selectedSegmentIDs == [ids[1]], "a plain click ends the run")
    um.beginUndoGrouping(); s.renameSpeaker("Speaker 1", to: "Interviewer", in: doc.id); um.endUndoGrouping()
    check(s.document(doc.id)?.speakers == ["Interviewer"] && s.document(doc.id)?.speakerForKey(1) == "Interviewer",
          "renamed speakers keep their number")
  }

  print("Save, reload, migrate")
  let url = URL(fileURLWithPath: "\(dir)/test.hark")
  try? FileManager.default.removeItem(at: url)
  m.projectURL = url
  check(m.saveProject(), "saved")
  let m2 = ProjectModel()
  m2.openProject(url)
  check(m2.groups.count == 1 && m2.code(distrust)?.groupID == m2.groups[0].id, "groups saved and reloaded")
  check(m2.documents.count == 3 && m2.codes.count == 4 && m2.quotations.count == m.quotations.count, "reloaded \(m2.documents.count) docs, \(m2.codes.count) codes, \(m2.quotations.count) quotes")
  let v1 = """
  {"localeID":"en-GB","sourceName":"Meeting.m4a","segments":[{"id":"\(UUID())","start":0,"end":2,"text":"Hello there","codeIDs":["11111111-1111-1111-1111-111111111111"]}],"codes":[{"id":"11111111-1111-1111-1111-111111111111","name":"Greeting","colorIndex":2}]}
  """
  let v1url = URL(fileURLWithPath: "\(dir)/old.hark"); try! v1.write(to: v1url, atomically: true, encoding: .utf8)
  let m3 = ProjectModel(); m3.openProject(v1url)
  check(m3.documents.count == 1 && m3.documents[0].name == "Meeting" && m3.quotations.count == 1 && m3.quotations[0].text == "Hello there", "v1 project migrated to quotations")

  print("Exports")
  let csv = Exporter.render(m.documents[0].segments, as: .csv, codes: { m.codeNames(for: $0) })
  check(csv.contains("Distrust; Management") || csv.contains("Management; Distrust"), "document CSV lists codes per passage")
  let delete = m.quotations[0].id
  m.deleteQuotation(delete)
  check(m.quotation(delete) == nil, "delete quotation")
  m.merge(code: m.codes[1].id, into: distrust)
  check(m.codes.count == 3, "merge codes")

  print("Transcription queue")
  if FileManager.default.fileExists(atPath: "\(dir)/speech.aiff") {
    m.importFiles([URL(fileURLWithPath: "\(dir)/speech.aiff")])
    let id = m.documents.last!.id
    check(m.document(id)?.kind == .transcript, "audio becomes a transcript document")
    for _ in 0..<600 where m.transcribingID != nil || !m.queue.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
    let words = m.document(id)?.segments.map(\.text).joined(separator: " ") ?? ""
    check(words.localizedCaseInsensitiveContains("open source"), "transcribed into the document: \(words.prefix(60))")

    print("Word timings")
    let doc = m.document(id)!
    let seg = doc.segments[0]
    check(!seg.words.isEmpty, "speech model gave word timings (\(seg.words.count) words)")
    let tw = seg.timedWords
    check(tw.count >= seg.words.count - 1 && zip(tw, tw.dropFirst()).allSatisfy { $0.start <= $1.start },
          "words located in the text, in time order")
    check(tw.allSatisfy { $0.start >= seg.start - 0.05 && $0.end <= seg.end + 0.5 }, "word times inside the passage")
    let ns = seg.text as NSString
    let openRange = ns.range(of: "open", options: .caseInsensitive)
    let openWord = tw.first { $0.range == openRange }
    check(openWord != nil, "can find the word “open”")
    // Playing from a word starts the recording there
    m.selection = .document(id); m.selectionDidChange()
    if let w = openWord {
      m.playWord(seg.id, at: w.start)
      check(m.selectedSegmentID == seg.id && abs(m.currentTime - w.start) < 0.3, "clicking a word seeks to it (\(String(format: "%.2f", w.start))s)")
      try? await Task.sleep(for: .milliseconds(150))
      check(m.spokenWord(in: m.segment(seg.id)!) != nil, "a word is highlighted while playing")
      m.togglePlay()
    }
    // Edits keep the timings of the words that are left
    m.setText("Well, " + seg.text, for: seg.id)
    let edited = m.segment(seg.id)!
    let openAfter = edited.timedWords.first { (edited.text as NSString).substring(with: $0.range).lowercased() == "open" }
    check(openAfter.map { abs($0.start - (openWord?.start ?? -1)) < 0.001 } ?? false, "an edit keeps other words' times")
    // Split at a word: the new passage starts exactly when that word was said
    let n = m.document(id)!.segments.count
    m.select(seg.id)
    m.textSelection = NSRange(location: (edited.text as NSString).range(of: "open", options: .caseInsensitive).location, length: 0)
    m.split(seg.id)
    let segs = m.document(id)!.segments
    check(segs.count == n + 1 && abs(segs[1].start - (openWord?.start ?? -1)) < 0.001, "split starts at the word's time")
    check(!segs[0].words.isEmpty && !segs[1].words.isEmpty, "word timings divided between the halves")
    m.mergeWithNext(segs[0].id)
    check(m.document(id)!.segments[0].words.count >= segs[0].words.count + segs[1].words.count, "merge joins word timings")
    // Saved and reloaded
    let wurl = URL(fileURLWithPath: "\(dir)/words.hark"); m.projectURL = nil
    m.projectURL = wurl; _ = m.saveProject()
    let m4 = ProjectModel(); m4.openProject(wurl)
    check(m4.document(id)?.segments[0].words == m.document(id)?.segments[0].words, "word timings saved and reloaded")
  }

  print("Estimated word times")
  var plain = Segment(start: 10, end: 14, text: "one two three four")
  let est = plain.timedWords
  check(est.count == 4 && abs(est[0].start - 10) < 0.001 && est[3].end <= 14.001 && est[2].start > est[1].start,
        "transcripts without word timings get evenly spread estimates")
  plain.end = 0
  check(plain.timedWords.isEmpty, "untimed text has no word times")

  print("Updates")
  check(Updater.isNewer("0.3.1", than: "0.3.0") && Updater.isNewer("0.10.0", than: "0.9.9")
        && Updater.isNewer("1.0", than: "0.9.9"), "newer versions are recognised")
  check(!Updater.isNewer("0.3.0", than: "0.3.0") && !Updater.isNewer("0.3", than: "0.3.0")
        && !Updater.isNewer("0.2.9", than: "0.3.0"), "same or older versions aren't offered")
  check(Updater.noteBlocks("## What's new\r\n\n- **Bold** `code`\n* Two\n\n\n\nOne\nparagraph\n\nEnd") == [
          NoteBlock(kind: .heading, text: "What's new"), NoteBlock(kind: .item, text: "**Bold** `code`"),
          NoteBlock(kind: .item, text: "Two"), NoteBlock(kind: .text, text: "One paragraph"), NoteBlock(kind: .text, text: "End")],
        "release notes become headings, items and paragraphs")
  check(Updater.noteBlocks(nil).isEmpty && Updater.noteBlocks("\n \n").isEmpty, "empty notes have no blocks")
  let releaseURL = URL(string: "https://example.invalid")!
  func rel(_ v: String, draft: Bool? = nil, pre: Bool? = nil) -> Updater.Release {
    Updater.Release(tag_name: "v\(v)", html_url: releaseURL, body: nil, assets: [], draft: draft, prerelease: pre)
  }
  let all = [rel("0.6.0"), rel("0.5.1", pre: true), rel("0.5.0"), rel("0.4.0", draft: true), rel("0.10.0"), rel("0.3.3"), rel("0.3.0")]
  check(Updater.releases(all, after: "0.3.3", upTo: "0.6.0").map(\.version) == ["0.6.0", "0.5.0"],
        "what's new lists published releases since the last version, newest first")
  check(Updater.releases(all, after: nil, upTo: "0.5.0").map(\.version) == ["0.5.0", "0.3.3", "0.3.0"],
        "release notes stop at the running version")
  check(ReleaseNotesView.inline("**Bold** and `code`").characters.count == "Bold and code".count, "inline Markdown is rendered")

  print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
  exit(failures == 0 ? 0 : 1)
}}
