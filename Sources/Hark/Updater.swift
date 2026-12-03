import AppKit
import CryptoKit
import Foundation
import Observation

/// Checks GitHub for a newer release and, when the user agrees, downloads it, checks it
/// against the release's SHA256SUMS.txt, swaps it in for the running app and relaunches.
@MainActor @Observable
final class Updater {
    static let shared = Updater()

    static let repo = "Jonathan-KAB/hark"
    private static let autoKey = "checkForUpdatesAutomatically"
    private static let lastCheckKey = "lastUpdateCheck"
    private static let skippedKey = "skippedUpdateVersion"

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
        var version: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }
        func asset(_ name: String) -> URL? { assets.first { $0.name == name }?.browser_download_url }
    }

    /// Once a day at most, quietly: says nothing unless there's an update.
    func checkOnLaunch() {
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
        offer(release, userInitiated: userInitiated)
    }

    func latestRelease() async throws -> Release {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Hark/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("GitHub didn't answer. Try again later.") }
        return try JSONDecoder().decode(Release.self, from: data)
    }

    private func offer(_ release: Release, userInitiated: Bool) {
        let alert = NSAlert()
        alert.messageText = "Hark \(release.version) is available"
        var info = "You have \(Self.currentVersion)."
        if let notes = Self.plainNotes(release.body), !notes.isEmpty { info += "\n\n" + notes }
        alert.informativeText = info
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

    /// Release notes without Markdown markup, kept short enough for an alert.
    static func plainNotes(_ body: String?) -> String? {
        guard let body else { return nil }
        var lines: [String] = []
        for raw in body.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { line = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces) }
            if line.hasPrefix("- ") || line.hasPrefix("* ") { line = "• " + line.dropFirst(2) }
            line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            lines.append(line)
        }
        var text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        while text.contains("\n\n\n") { text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        if text.count > 900 { text = String(text.prefix(900)) + "…" }
        return text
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
