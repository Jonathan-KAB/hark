import Foundation

/// A passage of a document. For transcripts it's a timed line of speech; for
/// imported text and PDFs it's a paragraph (with no timing).
public struct Segment: Identifiable, Hashable, Codable, Sendable {
    public var id = UUID()
    public var start: Double
    public var end: Double
    public var text: String
    public var speaker: String = ""
    /// A free-form note on this passage.
    public var memo: String = ""
    /// Page number, for passages imported from PDFs.
    public var page: Int?
    /// When each word was spoken, from the speech model (empty for typed or imported text).
    public var words: [Word] = []
    /// Legacy (project format v1): codes applied to the whole passage.
    /// Migrated to quotations when a v1 project is opened.
    public var codeIDs: [UUID] = []

    public init(start: Double = 0, end: Double = 0, text: String,
                speaker: String = "", memo: String = "", page: Int? = nil, words: [Word] = []) {
        self.words = words
        self.start = start
        self.end = end
        self.text = text
        self.speaker = speaker
        self.memo = memo
        self.page = page
    }

    private enum CodingKeys: String, CodingKey { case id, start, end, text, speaker, memo, page, words, codeIDs }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        start = try c.decodeIfPresent(Double.self, forKey: .start) ?? 0
        end = try c.decodeIfPresent(Double.self, forKey: .end) ?? 0
        text = try c.decode(String.self, forKey: .text)
        speaker = try c.decodeIfPresent(String.self, forKey: .speaker) ?? ""
        memo = try c.decodeIfPresent(String.self, forKey: .memo) ?? ""
        page = try c.decodeIfPresent(Int.self, forKey: .page)
        words = try c.decodeIfPresent([Word].self, forKey: .words) ?? []
        codeIDs = try c.decodeIfPresent([UUID].self, forKey: .codeIDs) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(start, forKey: .start)
        try c.encode(end, forKey: .end)
        try c.encode(text, forKey: .text)
        if !speaker.isEmpty { try c.encode(speaker, forKey: .speaker) }
        if !memo.isEmpty { try c.encode(memo, forKey: .memo) }
        try c.encodeIfPresent(page, forKey: .page)
        if !words.isEmpty { try c.encode(words, forKey: .words) }
    }
}

/// A label applied to quotations during qualitative analysis.
public struct Code: Identifiable, Hashable, Codable, Sendable {
    public var id = UUID()
    public var name: String
    public var colorIndex: Int
    /// What the code means, so it's applied consistently (the codebook entry).
    public var definition: String = ""
    /// The code group (category) this code belongs to, if any.
    public var groupID: UUID?

    public init(name: String, colorIndex: Int, definition: String = "", groupID: UUID? = nil) {
        self.name = name
        self.colorIndex = colorIndex
        self.definition = definition
        self.groupID = groupID
    }

    private enum CodingKeys: String, CodingKey { case id, name, colorIndex, definition, groupID }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        colorIndex = try c.decodeIfPresent(Int.self, forKey: .colorIndex) ?? 0
        definition = try c.decodeIfPresent(String.self, forKey: .definition) ?? ""
        groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID)
    }
}

/// A category of codes, e.g. "Emotions" holding "Overwhelmed" and "Relief".
/// Each code belongs to at most one group.
public struct CodeGroup: Identifiable, Hashable, Codable, Sendable {
    public var id = UUID()
    public var name: String
    /// What the group is about: a theme description for the write-up.
    public var memo: String = ""

    public init(name: String, memo: String = "") {
        self.name = name
        self.memo = memo
    }

    private enum CodingKeys: String, CodingKey { case id, name, memo }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        memo = try c.decodeIfPresent(String.self, forKey: .memo) ?? ""
    }
}

/// A highlighted run of text inside one passage, with the codes applied to it.
/// The range is in UTF-16 units (NSString / NSRange), and `text` keeps a copy of the
/// quoted words so the range can be found again after the passage is edited.
public struct Quotation: Identifiable, Hashable, Codable, Sendable {
    public var id = UUID()
    public var documentID: UUID
    public var segmentID: UUID
    public var location: Int
    public var length: Int
    public var text: String
    public var codeIDs: [UUID]
    public var comment: String = ""
    public var created = Date()

    public init(documentID: UUID, segmentID: UUID, range: NSRange, text: String,
                codeIDs: [UUID], comment: String = "") {
        self.documentID = documentID
        self.segmentID = segmentID
        self.location = range.location
        self.length = range.length
        self.text = text
        self.codeIDs = codeIDs
        self.comment = comment
    }

    public var range: NSRange {
        get { NSRange(location: location, length: length) }
        set { location = newValue.location; length = newValue.length }
    }
}

