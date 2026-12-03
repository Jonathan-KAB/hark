import AppKit
import Foundation
import PDFKit
import UniformTypeIdentifiers

public enum ImportError: LocalizedError {
    case unreadable(String)
    case empty(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let name): "Couldn't read “\(name)”."
        case .empty(let name): "“\(name)” has no text Hark can import. If it's a scanned PDF, run OCR on it first."
        }
    }
}

/// Turns text documents (plain text, Word, RTF, PDF) into passages.
public enum Importer {
    public static let textExtensions: Set<String> = ["txt", "text", "md", "markdown", "rtf", "rtfd", "doc", "docx", "odt", "pdf"]

    public static let textTypes: [UTType] = [.plainText, .rtf, .rtfd, .pdf]
        + ["docx", "doc", "odt", "md"].compactMap { UTType(filenameExtension: $0) }

    public static func isTextDocument(_ url: URL) -> Bool {
        textExtensions.contains(url.pathExtension.lowercased())
    }

    public static func importDocument(_ url: URL) throws -> [Segment] {
        let name = url.lastPathComponent
        let segments: [Segment]
        switch url.pathExtension.lowercased() {
        case "pdf":
            segments = try pdf(url)
        case "txt", "text", "md", "markdown":
            let text = (try? String(contentsOf: url, encoding: .utf8))
                ?? (try? String(contentsOf: url, encoding: .isoLatin1))
            guard let text else { throw ImportError.unreadable(name) }
            segments = paragraphs(text)
        default:
            let types: [String: NSAttributedString.DocumentType] = [
                "docx": .officeOpenXML, "doc": .docFormat, "odt": .openDocument, "rtf": .rtf, "rtfd": .rtfd,
            ]
            var options: [NSAttributedString.DocumentReadingOptionKey: Any] = [:]
            if let type = types[url.pathExtension.lowercased()] { options[.documentType] = type }
            guard let attributed = try? NSAttributedString(url: url, options: options, documentAttributes: nil) else {
                throw ImportError.unreadable(name)
            }
            segments = paragraphs(attributed.string)
        }
        guard !segments.isEmpty else { throw ImportError.empty(name) }
        return segments
    }

    /// One passage per paragraph. Lines like "Interviewer: …" set the speaker,
    /// which is how most typed interview transcripts are formatted.
    static func paragraphs(_ text: String, page: Int? = nil) -> [Segment] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { line in
                let (speaker, body) = splitSpeaker(line)
                return Segment(text: body, speaker: speaker, page: page)
            }
    }

    private static let speakerPattern = try! NSRegularExpression(
        pattern: #"^(?:\[[\d:.]+\]\s*)?([A-Z][\p{L}0-9 .'’-]{0,30}?|[A-Z]{1,3}\d{0,2})\s*:\s+(.+)$"#)

    static func splitSpeaker(_ line: String) -> (String, String) {
        let ns = line as NSString
        guard let m = speakerPattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else {
            return ("", line)
        }
        let speaker = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
        // Avoid treating sentences like "Note: the meeting…" style prose as speakers.
        guard speaker.split(separator: " ").count <= 3 else { return ("", line) }
        return (speaker, ns.substring(with: m.range(at: 2)))
    }

    /// PDFs come out as hard-wrapped lines. Re-join them into paragraphs: a paragraph
    /// ends at a blank line, or at a short line ending in sentence punctuation.
    static func pdf(_ url: URL) throws -> [Segment] {
        guard let doc = PDFDocument(url: url) else { throw ImportError.unreadable(url.lastPathComponent) }
        var out: [Segment] = []
        for i in 0..<doc.pageCount {
            guard let raw = doc.page(at: i)?.string else { continue }
            let lines = raw.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            let longest = lines.map(\.count).max() ?? 0
            var current = ""
            func flush() {
                let p = current.trimmingCharacters(in: .whitespaces)
                // Skip page numbers and running headers that are just digits.
                if !p.isEmpty, p.rangeOfCharacter(from: .letters) != nil {
                    let (speaker, body) = splitSpeaker(p)
                    out.append(Segment(text: body, speaker: speaker, page: i + 1))
                }
                current = ""
            }
            for line in lines {
                if line.isEmpty { flush(); continue }
                if !current.isEmpty, !splitSpeaker(line).0.isEmpty { flush() }   // "Name: …" starts a turn
                if current.hasSuffix("-"), let last = current.last, last == "-",
                   let first = line.first, first.isLowercase {
                    current.removeLast()           // re-join a hyphenated word
                    current += line
                } else {
                    current += current.isEmpty ? line : " " + line
                }
                let endsSentence = line.last.map { ".?!:\"”)".contains($0) } ?? false
                if endsSentence && Double(line.count) < Double(longest) * 0.75 { flush() }
            }
            flush()
        }
        return out
    }
}
