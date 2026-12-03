import HarkCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(TranscriptionModel.self) private var model

    var body: some View {
        @Bindable var model = model

        VStack(spacing: 0) {
            if model.segments.isEmpty && model.volatileText.isEmpty && !model.isBusy {
                EmptyStateView(isTargeted: model.isDropTargeted)
            } else {
                TranscriptView()
            }
            Divider()
            StatusBar()
        }
        .onDrop(of: [.fileURL], isTargeted: $model.isDropTargeted) { providers in
            guard !model.isBusy, let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in model.transcribe(url) } }
            }
            return true
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker("Language", selection: $model.localeID) {
                    ForEach(model.locales, id: \.identifier) { locale in
                        Text(Engine.displayName(locale)).tag(locale.identifier)
                    }
                }
                .frame(width: 200)
                .disabled(model.isBusy || model.locales.isEmpty)
                .help("Transcription language")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.openFile() } label: {
                    Label("Open", systemImage: "doc.badge.plus")
                }
                .disabled(model.isBusy)
                .help("Transcribe an audio or video file (⌘O)")

                Button { model.toggleRecording() } label: {
                    Label(model.status == .recording ? "Stop" : "Record",
                          systemImage: model.status == .recording ? "stop.circle.fill" : "mic.circle")
                }
                .tint(model.status == .recording ? .red : nil)
                .disabled(model.isBusy && model.status != .recording)
                .help("Live transcription from the microphone (⌘R)")

                Button { model.copyAll() } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .disabled(model.segments.isEmpty)
                .help("Copy transcript")

                Menu {
                    ForEach(Exporter.Format.allCases) { f in
                        Button(f.label) { model.export(f) }
                    }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .disabled(model.segments.isEmpty)
                .help("Export as text, subtitles or JSON")
            }
        }
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search transcript")
        .navigationTitle(model.sourceName ?? "Hark")
    }
}

struct EmptyStateView: View {
    let isTargeted: Bool

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
            Text("Drop an audio or video file here")
                .font(.title3.weight(.medium))
            Text("Or press ⌘O to choose a file, or ⌘R to transcribe from your microphone.\nEverything runs on your Mac — no audio leaves your computer.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .foregroundStyle(isTargeted ? Color.accentColor : Color.secondary.opacity(0.3))
                .padding(24)
        }
    }
}

struct TranscriptView: View {
    @Environment(TranscriptionModel.self) private var model

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(model.visibleSegments) { seg in
                        SegmentRow(time: Exporter.clock(seg.start), text: seg.text)
                            .id(seg.id)
                    }
                    if !model.volatileText.isEmpty {
                        SegmentRow(time: "live", text: model.volatileText)
                            .foregroundStyle(.secondary)
                            .id("volatile")
                    }
                    if model.status == .preparing {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Preparing speech model…").foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: model.segments.count) { scrollToEnd(proxy) }
            .onChange(of: model.volatileText) { scrollToEnd(proxy) }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        guard model.isBusy, model.searchText.isEmpty else { return }
        if !model.volatileText.isEmpty { proxy.scrollTo("volatile", anchor: .bottom) }
        else if let last = model.segments.last { proxy.scrollTo(last.id, anchor: .bottom) }
    }
}

struct SegmentRow: View {
    let time: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(time)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 56, alignment: .trailing)
            Text(text)
                .font(.body)
                .lineSpacing(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct StatusBar: View {
    @Environment(TranscriptionModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            switch model.status {
            case .idle:
                Text("Ready").foregroundStyle(.secondary)
            case .preparing:
                ProgressView().controlSize(.small)
                Text("Preparing… (the first run in a language downloads its model)")
                    .foregroundStyle(.secondary)
            case .transcribing:
                ProgressView(value: model.progress).frame(width: 160)
                Text("Transcribing \(Int(model.progress * 100))%").foregroundStyle(.secondary)
            case .recording:
                Circle().fill(.red).frame(width: 8, height: 8)
                Text("Listening…").foregroundStyle(.secondary)
            case .done:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Done").foregroundStyle(.secondary)
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            if !model.segments.isEmpty {
                Text("\(model.wordCount) words").foregroundStyle(.tertiary)
            }
            if model.isBusy && model.status != .recording {
                Button("Cancel") { model.cancel() }.controlSize(.small)
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}
