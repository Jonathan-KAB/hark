import AppKit
import HarkCore
import SwiftUI

/// SwiftUI also declares `Document`; in this app it always means a project document.
typealias Document = HarkCore.Document

extension Code {
    static let palette: [Color] = [.red, .orange, .yellow, .green, .mint, .teal, .blue, .indigo, .purple, .pink]
    static let nsPalette: [NSColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemMint,
                                       .systemTeal, .systemBlue, .systemIndigo, .systemPurple, .systemPink]
    static let paletteNames = ["Red", "Orange", "Yellow", "Green", "Mint", "Teal", "Blue", "Indigo", "Purple", "Pink"]
    var color: Color { Self.palette[colorIndex % Self.palette.count] }
    var nsColor: NSColor { Self.nsPalette[colorIndex % Self.nsPalette.count] }
}

/// A toolbar button label. Symbols are sized by font, never stretched, so every icon
/// keeps the same stroke weight; the fixed box keeps the buttons evenly spaced.
struct ToolbarIcon: View {
    let title: String
    let symbol: String

    init(_ title: String, symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 15, weight: .regular))
                .imageScale(.medium)
                .frame(width: 22, height: 22)
        }
    }
}

extension View {
    /// For a page that scrolls. A scroll view's ideal height is all of its content, and the
    /// split view's columns size themselves from it: a long transcript then pushes the window
    /// taller than the screen, clipping the header and player. A modest fixed ideal avoids that.
    func pageSizing() -> some View {
        frame(minWidth: 0, idealWidth: 600, maxWidth: .infinity,
              minHeight: 0, idealHeight: 500, maxHeight: .infinity)
    }
}

/// A small coloured label for a code.
struct CodeChip: View {
    let code: Code
    var compact = false

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(code.color).frame(width: 7, height: 7)
            Text(code.name).lineLimit(1)
        }
        .font(compact ? .caption2 : .caption)
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, compact ? 2 : 3)
        .background(code.color.opacity(0.14), in: Capsule())
    }
}

/// Lays children out in rows, wrapping like text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var items: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        var y: CGFloat = 0
        for (i, sv) in subviews.enumerated() {
            let size = sv.sizeThatFits(.unspecified)
            var row = rows[rows.count - 1]
            let needed = row.items.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.items.isEmpty {
                y += row.height + spacing
                rows.append(Row(y: y))
                row = rows[rows.count - 1]
            }
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.items.append(i)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.items.isEmpty }
    }
}

struct PlayerBar: View {
    @Environment(ProjectModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Button { model.skip(-5) } label: { Image(systemName: "gobackward.5") }
                .help("Back 5 seconds (⌥⌘←)")
            Button { model.togglePlay() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").frame(width: 18)
            }
            .help(model.isPlaying ? "Pause (⌘P)" : "Play (⌘P)")
            Button { model.skip(5) } label: { Image(systemName: "goforward.5") }
                .help("Forward 5 seconds (⌥⌘→)")

            Text(Exporter.clock(model.currentTime))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, alignment: .trailing)

            Slider(
                value: Binding(get: { model.currentTime }, set: { model.seek(to: $0, exact: false) }),
                in: 0...max(model.duration, 0.1)
            ) { editing in
                model.isScrubbing = editing
                if !editing { model.seek(to: model.currentTime) }
            }
            .controlSize(.small)
            .disabled(model.duration <= 0)

            Text(Exporter.clock(model.duration))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, alignment: .leading)
        }
        .buttonStyle(.borderless)
        .font(.system(size: 15))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

struct StatusBar: View {
    @Environment(ProjectModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            if model.isRecording {
                Circle().fill(.red).frame(width: 8, height: 8)
                Text(model.isPreparing ? "Starting microphone…" : "Recording and transcribing…")
                    .foregroundStyle(.secondary)
                Button("Stop") { model.toggleRecording() }.controlSize(.small)
            } else if let id = model.transcribingID {
                if model.isPreparing {
                    ProgressView().controlSize(.small)
                } else {
                    ProgressView(value: model.progress).frame(width: 120)
                }
                Text(transcribingText(id)).foregroundStyle(.secondary).lineLimit(1)
                Button("Cancel") { model.cancelTranscription() }.controlSize(.small)
            } else if let notice = model.notice {
                Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "info.circle")
                    .foregroundStyle(notice.isError ? .orange : .secondary)
                Text(notice.text).foregroundStyle(.secondary).lineLimit(2)
                Button { model.notice = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
            } else {
                Text(model.projectURL == nil
                     ? (model.documents.isEmpty ? "Ready" : "Not saved yet. Press ⌘S to save the project.")
                     : "Saved automatically")
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            if let doc = model.currentDocument {
                Text("\(doc.segments.count) passages · \(doc.wordCount) words · \(model.quotations(inDocument: doc.id).count) quotations")
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    private func transcribingText(_ id: UUID) -> String {
        let name = model.document(id)?.name ?? ""
        let base = model.isPreparing
            ? "Preparing to transcribe “\(name)”… (the first time, the language model downloads)"
            : "Transcribing “\(name)” \(Int(model.progress * 100))%"
        return model.queue.isEmpty ? base : base + " · \(model.queue.count) more queued"
    }
}
