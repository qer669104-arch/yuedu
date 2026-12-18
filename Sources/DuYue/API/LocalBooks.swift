import Foundation
import Compression
import UIKit

struct LocalBook: Identifiable, Hashable, Codable {
    var id: String
    var title: String
    var author: String
    var fileName: String
    var format: String        // txt / epub / pdf
    var importedAt: Double
    var chapterTitles: [String] = []

    var asBook: Book {
        var book = Book(bookId: "local:\(id)", title: title, author: author, cover: "")
        book.category = "本地"
        return book
    }
}

/// Local imported books (TXT/EPUB/PDF) stored in Documents/LocalBooks.
@MainActor
final class LocalBookStore: ObservableObject {
    @Published var books: [LocalBook] = []

    nonisolated static var rootDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("LocalBooks", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() { reload() }

    func directory(for book: LocalBook) -> URL {
        Self.rootDirectory.appendingPathComponent(book.id, isDirectory: true)
    }

    func fileURL(for book: LocalBook) -> URL {
        directory(for: book).appendingPathComponent(book.fileName)
    }

    func coverURL(for book: LocalBook) -> URL? {
        let url = directory(for: book).appendingPathComponent("cover.jpg")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func reload() {
        let dirs = (try? FileManager.default.contentsOfDirectory(
            at: Self.rootDirectory, includingPropertiesForKeys: nil)) ?? []
        books = dirs.compactMap { dir in
            let meta = dir.appendingPathComponent("meta.json")
            guard let data = try? Data(contentsOf: meta),
                  let book = try? JSONDecoder().decode(LocalBook.self, from: data)
            else { return nil }
            return book
        }.sorted { $0.importedAt > $1.importedAt }
    }

    @discardableResult
    func importBook(from source: URL) throws -> LocalBook {
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        let ext = source.pathExtension.lowercased()
        guard ["txt", "epub", "pdf"].contains(ext) else {
            throw NSError(domain: "DuYue.Import", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "暂不支持 .\(ext) 格式，支持 TXT / EPUB / PDF"])
        }
        let id = UUID().uuidString
        let dir = Self.rootDirectory.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: dest)

        var title = source.deletingPathExtension().lastPathComponent
        var author = "本地导入"
        var chapterTitles: [String] = []

        switch ext {
        case "epub":
            if let epub = try? EPUBParser.parse(url: dest) {
                if !epub.title.isEmpty { title = epub.title }
                if !epub.author.isEmpty { author = epub.author }
                chapterTitles = epub.chapters.map { $0.title }
                if let coverData = epub.coverData {
                    try? coverData.write(to: dir.appendingPathComponent("cover.jpg"))
                }
                // Cache extracted chapter texts for fast reading.
                let chaptersDir = dir.appendingPathComponent("chapters", isDirectory: true)
                try? FileManager.default.createDirectory(
                    at: chaptersDir, withIntermediateDirectories: true)
                for (index, chapter) in epub.chapters.enumerated() {
                    try? chapter.html.write(
                        to: chaptersDir.appendingPathComponent("\(index).html"),
                        atomically: true, encoding: .utf8)
                }
                // Extract images referenced by chapters
                for (name, data) in epub.images {
                    let imageURL = chaptersDir.appendingPathComponent(
                        (name as NSString).lastPathComponent)
                    try? data.write(to: imageURL)
                }
            }
        case "txt":
            let text = Self.readTextFile(dest)
            chapterTitles = TXTChapterSplitter.split(text).map { $0.title }
        default:
            break
        }

        let book = LocalBook(id: id, title: title, author: author,
                             fileName: source.lastPathComponent, format: ext,
                             importedAt: Date().timeIntervalSince1970,
                             chapterTitles: chapterTitles)
        let meta = try JSONEncoder().encode(book)
        try meta.write(to: dir.appendingPathComponent("meta.json"))
        reload()
        return book
    }

    func delete(_ book: LocalBook) {
        try? FileManager.default.removeItem(at: directory(for: book))
        reload()
    }

    func update(_ book: LocalBook) {
        let meta = directory(for: book).appendingPathComponent("meta.json")
        if let data = try? JSONEncoder().encode(book) {
            try? data.write(to: meta)
        }
        reload()
    }

    /// Chapter blocks for txt/epub local books.
    func chapterBlocks(book: LocalBook, chapterIndex: Int) -> [ChapterBlock] {
        switch book.format {
        case "txt":
            let text = Self.readTextFile(fileURL(for: book))
            let chapters = TXTChapterSplitter.split(text)
            guard chapters.indices.contains(chapterIndex) else { return [] }
            return ChapterParser.parsePlainText(chapters[chapterIndex].body)
        case "epub":
            let url = directory(for: book)
                .appendingPathComponent("chapters/\(chapterIndex).html")
            guard let html = try? String(contentsOf: url, encoding: .utf8) else {
                return []
            }
            var blocks = ChapterParser.parse(html: html, bookId: book.id)
            // Rewrite image URLs to extracted local files.
            blocks = blocks.map { block in
                if case .image(let remote) = block {
                    let local = directory(for: book)
                        .appendingPathComponent("chapters/\(remote.lastPathComponent)")
                    if FileManager.default.fileExists(atPath: local.path) {
                        return .image(local)
                    }
                }
                return block
            }
            return blocks
        default:
            return []
        }
    }

