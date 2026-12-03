import Foundation
import UniformTypeIdentifiers

public enum Exporter {
    public enum Format: String, CaseIterable, Identifiable {
        case txt, timestamped, srt, vtt, json
        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .txt: "Plain Text (.txt)"
            case .timestamped: "Text with Timestamps (.txt)"
            case .srt: "SubRip Subtitles (.srt)"
            case .vtt: "WebVTT Subtitles (.vtt)"
            case .json: "JSON (.json)"
            }
        }

        public var ext: String {
            switch self {
            case .txt, .timestamped: "txt"
            default: rawValue
            }
        }

        public var type: UTType { UTType(filenameExtension: ext) ?? .plainText }
    }

    public static func render(_ segments: [Segment], as format: Format) -> String {
        switch format {
        case .txt: plainText(segments)
        case .timestamped:
            segments.map { "[\(clock($0.start))] \($0.text)" }.joined(separator: "\n") + "\n"
        case .srt:
            segments.enumerated().map { i, s in
                "\(i + 1)\n\(subtitleTime(s.start, sep: ",")) --> \(subtitleTime(s.end, sep: ","))\n\(s.text)\n"
            }.joined(separator: "\n")
        case .vtt:
            "WEBVTT\n\n" + segments.map { s in
                "\(subtitleTime(s.start, sep: ".")) --> \(subtitleTime(s.end, sep: "."))\n\(s.text)\n"
            }.joined(separator: "\n")
        case .json:
            json(segments)
        }
    }

    public static func plainText(_ segments: [Segment]) -> String {
        segments.map(\.text).joined(separator: " ")
    }

    /// "1:05" or "1:02:05"
    public static func clock(_ t: Double) -> String {
        let s = Int(t.rounded(.down))
        let (h, m, sec) = (s / 3600, (s % 3600) / 60, s % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// "00:01:05,250"
    public static func subtitleTime(_ t: Double, sep: String) -> String {
        let ms = Int((max(t, 0) * 1000).rounded())
        return String(format: "%02d:%02d:%02d%@%03d",
                      ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, sep, ms % 1000)
    }

    private static func json(_ segments: [Segment]) -> String {
        struct Out: Encodable { let start: Double; let end: Double; let text: String }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        let data = (try? encoder.encode(segments.map { Out(start: $0.start, end: $0.end, text: $0.text) })) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}
