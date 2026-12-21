// Renders the app's views to PNGs, without needing screen recording: run scripts/snapshot.sh
import AppKit
import HarkCore
import SwiftUI

@MainActor func render(_ window: NSWindow, _ name: String, _ out: String) async {
    for _ in 0..<6 { window.contentView?.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(120)) }
    let view = window.contentView!.superview!   // the frame view, so the toolbar is included
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    view.cacheDisplay(in: view.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
    print("wrote \(name).png")
}

@MainActor func part<V: View>(_ v: V, _ m: ProjectModel, _ name: String, _ out: String, width: CGFloat, height: CGFloat) async {
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                     styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
    w.contentView = NSHostingView(rootView: v.environment(m).frame(width: width, height: height))
    w.setFrameOrigin(NSPoint(x: -4000, y: 1000))
    w.orderFrontRegardless()
    await render(w, name, out)
    w.orderOut(nil)
}

@main struct Snapshot { @MainActor static func main() async {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    // HARK_APPEARANCE=dark (or light) renders in that appearance.
    switch ProcessInfo.processInfo.environment["HARK_APPEARANCE"] {
    case "dark": app.appearance = NSAppearance(named: .darkAqua)
    case "light": app.appearance = NSAppearance(named: .aqua)
    default: break
    }
    let out = CommandLine.arguments.dropFirst().first ?? "."
    let fixtures = ProcessInfo.processInfo.environment["HARK_FIXTURES"] ?? "."
    let m = ProjectModel()
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
    window.toolbarStyle = .unified
    let host = NSHostingView(rootView: ContentView().environment(m))
    host.sizingOptions = [.minSize]   // like the app's .contentMinSize window
    window.contentView = host
    window.setFrameOrigin(NSPoint(x: -4000, y: 0))
    window.orderFrontRegardless()

    if let audio = ProcessInfo.processInfo.environment["HARK_AUDIO"] {
        print("before import hosting frame:", host.frame)
        // A long recording, in a window the size of a laptop screen with the inspector open.
        window.setContentSize(NSSize(width: 970, height: 572))
        m.importFiles([URL(fileURLWithPath: audio)])
        try? await Task.sleep(for: .seconds(4))
        await render(window, "t1-transcribing", out)
        for _ in 0..<900 where m.transcribingID != nil || !m.queue.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
        print("segments:", m.documents.last?.segments.count ?? 0, "media:", m.hasMedia, "duration:", m.duration)
        await render(window, "t2-done", out)
        await part(Sidebar(), m, "t3-sidebar", out, width: 220, height: 500)
        let fresh = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 970, height: 572),
                             styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        let fh = NSHostingView(rootView: ContentView().environment(m)); fh.sizingOptions = [.minSize]
        fresh.contentView = fh
        fresh.setFrameOrigin(NSPoint(x: -4000, y: 2000)); fresh.orderFrontRegardless()
        await render(fresh, "t4-fresh", out)
        m.togglePlay()
        try? await Task.sleep(for: .seconds(2))
        print("playback: playing", m.isPlaying, "time", String(format: "%.1f", m.currentTime), "active passage", m.activeSegmentID != nil)
        if let seg = m.segment(m.activeSegmentID ?? UUID()) {
            print("spoken word:", m.spokenWord(in: seg).map { (seg.text as NSString).substring(with: $0) } ?? "none",
                  "· recorded word times:", seg.words.count)
        }
        await render(window, "t5-playing", out)
        m.togglePlay()
        exit(0)
    }

    m.selection = .overview
    await render(window, "1-welcome", out)

    m.importFiles(["interview.docx", "interview.pdf", "interview.txt"].map { URL(fileURLWithPath: "\(fixtures)/\($0)") })
    // Code a few things so the views have content.
    for (i, doc) in m.documents.enumerated() {
        m.selection = .document(doc.id); m.selectionDidChange()
        let seg = doc.segments[3]
        m.select(seg.id)
        let r = (seg.text as NSString).range(of: "trust management")
        if r.location != NSNotFound { m.textSelection = r; m.openCodePicker(); m.codeQuery = "Distrust"; m.commitCodePicker(nil) }
        let s1 = doc.segments[1]; m.select(s1.id)
        let r2 = (s1.text as NSString).range(of: "overwhelming")
        if r2.location != NSNotFound { m.textSelection = r2; m.openCodePicker(); m.codeQuery = "Overwhelmed"; m.commitCodePicker(nil) }
    }
    m.searchText = "colleagues"; m.beginAutoCode(); m.codeQuery = "Peer support"; m.commitCodePicker(nil); m.searchText = ""

    let emotions = m.createGroup(named: "Emotions", with: [m.codes.first { $0.name == "Overwhelmed" }!.id])
    m.createGroup(named: "Workplace", with: [m.codes.first { $0.name == "Distrust" }!.id])
    m.setGroupMemo("How participants felt during their first year.", for: emotions.id)
    m.createCode(named: "Relief", in: emotions.id)

    m.selection = .document(m.documents[0].id); m.selectionDidChange()
    m.select(m.documents[0].segments[3].id)
    await render(window, "2-document", out)
    m.selection = .code(m.codes[0].id)
    await render(window, "3-code", out)
    m.selection = .overview
    await render(window, "4-overview", out)
    m.selection = .group(emotions.id)
    await render(window, "5-group", out)

    // Panels the offscreen window doesn't draw, each in a window of its own.
    m.selection = .document(m.documents[0].id); m.selectionDidChange()
    m.select(m.documents[0].segments[1].id)
    await part(Sidebar(), m, "6-sidebar", out, width: 260, height: 600)
    await part(Inspector(), m, "7-inspector", out, width: 320, height: 760)
    m.extendSelection(to: m.documents[0].segments[3].id)
    await render(window, "2b-speaker-run", out)
    await part(Inspector(), m, "7b-inspector-run", out, width: 320, height: 500)
    m.selectedSegmentID = nil
    await part(Inspector(), m, "8-inspector-empty", out, width: 320, height: 500)
    m.select(m.documents[0].segments[1].id)
    m.textSelection = NSRange(location: 0, length: 8)
    m.openCodePicker()
    await part(CodePickerSheet(), m, "9-picker", out, width: 460, height: 420)
    m.codeQuery = "emo"
    await part(CodePickerSheet(), m, "10-picker-search", out, width: 460, height: 420)
    let notes = "## Label who's speaking\n\n- **Label speakers quickly.** Press **⌘1** to mark a passage as Speaker 1 and move straight to the next one.\n- **Search and code every match** with `Code All Matches…`, see [the website](https://example.invalid).\n\nMac users can update with **Hark → Check for Updates…**."
    let site = URL(string: "https://example.invalid")!
    await part(WhatsNewView(heading: "Hark has been updated to 0.6.0", releases: [
        Updater.Release(tag_name: "v0.6.0", html_url: site, body: notes, assets: [], published_at: "2026-12-21T10:00:00Z"),
        Updater.Release(tag_name: "v0.5.0", html_url: site, body: "- Similar passages on Windows and Linux.", assets: [], published_at: "2026-12-04T10:00:00Z"),
    ]) {}, m, "11-whats-new", out, width: 540, height: 560)
    exit(0)
}}