/// One source in a project: a transcribed recording, or an imported text/PDF.
public struct Document: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case transcript, text }

    public var id = UUID()
    public var name: String
    public var kind: Kind
    public var mediaPath: String?
    /// Media path relative to the project file, so a project folder can be moved.
    public var mediaRelativePath: String?
    /// File the text was imported from (for reference).
    public var sourcePath: String?
    public var segments: [Segment] = []
    /// The document memo: notes, or an AI summary.
    public var memo: String = ""
    public var added = Date()

    public init(name: String, kind: Kind, mediaPath: String? = nil, sourcePath: String? = nil,
                segments: [Segment] = []) {
        self.name = name
        self.kind = kind
        self.mediaPath = mediaPath
        self.sourcePath = sourcePath
        self.segments = segments
    }

    public var wordCount: Int {
        segments.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
    }

    public var duration: Double { segments.last?.end ?? 0 }

    /// The document's speakers, in the order they first speak. Speaker 1 is pressed with ⌘1.
    public var speakers: [String] {
        var seen = Set<String>()
        return segments.compactMap { s in
            guard !s.speaker.isEmpty, seen.insert(s.speaker).inserted else { return nil }
            return s.speaker
        }
    }

    /// The speaker a number key labels passages with: an existing speaker, or for the next
    /// number up, a new one ("Speaker 3"). Nil for a number further on, so a skipped number
    /// doesn't make a speaker whose number won't match its place in the list.
    public func speakerForKey(_ n: Int) -> String? {
        let list = speakers
        guard n >= 1 else { return nil }
        if n <= list.count { return list[n - 1] }
        guard n == list.count + 1 else { return nil }
        var name = "Speaker \(n)", k = n
        while list.contains(name) { k += 1; name = "Speaker \(k)" }
        return name
    }
}

/// What a `.hark` project file stores.
public struct ProjectFile: Codable {
    public var version = 2
    public var documents: [Document]
    public var codes: [Code]
    public var groups: [CodeGroup] = []
    public var quotations: [Quotation]
    public var localeID: String
    /// The research question, used to steer AI code suggestions.
    public var researchQuestion: String = ""

    public init(documents: [Document], codes: [Code], groups: [CodeGroup] = [], quotations: [Quotation],
                localeID: String, researchQuestion: String) {
        self.documents = documents
        self.codes = codes
        self.groups = groups
        self.quotations = quotations
        self.localeID = localeID
        self.researchQuestion = researchQuestion
    }

    private struct V1: Codable {
        var sourceName: String?
        var mediaPath: String?
        var localeID: String
        var segments: [Segment]
        var codes: [Code]
    }

    /// Reads a project, upgrading v1 files (a single transcript with codes on whole lines).
    public static func load(_ data: Data) throws -> ProjectFile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let v2 = try? decoder.decode(ProjectFile.self, from: data) { return v2 }
        let v1 = try decoder.decode(V1.self, from: data)
        var doc = Document(name: v1.sourceName.map { ($0 as NSString).deletingPathExtension } ?? "Transcript",
                           kind: .transcript, mediaPath: v1.mediaPath, segments: v1.segments)
        var quotes: [Quotation] = []
        for i in doc.segments.indices where !doc.segments[i].codeIDs.isEmpty {
            let seg = doc.segments[i]
            quotes.append(Quotation(documentID: doc.id, segmentID: seg.id,
                                    range: NSRange(location: 0, length: (seg.text as NSString).length),
                                    text: seg.text, codeIDs: seg.codeIDs))
            doc.segments[i].codeIDs = []
        }
        return ProjectFile(documents: [doc], codes: v1.codes, quotations: quotes,
                           localeID: v1.localeID, researchQuestion: "")
    }

    private enum CodingKeys: String, CodingKey { case version, documents, codes, groups, quotations, localeID, researchQuestion }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 2
        documents = try c.decode([Document].self, forKey: .documents)
        codes = try c.decodeIfPresent([Code].self, forKey: .codes) ?? []
        groups = try c.decodeIfPresent([CodeGroup].self, forKey: .groups) ?? []
        // A code pointing at a group that isn't there is treated as ungrouped.
        let ids = Set(groups.map(\.id))
        for i in codes.indices where codes[i].groupID.map({ !ids.contains($0) }) ?? false { codes[i].groupID = nil }
        quotations = try c.decodeIfPresent([Quotation].self, forKey: .quotations) ?? []
        localeID = try c.decodeIfPresent(String.self, forKey: .localeID) ?? "en-US"
        researchQuestion = try c.decodeIfPresent(String.self, forKey: .researchQuestion) ?? ""
    }
}
