import AppKit
import HarkCore
import SwiftUI

@main
struct HarkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let model = ProjectModel.shared
    private let updater = Updater.shared
    private let appearance = AppearanceSetting.shared

    var body: some Scene {
        Window("Hark", id: "main") {
            ContentView()
                .environment(model)
                .task { await model.loadLocales() }
        }
        .defaultSize(width: 1280, height: 800)
        // Resizable above the minimum, rather than following the content's size: a long
        // transcript would otherwise ask for a window taller than the screen.
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Task { await updater.check(userInitiated: true) } }
                    .disabled(updater.isBusy)
                Button("What's New in Hark") { Task { await updater.showReleaseNotes() } }
                    .disabled(updater.isBusy)
                Toggle("Check for Updates Automatically", isOn: Binding(
                    get: { updater.checksAutomatically }, set: { updater.checksAutomatically = $0 }))
            }
            CommandGroup(replacing: .newItem) {
                Button("New Project") { model.newProject() }
                    .keyboardShortcut("n")
                Button("Open Project…") { model.showOpenProjectPanel() }
                    .keyboardShortcut("o")
                Divider()
                Button("Import…") { model.showImportPanel() }
                    .keyboardShortcut("i")
                Button(model.isRecording ? "Stop Recording" : "Record a Meeting") { model.toggleRecording() }
                    .keyboardShortcut("r")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { model.saveProject() }
                    .keyboardShortcut("s")
                    .disabled(model.documents.isEmpty)
                Button("Save As…") { model.saveProject(as: true) }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(model.documents.isEmpty)
            }
            CommandGroup(replacing: .printItem) {}

            CommandMenu("Code") {
                Button("Code Selection…") { model.openCodePicker() }
                    .keyboardShortcut("k")
                    .disabled(model.selectedSegmentID == nil)
                Button("Code All Search Matches…") { model.beginAutoCode() }
                    .disabled(model.searchText.isEmpty)
                Divider()
                Button("New Code") { model.newCodeFromSidebar() }
                    .keyboardShortcut("n", modifiers: [.command, .option])
                Button("Overview") { model.selection = .overview }
                    .keyboardShortcut("0")
            }
            CommandMenu("Passage") {
                Group {
                    Button("Previous Passage") { model.selectAdjacent(-1) }
                        .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                    Button("Next Passage") { model.selectAdjacent(1) }
                        .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                }
                .disabled(model.currentDocument == nil)
                Group {
                    Button("Select Previous Passage Too") { model.extendSelection(by: -1) }
                        .keyboardShortcut(.upArrow, modifiers: [.command, .option, .shift])
                    Button("Select Next Passage Too") { model.extendSelection(by: 1) }
                        .keyboardShortcut(.downArrow, modifiers: [.command, .option, .shift])
                }
                .disabled(model.selectedSegmentID == nil)
                Divider()
                SpeakerCommands(model: model)
                Divider()
                Group {
                    let id = model.selectedSegmentID
                    Button("Split Passage") { if let id { model.split(id) } }
                        .keyboardShortcut("k", modifiers: [.command, .option])
                        .disabled(id.map { !(model.canSplitAtCursor($0) || model.canSplitAtPlayhead($0)) } ?? true)
                    Button("Merge with Next") { if let id { model.mergeWithNext(id) } }
                        .keyboardShortcut("m", modifiers: [.command, .shift])
                        .disabled(id.map { !model.canMergeWithNext($0) } ?? true)
                    Button("Insert Passage After") { model.insertSegment(after: id) }
                        .keyboardShortcut(.return, modifiers: [.command, .shift])
                        .disabled(model.currentDocument == nil || model.isLocked(model.currentDocumentID))
                    Divider()
                    Button("Delete Passage") { if let id { model.deleteSegment(id) } }
                        .keyboardShortcut(.delete, modifiers: [.command, .shift])
                        .disabled(id == nil || model.isLocked(model.currentDocumentID))
                }
            }
            CommandMenu("Playback") {
                Group {
                    Button(model.isPlaying ? "Pause" : "Play") { model.togglePlay() }
                        .keyboardShortcut("p")
                    Button("Back 5 Seconds") { model.skip(-5) }
                        .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                    Button("Forward 5 Seconds") { model.skip(5) }
                        .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                }
                .disabled(!model.hasMedia)
            }
            CommandGroup(after: .sidebar) {
                Picker("Appearance", selection: Binding(get: { appearance.mode }, set: { appearance.mode = $0 })) {
                    ForEach(AppearanceSetting.Mode.allCases) { Text($0.title).tag($0) }
                }
                Divider()
                Button(model.showInspector ? "Hide Inspector" : "Show Inspector") { model.showInspector.toggle() }
                    .keyboardShortcut("i", modifiers: [.command, .option])
            }
        }
    }
}

/// Passage → Speaker: ⌘1–⌘9 label the selected passages (or the one playing) and move on.
private struct SpeakerCommands: View {
    let model: ProjectModel

    var body: some View {
        let speakers = model.currentDocument?.speakers ?? []
        // Not speakerTargets: it reads the playhead, and the menu would redraw as it moves.
        let canLabel = model.currentDocument != nil && (model.selectedSegmentID != nil || model.hasMedia)
        Menu("Speaker") {
            ForEach(Array(speakers.prefix(9).enumerated()), id: \.offset) { i, name in
                Button(name) { model.labelSpeaker(key: i + 1) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
            }
            if speakers.count < 9, let next = model.currentDocument?.speakerForKey(speakers.count + 1) {
                if !speakers.isEmpty { Divider() }
                Button("New Speaker (\(next))") { model.labelSpeaker(key: speakers.count + 1) }
                    .keyboardShortcut(KeyEquivalent(Character("\(speakers.count + 1)")), modifiers: .command)
            }
        }
        .disabled(!canLabel)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Launched as a bare executable (swift run) there's no bundle to make us a regular app.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        AppearanceSetting.shared.apply()
        Updater.shared.checkOnLaunch()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        ProjectModel.shared.confirmDiscardChanges() ? .terminateNow : .terminateCancel
    }

    /// Opening a .hark project, or recordings/documents, from Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        ProjectModel.shared.open(urls)
    }
}
