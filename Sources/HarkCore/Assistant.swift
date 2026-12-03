import Foundation
import FoundationModels
import NaturalLanguage

/// A code the model proposes, with the passage that illustrates it.
public struct CodeSuggestion: Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var codeName: String
    public var segmentID: UUID
    public var range: NSRange
    public var quote: String
}

public enum AssistantError: LocalizedError {
    case unavailable(String)
    case nothingFound

    public var errorDescription: String? {
        switch self {
        case .unavailable(let why): why
        case .nothingFound: "The model didn't return any usable suggestions. Try again, or try a shorter document."
        }
    }
}

/// Analysis helpers. Everything runs on the Mac: Apple's on-device language model
/// (Apple Intelligence) for summaries and code suggestions, and NaturalLanguage
/// embeddings for similarity and key terms, which work on every Mac.
public enum Assistant {

    // MARK: On-device language model

    /// nil when available, otherwise a plain-language reason.
    public static var languageModelUnavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(.deviceNotEligible):
            return "This Mac can't run Apple Intelligence, so AI summaries and code suggestions are off. Similar passages and key terms still work."
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Turn on Apple Intelligence in System Settings to use AI summaries and code suggestions."
        case .unavailable(.modelNotReady):
            return "Apple Intelligence is still downloading its model. Try again in a few minutes."
        case .unavailable:
            return "Apple Intelligence isn't available right now."
        }
    }

    private static func requireModel() throws {
        if let why = languageModelUnavailableReason { throw AssistantError.unavailable(why) }
    }

    /// The on-device model has a small context window, so long documents are read in chunks.
    private static func chunks(_ segments: [Segment], maxChars: Int = 5000) -> [[Segment]] {
        var out: [[Segment]] = [[]]
        var size = 0
        for s in segments {
            let n = s.text.count + s.speaker.count + 4
            if size + n > maxChars, !out[out.count - 1].isEmpty {
                out.append([])
                size = 0
            }
            out[out.count - 1].append(s)
            size += n
        }
        return out.filter { !$0.isEmpty }
    }

    private static func render(_ segments: [Segment]) -> String {
        segments.map { $0.speaker.isEmpty ? $0.text : "\($0.speaker): \($0.text)" }.joined(separator: "\n")
    }

    public static func summarize(_ segments: [Segment], progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> String {
        try requireModel()
        let parts = chunks(segments)
        var notes: [String] = []
        for (i, part) in parts.enumerated() {
            let session = LanguageModelSession(instructions:
                "You summarize interview transcripts and documents for a researcher. Be factual and concise. Don't invent details.")
            let r = try await session.respond(to: """
                Summarize the main points of this excerpt as 3 to 6 short bullet points starting with "- ".

                \(render(part))
                """)
            notes.append(r.content)
            progress(Double(i + 1) / Double(parts.count + (parts.count > 1 ? 1 : 0)))
        }
        guard notes.count > 1 else { return notes.first ?? "" }
        let session = LanguageModelSession(instructions: "You write concise research summaries.")
        let r = try await session.respond(to: """
            These are notes on consecutive parts of one document. Write a summary of the whole document: \
            one short paragraph, then up to 6 bullet points with the key points, each starting with "- ".

            \(notes.joined(separator: "\n\n"))
            """)
        progress(1)
        return r.content
    }

    private static let suggestionLine = try! NSRegularExpression(
        pattern: #"CODE:\s*(.+?)\s*\|\s*QUOTE:\s*["“]?(.+?)["”]?\s*$"#, options: [.caseInsensitive, .anchorsMatchLines])

    public static func suggestCodes(
        _ segments: [Segment], existingCodes: [String], researchQuestion: String,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> [CodeSuggestion] {
        try requireModel()
        let parts = chunks(segments, maxChars: 4000)
        var out: [CodeSuggestion] = []
        for (i, part) in parts.enumerated() {
            let session = LanguageModelSession(instructions: """
                You help a researcher do qualitative coding (thematic analysis). A code is a short label \
                (1 to 4 words) for a theme, idea or experience in the text.
                """)
            let focus = researchQuestion.isEmpty ? "" : "The research question is: \(researchQuestion)\n"
            let reuse = existingCodes.isEmpty ? "" : "Reuse these existing codes where they fit: \(existingCodes.prefix(40).joined(separator: ", "))\n"
            let prompt = """
                \(focus)\(reuse)Read the excerpt and propose up to 6 codes. For each, copy one short quote \
                (a phrase or sentence, word for word) from the excerpt that shows it. \
                Answer only with lines in exactly this format:
                CODE: <label> | QUOTE: <exact words from the excerpt>

                Excerpt:
                \(render(part))
                """
            if let r = try? await session.respond(to: prompt) {
                out += parse(r.content, in: part)
            }
            progress(Double(i + 1) / Double(parts.count))
        }
        guard !out.isEmpty else { throw AssistantError.nothingFound }
        return out
    }

    /// Keep only suggestions whose quote really appears in the text, and locate it.
    static func parse(_ response: String, in segments: [Segment]) -> [CodeSuggestion] {
        let ns = response as NSString
        var out: [CodeSuggestion] = []
        for m in suggestionLine.matches(in: response, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: m.range(at: 1))
                .trimmingCharacters(in: CharacterSet(charactersIn: " *\"“”<>"))
            var quote = ns.substring(with: m.range(at: 2))
                .trimmingCharacters(in: CharacterSet(charactersIn: " .…\"“”<>"))
            guard !name.isEmpty, quote.count >= 3 else { continue }
            for candidate in [quote, String(quote.prefix(60))] {
                if let seg = segments.first(where: { $0.text.range(of: candidate, options: [.caseInsensitive, .diacriticInsensitive]) != nil }) {
                    let range = (seg.text as NSString).range(of: candidate, options: [.caseInsensitive, .diacriticInsensitive])
                    quote = (seg.text as NSString).substring(with: range)
                    out.append(CodeSuggestion(codeName: name.prefix(1).uppercased() + name.dropFirst(),
                                              segmentID: seg.id, range: range, quote: quote))
                    break
                }
            }
        }
        return out
    }

    // MARK: Embeddings (any Mac)

    public static func language(of texts: [String]) -> NLLanguage {
        let r = NLLanguageRecognizer()
        r.processString(texts.prefix(50).joined(separator: " "))
        return r.dominantLanguage ?? .english
    }

    /// Ranks candidate passages by how close they are in meaning to any of the example quotes.
    public static func similarPassages(
        to examples: [String], candidates: [(id: UUID, text: String)], limit: Int = 15
    ) -> [(id: UUID, distance: Double)] {
        let lang = language(of: examples + candidates.prefix(20).map(\.text))
        guard let emb = NLEmbedding.sentenceEmbedding(for: lang) ?? NLEmbedding.sentenceEmbedding(for: .english) else {
            return []
        }
        let exampleVectors = examples.compactMap { emb.vector(for: $0) }
        guard !exampleVectors.isEmpty else { return [] }
        func distance(_ a: [Double], _ b: [Double]) -> Double {
            var dot = 0.0, na = 0.0, nb = 0.0
            for i in 0..<min(a.count, b.count) { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
            return 1 - dot / max(sqrt(na) * sqrt(nb), 1e-9)
        }
        var scored: [(UUID, Double)] = []
        for c in candidates where c.text.split(separator: " ").count >= 4 {
            guard let v = emb.vector(for: c.text) else { continue }
            scored.append((c.id, exampleVectors.map { distance($0, v) }.min() ?? 2))
        }
        return scored.sorted { $0.1 < $1.1 }.prefix(limit).map { (id: $0.0, distance: $0.1) }
    }

    /// Words that stand out in each document compared with the rest of the project
    /// (TF-IDF over nouns and adjectives). With a single document, plain frequency.
    public static func keyTerms(documents: [[String]], limit: Int = 20) -> [[(term: String, count: Int)]] {
        let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma])
        let counts: [[String: Int]] = documents.map { texts in
            var c: [String: Int] = [:]
            let text = texts.joined(separator: "\n")
            tagger.string = text
            tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass,
                                 options: [.omitPunctuation, .omitWhitespace, .omitOther]) { tag, range in
                guard tag == .noun || tag == .adjective else { return true }
                let lemma = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lemma).0?.rawValue
                let word = (lemma ?? String(text[range])).lowercased()
                if word.count > 2 { c[word, default: 0] += 1 }
                return true
            }
            return c
        }
        let n = Double(documents.count)
        var df: [String: Int] = [:]
        for c in counts { for k in c.keys { df[k, default: 0] += 1 } }
        return counts.map { c in
            c.map { term, tf -> (String, Int, Double) in
                let idf = n > 1 ? log((n + 1) / Double(df[term] ?? 1)) : 1
                return (term, tf, Double(tf) * idf)
            }
            .filter { $0.1 >= 2 }
            .sorted { $0.2 > $1.2 }
            .prefix(limit)
            .map { (term: $0.0, count: $0.1) }
        }
    }
}
