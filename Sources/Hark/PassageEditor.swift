import AppKit
import SwiftUI

/// The editable text of the selected passage. A real NSTextView, so we know exactly
/// which words are selected (for highlight-to-code) and can tint coded ranges.
struct PassageEditor: NSViewRepresentable {
    var text: String
    /// Coded ranges and their colour; `strong` marks the selected quotation.
    var highlights: [(range: NSRange, color: NSColor, strong: Bool)]
    var onChange: (String) -> Void
    var onSelectionChange: (NSRange) -> Void
    var onCode: () -> Void
    var onSplit: () -> Void
    /// The word being spoken during playback.
    var spokenWord: NSRange? = nil
    /// Play from the word at a character offset (Option-click, or the context menu).
    var onPlayAt: ((Int) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> PassageTextView {
        let tv = PassageTextView(usingTextLayoutManager: false)
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isContinuousSpellCheckingEnabled = true
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        tv.defaultParagraphStyle = style
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.preferredFont(forTextStyle: .body),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
        ]
        tv.typingAttributes = attrs
        tv.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: attrs))
        tv.delegate = context.coordinator
        tv.onCode = { context.coordinator.parent.onCode() }
        tv.onSplit = { context.coordinator.parent.onSplit() }
        tv.onPlayAt = { context.coordinator.parent.onPlayAt?($0) }
        DispatchQueue.main.async {
            tv.window?.makeFirstResponder(tv)
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        }
        return tv
    }

    func updateNSView(_ tv: PassageTextView, context: Context) {
        context.coordinator.parent = self
        if tv.string != text {
            let sel = tv.selectedRange()
            tv.string = text
            let len = (text as NSString).length
            tv.setSelectedRange(NSRange(location: min(sel.location, len), length: 0))
        }
        applyHighlights(tv)
    }

    private func applyHighlights(_ tv: NSTextView) {
        guard let lm = tv.layoutManager else { return }
        let full = NSRange(location: 0, length: (tv.string as NSString).length)
        lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)
        lm.removeTemporaryAttribute(.underlineStyle, forCharacterRange: full)
        for h in highlights where NSMaxRange(h.range) <= full.length {
            lm.addTemporaryAttribute(.backgroundColor, value: h.color.withAlphaComponent(h.strong ? 0.45 : 0.25),
                                     forCharacterRange: h.range)
            if h.strong {
                lm.addTemporaryAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, forCharacterRange: h.range)
            }
        }
        if let w = spokenWord, NSMaxRange(w) <= full.length {
            lm.addTemporaryAttribute(.backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(0.32),
                                     forCharacterRange: w)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView tv: PassageTextView, context: Context) -> CGSize? {
        let width = max(proposal.width ?? 400, 50)
        guard let container = tv.textContainer, let lm = tv.layoutManager else { return nil }
        container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        lm.ensureLayout(for: container)
        let lineHeight = (tv.font ?? .preferredFont(forTextStyle: .body)).boundingRectForFont.height
        return CGSize(width: width, height: max(ceil(lm.usedRect(for: container).height), ceil(lineHeight)))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PassageEditor
        init(_ parent: PassageEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.onChange(tv.string)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.onSelectionChange(tv.selectedRange())
        }
    }
}

final class PassageTextView: NSTextView {
    var onCode: (() -> Void)?
    var onSplit: (() -> Void)?
    var onPlayAt: ((Int) -> Void)?
    private var menuIndex = 0

    /// Option-click a word to play the recording from it.
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.option), let onPlayAt {
            onPlayAt(characterIndexForInsertion(at: convert(event.locationInWindow, from: nil)))
            return
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        var index = 0
        if onPlayAt != nil {
            menuIndex = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
            let play = NSMenuItem(title: "Play from This Word", action: #selector(playHere), keyEquivalent: "")
            play.target = self
            menu.insertItem(play, at: index); index += 1
        }
        if selectedRange().length > 0 {
            let item = NSMenuItem(title: "Code Selection…", action: #selector(codeSelection), keyEquivalent: "")
            item.target = self
            menu.insertItem(item, at: index); index += 1
        }
        let split = NSMenuItem(title: "Split Passage Here", action: #selector(splitHere), keyEquivalent: "")
        split.target = self
        menu.insertItem(split, at: index); index += 1
        menu.insertItem(.separator(), at: index)
        return menu
    }

    @objc private func codeSelection() { onCode?() }
    @objc private func splitHere() { onSplit?() }
    @objc private func playHere() { onPlayAt?(menuIndex) }
}
