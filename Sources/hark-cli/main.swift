import Foundation
import HarkCore

// hark-cli <file> [--lang en-US] [--format txt|timestamped|srt|vtt|json|csv] [--out path]
//          --list-languages

func usage() -> Never {
    FileHandle.standardError.write(Data("""
    usage: hark-cli <audio, video, text, Word or PDF file> [--lang <locale>] [--format txt|timestamped|srt|vtt|json|csv] [--out <path>]
           hark-cli --list-languages

    """.utf8))
    exit(2)
}

var args = Array(CommandLine.arguments.dropFirst())
var input: String?
var lang: String?
var format = Exporter.Format.txt
var outPath: String?

while !args.isEmpty {
    let a = args.removeFirst()
    switch a {
    case "--list-languages":
        for l in await Engine.supportedLocales() {
            print("\(l.identifier)\t\(Engine.displayName(l))")
        }
        exit(0)
    case "--lang": guard !args.isEmpty else { usage() }; lang = args.removeFirst()
    case "--format":
        guard !args.isEmpty, let f = Exporter.Format(rawValue: args.removeFirst()) else { usage() }
        format = f
    case "--out": guard !args.isEmpty else { usage() }; outPath = args.removeFirst()
    case "-h", "--help": usage()
    default: if input == nil { input = a } else { usage() }
    }
}

guard let input else { usage() }
let url = URL(fileURLWithPath: (input as NSString).expandingTildeInPath)
let locale = if let lang { Locale(identifier: lang) } else { await Engine.defaultLocale() }

var segments: [Segment] = []
if Importer.isTextDocument(url) {
    do { segments = try Importer.importDocument(url) }
    catch { FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8)); exit(1) }
} else {
do {
    try await Engine.transcribe(url: url, locale: locale) { seg, progress in
        segments.append(seg)
        FileHandle.standardError.write(Data("\r\(Int(progress * 100))%".utf8))
    }
    FileHandle.standardError.write(Data("\r     \r".utf8))
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    exit(1)
}
}

let output = Exporter.render(segments, as: format)
if let outPath {
    try output.write(toFile: (outPath as NSString).expandingTildeInPath, atomically: true, encoding: .utf8)
} else {
    print(output)
}