    static func readTextFile(_ url: URL) -> String {
        guard let data = try? Data(contentsOf: url) else { return "" }
        for encoding in [String.Encoding.utf8,
                         String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))),
                         .unicode, .isoLatin1] {
            if let text = String(data: data, encoding: encoding), !text.isEmpty {
                return text
            }
        }
        return String(decoding: data, as: UTF8.self)
    }
}

enum TXTChapterSplitter {
    struct Part { var title: String; var body: String }

    static func split(_ text: String) -> [Part] {
        let pattern = #"^\s*(第[0-9零一二三四五六七八九十百千两]+[章节卷回部集].{0,40}|Chapter\s+\d+.{0,40}|序章|楔子|引子|尾声|后记|番外.{0,30})\s*$"#
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: [.anchorsMatchLines]) else {
            return [Part(title: "正文", body: text)]
        }
        let ns = text as NSString
        let matches = regex.matches(in: text,
                                    range: NSRange(location: 0, length: ns.length))
        guard matches.count >= 2 else {
            return [Part(title: "正文", body: text)]
        }
        var parts: [Part] = []
        for (index, match) in matches.enumerated() {
            let title = ns.substring(with: match.range)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let bodyStart = match.range.location + match.range.length
            let bodyEnd = index + 1 < matches.count
                ? matches[index + 1].range.location : ns.length
            let body = ns.substring(with: NSRange(
                location: bodyStart, length: max(0, bodyEnd - bodyStart)))
            parts.append(Part(title: title, body: body))
        }
        // Preamble before first heading
        if let first = matches.first, first.range.location > 200 {
            let preamble = ns.substring(to: first.range.location)
            parts.insert(Part(title: "序", body: preamble), at: 0)
        }
        return parts
    }
}

// MARK: - Minimal ZIP reader (stored + deflate)

enum ZipReader {
    struct Entry {
        var name: String
        var data: Data
    }

    static func entries(url: URL) throws -> [Entry] {
        let data = try Data(contentsOf: url)
        return try entries(data: data)
    }

    static func entries(data: Data) throws -> [Entry] {
        let bytes = [UInt8](data)
        func u16(_ offset: Int) -> Int {
            Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
        }
        func u32(_ offset: Int) -> Int {
            Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
                | (Int(bytes[offset + 2]) << 16) | (Int(bytes[offset + 3]) << 24)
        }
        // Find End Of Central Directory
        var eocd = -1
        var i = bytes.count - 22
        while i >= 0 {
            if u32(i) == 0x06054b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw NSError(domain: "DuYue.Zip", code: 1) }
        let count = u16(eocd + 10)
        var offset = u32(eocd + 16)
        var result: [Entry] = []
        for _ in 0..<count {
            guard offset + 46 <= bytes.count, u32(offset) == 0x02014b50 else { break }
            let method = u16(offset + 10)
            let compressedSize = u32(offset + 20)
            let nameLength = u16(offset + 28)
            let extraLength = u16(offset + 30)
            let commentLength = u16(offset + 32)
            let localOffset = u32(offset + 42)
            let nameData = Data(bytes[(offset + 46)..<(offset + 46 + nameLength)])
            let name = String(data: nameData, encoding: .utf8) ?? ""
            // Local header
            if localOffset + 30 <= bytes.count, u32(localOffset) == 0x04034b50 {
                let localNameLength = u16(localOffset + 26)
                let localExtraLength = u16(localOffset + 28)
                let dataStart = localOffset + 30 + localNameLength + localExtraLength
                let compressed = Data(bytes[dataStart..<min(bytes.count,
                                                             dataStart + compressedSize)])
                let content: Data?
                switch method {
                case 0:
                    content = compressed
                case 8:
                    content = inflate(compressed)
                default:
                    content = nil
                }
                if let content {
                    result.append(Entry(name: name, data: content))
                }
            }
            offset += 46 + nameLength + extraLength + commentLength
        }
        return result
    }

