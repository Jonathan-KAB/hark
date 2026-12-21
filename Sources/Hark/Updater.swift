import AppKit
import CryptoKit
import Foundation
import Observation
import SwiftUI

/// Checks GitHub for a newer release and, when the user agrees, downloads it, checks it
/// against the release's SHA256SUMS.txt, swaps it in for the running app and relaunches.
@MainActor @Observable
final class Updater {
    static let shared = Updater()

    static let repo = "Jonathan-KAB/hark"
    private static let autoKey = "checkForUpdatesAutomatically"
    private static let lastCheckKey = "lastUpdateCheck"
    private static let skippedKey = "skippedUpdateVersion"
    private static let lastRunKey = "lastRunVersion"
    static let releasesPage = URL(string: "https://github.com/\(repo)/releases")!

    private var notesWindow: NSWindow?

    private(set) var isBusy = false

    var checksAutomatically: Bool {
        get { access(keyPath: \.checksAutomatically); return UserDefaults.standard.object(forKey: Self.autoKey) as? Bool ?? true }
        set { withMutation(keyPath: \.checksAutomatically) { UserDefaults.standard.set(newValue, forKey: Self.autoKey) } }
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
        }
        let tag_name: String
        let html_url: URL
        let body: String?
        let assets: [Asset]
        var published_at: String? = nil
        var draft: Bool? = nil
        var prerelease: Bool? = nil
        var version: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }
        var date: Date? { published_at.flatMap { try? Date($0, strategy: .iso8601) } }
        func asset(_ name: String) -> URL? { assets.first { $0.name == name }?.browser_download_url }
    }

    /// The first time a new version runs, shows what changed. Otherwise, once a day at
    /// most, checks quietly: says nothing unless there's an update.
    func checkOnLaunch() {
        if showWhatsNewAfterUpdate() { return }
        guard checksAutomatically else { return }
        let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 24 * 3600 else { return }
        Task { await check(userInitiated: false) }
    }

    func check(userInitiated: Bool) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        let release: Release
        do {
            release = try await latestRelease()
            UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
        } catch {
            if userInitiated { alert("Couldn't check for updates", error.localizedDescription) }
            return
        }
        guard Self.isNewer(release.version, than: Self.currentVersion) else {
            if userInitiated { alert("Hark is up to date", "You have the latest version, \(Self.currentVersion).") }
            return
        }
        if !userInitiated, UserDefaults.standard.string(forKey: Self.skippedKey) == release.version { return }
        await offer(release, userInitiated: userInitiated)
    }

    func latestRelease() async throws -> Release {
        try await fetch("releases/latest")
    }

    /// Recent releases, newest first.
    func recentReleases() async throws -> [Release] {
        try await fetch("releases?per_page=30")
    }

    private func fetch<T: Decodable>(_ path: String) async throws -> T {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/\(path)")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Hark/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("GitHub didn't answer. Try again later.") }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: What's new

    /// Records the version that's running. If it's newer than the one that ran last, shows
    /// the notes of every release in between and returns true.
    private func showWhatsNewAfterUpdate() -> Bool {
        // A bare executable (swift run) has no version of its own to compare.
        guard Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") != nil else { return false }
        let defaults = UserDefaults.standard
        let current = Self.currentVersion
        let previous = defaults.string(forKey: Self.lastRunKey)
        defaults.set(current, forKey: Self.lastRunKey)
        if let previous {
            guard Self.isNewer(current, than: previous) else { return false }
            Task { await showWhatsNew(since: previous) }
            return true
        }
        // Versions before this one didn't record themselves. Someone who has checked for
        // updates has used Hark before, so show them this version's notes.
        guard defaults.object(forKey: Self.lastCheckKey) != nil else { return false }
        Task { await showWhatsNew(since: nil) }
        return true
    }

    /// Hark → What's New in Hark: the notes of recent releases, up to the one running.
    func showReleaseNotes() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let all = Self.releases(try await recentReleases(), after: nil, upTo: Self.currentVersion)
            guard !all.isEmpty else { NSWorkspace.shared.open(Self.releasesPage); return }
            presentNotes(Array(all.prefix(10)), title: "What's New in Hark")
        } catch {
            alert("Couldn't get the release notes", error.localizedDescription)
        }
    }

    /// Quietly, after an update: shows the releases newer than `since`, or just this one.
    private func showWhatsNew(since previous: String?) async {
        guard let all = try? await recentReleases() else { return }
        let shown = previous.map { Self.releases(all, after: $0, upTo: Self.currentVersion) }
            ?? all.filter { $0.version == Self.currentVersion }
        guard !shown.isEmpty else { return }
        presentNotes(shown, title: "Hark has been updated to \(Self.currentVersion)")
    }

    private func presentNotes(_ releases: [Release], title: String) {
        let view = WhatsNewView(heading: title, releases: releases) { [weak self] in self?.notesWindow?.close() }
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = []
        let window = notesWindow ?? NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable],
                                             backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "What's New in Hark"
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 540, height: 560))
        window.contentMinSize = NSSize(width: 420, height: 320)
        window.center()
        notesWindow = window
        window.makeKeyAndOrderFront(nil)
    }

    /// Published releases newer than `after` (if given) and no newer than `upTo`, newest first.
    nonisolated static func releases(_ all: [Release], after: String?, upTo: String) -> [Release] {
        all.filter { r in
            r.draft != true && r.prerelease != true && !isNewer(r.version, than: upTo)
                && after.map { isNewer(r.version, than: $0) } ?? true
        }
        .sorted { isNewer($0.version, than: $1.version) }
    }

    // MARK: Installing

    private func offer(_ release: Release, userInitiated: Bool) async {
        // Every release since the running one, so nothing skipped goes unmentioned.
        let since = (try? await recentReleases()).map { Self.releases($0, after: Self.currentVersion, upTo: release.version) } ?? []
        let notes = since.isEmpty ? [release] : since
        let alert = NSAlert()
        alert.messageText = "Hark \(release.version) is available"
        alert.informativeText = "You have \(Self.currentVersion)."
            + (notes.count > 1 ? " Here's what's changed in the \(notes.count) releases since." : "")
        if notes.contains(where: { !Self.noteBlocks($0.body).isEmpty }) {
            let size = NSSize(width: 440, height: 280)
            let host = NSHostingView(rootView: ReleaseNotesView(releases: notes, compact: true)
                .frame(width: size.width, height: size.height))
            host.frame = NSRect(origin: .zero, size: size)
            alert.accessoryView = host
        }
        let canInstall = installLocation != nil && release.asset("Hark.zip") != nil
        alert.addButton(withTitle: canInstall ? "Install and Relaunch" : "Download")
        alert.addButton(withTitle: "Later")
        if !userInitiated { alert.addButton(withTitle: "Skip This Version") }
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if canInstall { Task { await install(release) } } else { NSWorkspace.shared.open(release.html_url) }
        case .alertThirdButtonReturn:
            UserDefaults.standard.set(release.version, forKey: Self.skippedKey)
        default: break
        }
    }

    /// The running app's bundle, if it's a .app we're allowed to replace.
    private var installLocation: URL? {
        let url = Bundle.main.bundleURL
        guard url.pathExtension == "app",
              FileManager.default.isWritableFile(atPath: url.deletingLastPathComponent().path) else { return nil }
        return url
    }

    private func install(_ release: Release) async {
        let model = ProjectModel.shared
        guard let target = installLocation else { return }
        if model.transcribingID != nil || model.isRecording {
            alert("Finish transcribing first", "Hark needs to restart to update. Install the update once the current transcription or recording is done (Hark → Check for Updates…).")
            return
        }
        guard model.confirmDiscardChanges() else { return }
        model.isDirty = false

        isBusy = true
        defer { isBusy = false }
        model.notice = Notice(text: "Downloading Hark \(release.version)…")
        do {
            let fm = FileManager.default
            let fresh = try await prepare(release)
            let work = fresh.deletingLastPathComponent()

            // Move the running copy aside (it keeps working from its new place), then put the new one in.
            let old = work.appendingPathComponent("Hark-previous.app")
            try fm.moveItem(at: target, to: old)
            do {
                try fm.moveItem(at: fresh, to: target)
            } catch {
                try? fm.moveItem(at: old, to: target)
                throw error
            }
            relaunch(target)
        } catch {
            model.notice = Notice(text: "Update failed: \(error.localizedDescription)", isError: true)
        }
    }

    /// Downloads the release's Hark.zip into a temporary folder, checks it against
    /// SHA256SUMS.txt and unpacks it. Returns the unpacked Hark.app.
    func prepare(_ release: Release) async throws -> URL {
        guard let zipURL = release.asset("Hark.zip") else { throw UpdateError("This release has no Hark.zip.") }
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("HarkUpdate-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)

        let (downloaded, _) = try await URLSession.shared.download(from: zipURL)
        let zip = work.appendingPathComponent("Hark.zip")
        try fm.moveItem(at: downloaded, to: zip)

        guard let sumsURL = release.asset("SHA256SUMS.txt") else { throw UpdateError("This release has no checksums.") }
        let (sums, _) = try await URLSession.shared.data(from: sumsURL)
        let expected = String(decoding: sums, as: UTF8.self)
            .split(separator: "\n")
            .first { $0.hasSuffix(" Hark.zip") }?
            .split(separator: " ").first.map(String.init)
        let actual = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
        guard let expected, expected.lowercased() == actual else {
            throw UpdateError("The download didn't match its checksum, so it wasn't installed.")
        }

        try run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        try? fm.removeItem(at: zip)
        let fresh = work.appendingPathComponent("Hark.app")
        guard let info = Bundle(url: fresh),
              info.bundleIdentifier == Bundle.main.bundleIdentifier ?? info.bundleIdentifier,
              (info.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) == release.version else {
            throw UpdateError("The download wasn't the expected Hark \(release.version).")
        }
        try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", fresh.path])
        return fresh
    }

    /// Opens the new copy once this process has exited.
    private func relaunch(_ app: URL) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\""
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, app.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    private func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw UpdateError("Couldn't unpack the update.") }
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    /// A release's notes as headings, list items and paragraphs. Each block's text keeps its
    /// inline Markdown (bold, code, links) for the view to render.
    nonisolated static func noteBlocks(_ body: String?) -> [NoteBlock] {
        var blocks: [NoteBlock] = []
        var paragraph = false   // whether the last block is a paragraph that can take more lines
        for raw in (body ?? "").split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { paragraph = false; continue }
            if line.hasPrefix("#") {
                blocks.append(NoteBlock(kind: .heading, text: line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
                paragraph = false
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                blocks.append(NoteBlock(kind: .item, text: String(line.dropFirst(2))))
                paragraph = false
            } else if paragraph {
                blocks[blocks.count - 1].text += " " + line
            } else {
                blocks.append(NoteBlock(kind: .text, text: line))
                paragraph = true
            }
        }
        return blocks
    }

    /// Compares dotted versions numerically: 0.10.0 is newer than 0.9.2.
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}

