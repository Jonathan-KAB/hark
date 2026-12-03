import Foundation
import Speech

/// When one word was spoken. Stored on a passage in the order spoken.
public struct Word: Hashable, Codable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }

    // Short keys and millisecond precision: an hour of speech is ~9,000 words.
    private enum CodingKeys: String, CodingKey { case text = "w", start = "s", end = "e" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        start = try c.decode(Double.self, forKey: .start)
        end = try c.decode(Double.self, forKey: .end)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(text, forKey: .text)
        try c.encode((start * 1000).rounded() / 1000, forKey: .start)
        try c.encode((end * 1000).rounded() / 1000, forKey: .end)
    }
}

/// A word located in a passage's current text.
public struct TimedWord: Hashable, Sendable {
    public var range: NSRange   // UTF-16, in the passage text
    public var start: Double
    public var end: Double
}

extension Engine {
    /// Word timings from a transcription result (its text runs carry audio time ranges).
    static func words(from text: AttributedString) -> [Word] {
        var words: [Word] = []
        for run in text.runs {
            guard let range = run.audioTimeRange, range.start.isNumeric, range.end.isNumeric else { continue }
            let piece = String(text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !piece.isEmpty else { continue }
            // A run is usually one word; if it holds several, share its time between them.
            let parts = piece.split(whereSeparator: \.isWhitespace).map(String.init)
            let s = range.start.seconds, e = range.end.seconds
            let step = (e - s) / Double(parts.count)
            for (i, p) in parts.enumerated() {
                words.append(Word(text: p, start: s + step * Double(i), end: s + step * Double(i + 1)))
            }
        }
        return words
    }
}

extension Segment {
    /// Each word of the text with when it was spoken. Uses the recorded word timings,
    /// matched in order against the current text so edits don't throw them off; words
    /// typed in later get times estimated from their neighbours. With no recorded
    /// timings, times are spread across the passage in proportion to word length.
    public var timedWords: [TimedWord] {
        let ns = text as NSString
        var tokens: [NSRange] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byWords, .substringNotRequired]) { _, r, _, _ in
            tokens.append(r)
        }
        guard !tokens.isEmpty, end > start else { return [] }

        // Recorded times, matched to tokens in order.
        var times = [(Double, Double)?](repeating: nil, count: tokens.count)
        var t = 0
        for w in words {
            let key = Segment.normalize(w.text)
            guard !key.isEmpty else { continue }
            // Look a little way ahead, so one changed word doesn't derail the rest.
            for j in t..<min(t + 6, tokens.count) where Segment.normalize(ns.substring(with: tokens[j])) == key {
                times[j] = (w.start, w.end)
                t = j + 1
                break
            }
        }

        // Fill the gaps by length between the nearest known times (or the passage edges).
        var out: [TimedWord] = []
        var i = 0
        while i < tokens.count {
            if let (s, e) = times[i] {
                out.append(TimedWord(range: tokens[i], start: s, end: e)); i += 1; continue
            }
            var j = i
            while j < tokens.count, times[j] == nil { j += 1 }
            let from = out.last?.end ?? start
            let to = j < tokens.count ? times[j]!.0 : end
            let lengths = tokens[i..<j].map { Double($0.length) + 1 }
            let total = lengths.reduce(0, +)
            var at = from
            for (k, r) in tokens[i..<j].enumerated() {
                let dur = max(0, to - from) * lengths[k] / total
                out.append(TimedWord(range: r, start: at, end: at + dur))
                at += dur
            }
            i = j
        }
        return out
    }

    private static func normalize(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
