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
                .frame(minWidth: 560, minHeight: 420)
                .task { await model.loadLocales() }
        }
        .defaultSize(width: 760, height: 620)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Audio or Video…") { model.openFile() }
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
            CommandGroup(replacing: .printItem) {}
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
}