struct UpdateError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct NoteBlock: Equatable {
    enum Kind { case heading, item, text }
    let kind: Kind
    var text: String
}

/// Release notes, newest release first, with their Markdown rendered.
struct ReleaseNotesView: View {
    let releases: [Updater.Release]
    var compact = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: compact ? 14 : 22) {
                ForEach(releases, id: \.tag_name) { release in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Hark \(release.version)").font(compact ? .headline : .title3.bold())
                            Spacer()
                            if let date = release.date {
                                Text(date, format: .dateTime.day().month(.wide).year())
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        ForEach(Array(Updater.noteBlocks(release.body).enumerated()), id: \.offset) { _, block in
                            row(block)
                        }
                    }
                }
            }
            .padding(compact ? 10 : 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
    }

    @ViewBuilder private func row(_ block: NoteBlock) -> some View {
        switch block.kind {
        case .heading:
            Text(Self.inline(block.text)).font(.headline).padding(.top, 2)
        case .item:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•").foregroundStyle(.secondary)
                Text(Self.inline(block.text)).fixedSize(horizontal: false, vertical: true)
            }
        case .text:
            Text(Self.inline(block.text)).fixedSize(horizontal: false, vertical: true)
        }
    }

    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

/// The What's New window: release notes, with a way to see every release.
struct WhatsNewView: View {
    let heading: String
    let releases: [Updater.Release]
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text(heading).font(.title2.bold())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .top], 20).padding(.bottom, 4)
            ReleaseNotesView(releases: releases)
            Divider()
            HStack {
                Button("All Releases") { NSWorkspace.shared.open(Updater.releasesPage) }
                Spacer()
                Button("OK", action: close).keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
    }
}
