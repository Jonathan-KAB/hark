import Foundation
import UniformTypeIdentifiers

public enum Exporter {
    public enum Format: String, CaseIterable, Identifiable {
        case txt, timestamped, srt, vtt, json, csv
        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .txt: "Plain Text (.txt)"
            case .timestamped: "Text with Timestamps (.txt)"
            case .srt: "SubRip Subtitles (.srt)"
            case .vtt: "WebVTT Subtitles (.vtt)"
            case .json: "JSON (.json)"
            case .csv: "Coded Segments (.csv)"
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

    public static func render(_ segments: [Segment], codes: [Code] = [], as format: Format) -> String {
        switch format {
        case .txt:
            plainText(segments)
        case .timestamped:
            segments.map { "[\(clock($0.start))] \(withSpeaker($0))" }.joined(separator: "\n") + "\n"
        case .srt:
            segments.enumerated().map { i, s in
                "\(i + 1)\n\(subtitleTime(s.start, sep: ",")) --> \(subtitleTime(s.end, sep: ","))\n\(withSpeaker(s))\n"
            }.joined(separator: "\n")
        case .vtt:
            "WEBVTT\n\n" + segments.map { s in
                let text = s.speaker.isEmpty ? s.text : "<v \(s.speaker)>\(s.text)"
                return "\(subtitleTime(s.start, sep: ".")) --> \(subtitleTime(s.end, sep: "."))\n\(text)\n"
            }.joined(separator: "\n")
        case .json:
            json(segments, codes: codes)
        case .csv:
            csv(segments, codes: codes)
        }
    }

    public static func plainText(_ segments: [Segment]) -> String {
        // Start a new paragraph whenever the speaker changes.
        var out = ""
        var lastSpeaker: String?
        for s in segments {
            if s.speaker != lastSpeaker, !s.speaker.isEmpty {
                if !out.isEmpty { out += "\n\n" }
                out += "\(s.speaker): "
            } else if !out.isEmpty {
                out += " "
            }
            out += s.text
            lastSpeaker = s.speaker
        }
        return out
    }

    /// "1:05" or "1:02:05"
    public static func clock(_ t: Double) -> String {
        let s = Int(max(t, 0).rounded(.down))
        let (h, m, sec) = (s / 3600, (s % 3600) / 60, s % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// "1:05.3": tenths of a second, for editing timings.
    public static func preciseClock(_ t: Double) -> String {
        let tenths = Int((max(t, 0) * 10).rounded())
        return clock(Double(tenths / 10)) + ".\(tenths % 10)"
    }

    /// "00:01:05,250"
    public static func subtitleTime(_ t: Double, sep: String) -> String {
        let ms = Int((max(t, 0) * 1000).rounded())
        return String(format: "%02d:%02d:%02d%@%03d",
                      ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, sep, ms % 1000)
    }

    private static func withSpeaker(_ s: Segment) -> String {
        s.speaker.isEmpty ? s.text : "\(s.speaker): \(s.text)"
    }

    private static func codeNames(_ s: Segment, _ codes: [Code]) -> [String] {
        s.codeIDs.compactMap { id in codes.first { $0.id == id }?.name }
    }

    private static func json(_ segments: [Segment], codes: [Code]) -> String {
        struct Out: Encodable {
            let start: Double, end: Double
            let speaker: String?
            let text: String
            let codes: [String]?
            let memo: String?
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        let rows = segments.map { s in
            let names = codeNames(s, codes)
            return Out(start: s.start, end: s.end,
                       speaker: s.speaker.isEmpty ? nil : s.speaker,
                       text: s.text,
                       codes: names.isEmpty ? nil : names,
                       memo: s.memo.isEmpty ? nil : s.memo)
        }
        let data = (try? encoder.encode(rows)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private static func csv(_ segments: [Segment], codes: [Code]) -> String {
        func field(_ v: String) -> String {
            v.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline })
                ? "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                : v
        }
        var lines = ["start,end,speaker,codes,text,memo"]
        for s in segments {
            lines.append([clock(s.start), clock(s.end), s.speaker,
                          codeNames(s, codes).joined(separator: "; "), s.text, s.memo]
                .map(field).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
