import HarkCore
import AppKit
import SwiftUI

@main
struct HarkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let model = TranscriptionModel.shared

    var body: some Scene {
        Window("Hark", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 460)
                .task { await model.loadLocales() }
        }
        .defaultSize(width: 1120, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") { model.openFile() }
                    .keyboardShortcut("o")
                    .disabled(model.isBusy)
                Button(model.status == .recording ? "Stop Recording" : "Record from Microphone") {
                    model.toggleRecording()
                }
                .keyboardShortcut("r")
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
            CommandMenu("Segment") {
                Group {
                    Button("Previous Segment") { model.selectAdjacent(-1) }
                        .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                    Button("Next Segment") { model.selectAdjacent(1) }
                        .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                }
                .disabled(model.segments.isEmpty)
                Divider()
                Group {
                    let id = model.selectedSegmentID
                    Button("Split at Playhead") { if let id { model.splitAtPlayhead(id) } }
                        .keyboardShortcut("k", modifiers: [.command, .shift])
                        .disabled(id.map { !model.canSplitAtPlayhead($0) } ?? true)
                    Button("Merge with Next") { if let id { model.mergeWithNext(id) } }
                        .keyboardShortcut("m", modifiers: [.command, .shift])
                        .disabled(id.map { !model.canMergeWithNext($0) } ?? true)
                    Button("Insert Segment After") { model.insertSegment(after: id) }
                        .keyboardShortcut(.return, modifiers: [.command, .shift])
                        .disabled(model.isBusy || (model.segments.isEmpty && !model.hasMedia))
                    Divider()
                    Button("Delete Segment") { if let id { model.delete(id) } }
                        .keyboardShortcut(.delete, modifiers: [.command, .shift])
                        .disabled(id == nil || model.isBusy)
                }
                Divider()
                Button("New Code…") { model.addCode(applyingTo: model.selectedSegmentID) }
                    .keyboardShortcut("n", modifiers: [.command, .option])
            }
            CommandGroup(after: .sidebar) {
                Button(model.showInspector ? "Hide Inspector" : "Show Inspector") {
                    model.showInspector.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
            }
            CommandGroup(replacing: .printItem) {}
            CommandGroup(replacing: .saveItem) {
                Button("Save Project") { model.saveProject() }
                    .keyboardShortcut("s")
                    .disabled(model.segments.isEmpty || model.isBusy)
                Button("Save Project As…") { model.saveProject(as: true) }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(model.segments.isEmpty || model.isBusy)
            }
            CommandGroup(after: .saveItem) {
                Menu("Export Transcript") {
                    ForEach(Exporter.Format.allCases) { f in
                        Button(f.label) { model.export(f) }
                    }
                }
                .disabled(model.segments.isEmpty)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Launched as a bare executable (swift run) there's no bundle to make us a regular app.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        TranscriptionModel.shared.confirmDiscardChanges() ? .terminateNow : .terminateCancel
    }

    /// Opening a .hark project (or an audio file) from Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first { TranscriptionModel.shared.open(url) }
    }
}