    private static func inflate(_ data: Data) -> Data? {
        // Raw DEFLATE via Compression framework.
        let capacity = max(data.count * 8, 1 << 20)
        var destination = Data(count: capacity)
        let written = destination.withUnsafeMutableBytes { dst -> Int in
            data.withUnsafeBytes { src -> Int in
                guard let dstBase = dst.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let srcBase = src.baseAddress?.assumingMemoryBound(to: UInt8.self)
                else { return 0 }
                return compression_decode_buffer(
                    dstBase, capacity, srcBase, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        destination.count = written
        return destination
    }
}

// MARK: - EPUB parser

enum EPUBParser {
    struct ChapterContent {
        var title: String
        var html: String
    }
    struct Result {
        var title: String = ""
        var author: String = ""
        var coverData: Data? = nil
        var chapters: [ChapterContent] = []
        var images: [(String, Data)] = []
    }

    static func parse(url: URL) throws -> Result {
        let entries = try ZipReader.entries(url: url)
        let byName = Dictionary(entries.map { ($0.name, $0.data) },
                                uniquingKeysWith: { first, _ in first })
        var result = Result()

        // container.xml -> OPF path
        var opfPath = ""
        if let container = byName["META-INF/container.xml"],
           let text = String(data: container, encoding: .utf8),
           let match = firstMatch(#"full-path="([^"]+)""#, in: text) {
            opfPath = match
        }
        if opfPath.isEmpty {
            opfPath = entries.first { $0.name.hasSuffix(".opf") }?.name ?? ""
        }
        guard let opfData = byName[opfPath],
              let opf = String(data: opfData, encoding: .utf8) else {
            throw NSError(domain: "DuYue.EPUB", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "无法解析 EPUB 结构"])
        }
        let opfDir = (opfPath as NSString).deletingLastPathComponent

        result.title = stripTags(firstMatch(#"<dc:title[^>]*>(.*?)</dc:title>"#,
                                            in: opf) ?? "")
        result.author = stripTags(firstMatch(#"<dc:creator[^>]*>(.*?)</dc:creator>"#,
                                             in: opf) ?? "")

        // Manifest: id -> href, media-type, properties
        var manifest: [String: (href: String, type: String, properties: String)] = [:]
        for item in allMatches(#"<item\s+([^>]+)>"#, in: opf) {
            let id = attr("id", in: item) ?? ""
            let href = attr("href", in: item) ?? ""
            let type = attr("media-type", in: item) ?? ""
            let properties = attr("properties", in: item) ?? ""
            if !id.isEmpty { manifest[id] = (href, type, properties) }
        }

        // Cover: properties=cover-image or meta cover
        var coverHref: String? = manifest.values
            .first { $0.properties.contains("cover-image") }?.href
        if coverHref == nil,
           let coverId = firstMatch(#"<meta[^>]+name="cover"[^>]+content="([^"]+)""#,
                                    in: opf) {
            coverHref = manifest[coverId]?.href
        }
        if let coverHref {
            let path = resolve(href: coverHref, relativeTo: opfDir)
            result.coverData = byName[path]
        }

        // Spine order
        let spineIds = allMatches(#"<itemref\s+[^>]*idref="([^"]+)""#, in: opf,
                                  group: 1)
        var index = 0
        for id in spineIds {
            guard let item = manifest[id] else { continue }
            let path = resolve(href: item.href, relativeTo: opfDir)
            guard let data = byName[path],
                  let html = String(data: data, encoding: .utf8) else { continue }
            index += 1
            let title = stripTags(firstMatch(#"<title[^>]*>(.*?)</title>"#, in: html)
                                  ?? "")
            result.chapters.append(ChapterContent(
                title: title.isEmpty ? "第\(index)章" : title, html: html))
        }

        result.images = entries
            .filter { $0.name.lowercased().hasSuffix(".jpg")
                || $0.name.lowercased().hasSuffix(".jpeg")
                || $0.name.lowercased().hasSuffix(".png")
                || $0.name.lowercased().hasSuffix(".gif")
                || $0.name.lowercased().hasSuffix(".webp") }
            .map { ($0.name, $0.data) }
        return result
    }

    private static func resolve(href: String, relativeTo dir: String) -> String {
        let decoded = href.removingPercentEncoding ?? href
        if dir.isEmpty { return decoded }
        // Normalize ../ segments
        var parts = dir.split(separator: "/").map(String.init)
        for segment in decoded.split(separator: "/") {
            if segment == ".." {
                if !parts.isEmpty { parts.removeLast() }
            } else if segment != "." {
                parts.append(String(segment))
            }
        }
        return parts.joined(separator: "/")
    }

    private static func attr(_ name: String, in text: String) -> String? {
        firstMatch("\(name)=\"([^\"]+)\"", in: text)
    }

    private static func firstMatch(_ pattern: String, in text: String,
                                   group: Int = 1) -> String? {
        guard let regex = try? NSRegularExpression(
                pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]),
              let match = regex.firstMatch(
                in: text, range: NSRange(location: 0, length: (text as NSString).length)),
              match.range(at: group).location != NSNotFound
        else { return nil }
        return (text as NSString).substring(with: match.range(at: group))
    }

    private static func allMatches(_ pattern: String, in text: String,
                                   group: Int = 1) -> [String] {
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive])
        else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .compactMap { match in
                match.range(at: group).location != NSNotFound
                    ? ns.substring(with: match.range(at: group)) : nil
            }
    }

    private static func stripTags(_ html: String) -> String {
        ChapterParser.stripTags(html)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
