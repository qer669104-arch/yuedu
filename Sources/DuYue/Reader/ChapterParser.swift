import Foundation

enum ChapterBlock: Identifiable, Hashable {
    case heading(String)
    case paragraph(String)
    case quote(String)
    case image(URL)
    case divider

    var id: String {
        switch self {
        case .heading(let t): return "h-\(t.hashValue)"
        case .paragraph(let t): return "p-\(t.hashValue)"
        case .quote(let t): return "q-\(t.hashValue)"
        case .image(let u): return "i-\(u.absoluteString)"
        case .divider: return "d-\(UUID().uuidString)"
        }
    }

    var plainText: String {
        switch self {
        case .heading(let t), .paragraph(let t), .quote(let t): return t
        case .image, .divider: return ""
        }
    }
}

/// Parses decrypted chapter HTML (epub) or plain text (txt) into blocks.
enum ChapterParser {
    static func parse(html: String, bookId: String) -> [ChapterBlock] {
        var text = html
        // Normalize image sources: data-src -> src, drop base64 placeholders,
        // resolve relative paths against the epub resource host.
        text = regexReplace(text, pattern: #"<img[^>]+?src="data:[^"]+"[^>]*?>"#,
                            template: "")
        text = text.replacingOccurrences(of: "data-src=\"", with: "src=\"")

        var blocks: [ChapterBlock] = []
        // Tokenize by block-level tags, keeping img tags as tokens.
        let pattern = #"<(h[1-6]|p|div|blockquote|li|img|hr)[^>]*>(.*?)</\1>|<img[^>]*>|<hr[^>]*>"#
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive])
        else { return fallbackText(html) }

        let ns = text as NSString
        var lastEnd = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            // Text between blocks
            if match.range.location > lastEnd {
                let between = ns.substring(
                    with: NSRange(location: lastEnd,
                                  length: match.range.location - lastEnd))
                appendText(between, into: &blocks, heading: false, quote: false)
            }
            lastEnd = match.range.location + match.range.length
            let whole = ns.substring(with: match.range)
            let tag = match.range(at: 1).location != NSNotFound
                ? ns.substring(with: match.range(at: 1)).lowercased() : ""
            if whole.lowercased().hasPrefix("<img") || tag == "img" {
                if let url = imageURL(from: whole, bookId: bookId) {
                    blocks.append(.image(url))
                }
                continue
            }
            if whole.lowercased().hasPrefix("<hr") || tag == "hr" {
                blocks.append(.divider)
                continue
            }
            let inner = match.range(at: 2).location != NSNotFound
                ? ns.substring(with: match.range(at: 2)) : ""
            // Images nested inside a block
            if let imgRegex = try? NSRegularExpression(
                pattern: #"<img[^>]*>"#, options: .caseInsensitive) {
                let innerNS = inner as NSString
                for imgMatch in imgRegex.matches(
                    in: inner, range: NSRange(location: 0, length: innerNS.length)) {
                    let imgTag = innerNS.substring(with: imgMatch.range)
                    if let url = imageURL(from: imgTag, bookId: bookId) {
                        blocks.append(.image(url))
                    }
                }
            }
            appendText(inner, into: &blocks,
                       heading: tag.hasPrefix("h"),
                       quote: tag == "blockquote")
        }
        if lastEnd < ns.length {
            appendText(ns.substring(from: lastEnd), into: &blocks,
                       heading: false, quote: false)
        }
        let cleaned = blocks.filter {
            if case .divider = $0 { return true }
            if case .image = $0 { return true }
            return !$0.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return cleaned.isEmpty ? fallbackText(html) : cleaned
    }

    static func parsePlainText(_ text: String) -> [ChapterBlock] {
        text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { .paragraph($0) }
    }

    private static func appendText(_ raw: String, into blocks: inout [ChapterBlock],
                                   heading: Bool, quote: Bool) {
        let cleaned = stripTags(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        // Split long runs on blank lines / <br> already converted to \n
        for part in cleaned.components(separatedBy: "\n") {
            let line = part.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if heading {
                blocks.append(.heading(line))
            } else if quote {
                blocks.append(.quote(line))
            } else {
                blocks.append(.paragraph(line))
            }
        }
    }

    static func stripTags(_ html: String) -> String {
        var text = html
        text = regexReplace(text, pattern: #"<br\s*/?>"#, template: "\n")
        text = regexReplace(text, pattern: #"<[^>]+>"#, template: "")
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
            ("&ldquo;", "“"), ("&rdquo;", "”"),
            ("&lsquo;", "‘"), ("&rsquo;", "’"),
            ("&mdash;", "—"), ("&ndash;", "–"), ("&hellip;", "…")
        ]
        for (entity, replacement) in entities {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        // Numeric entities
        if let regex = try? NSRegularExpression(pattern: #"&#(\d+);"#) {
            let ns = text as NSString
            var result = ""
            var last = 0
            for match in regex.matches(in: text,
                                       range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(
                    location: last, length: match.range.location - last))
                let code = Int(ns.substring(with: match.range(at: 1))) ?? 0
                if let scalar = UnicodeScalar(code) {
                    result += String(scalar)
                }
                last = match.range.location + match.range.length
            }
            result += ns.substring(from: last)
            text = result
        }
        return text
    }

    private static func imageURL(from imgTag: String, bookId: String) -> URL? {
        guard let regex = try? NSRegularExpression(
                pattern: #"src="([^"]+)""#, options: .caseInsensitive),
              let match = regex.firstMatch(
                in: imgTag,
                range: NSRange(location: 0, length: (imgTag as NSString).length))
        else { return nil }
        var src = (imgTag as NSString).substring(with: match.range(at: 1))
        if src.hasPrefix("data:") { return nil }
        if src.hasPrefix("//") { src = "https:" + src }
        if !src.hasPrefix("http") {
            let trimmed = src.hasPrefix("/") ? String(src.dropFirst()) : src
            src = "https://res.weread.qq.com/wrepub/web/\(bookId)/\(trimmed)"
        }
        return URL(string: src)
    }

    private static func fallbackText(_ html: String) -> [ChapterBlock] {
        parsePlainText(stripTags(html))
    }

    private static func regexReplace(_ text: String, pattern: String,
                                     template: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive])
        else { return text }
        return regex.stringByReplacingMatches(
            in: text, range: NSRange(location: 0, length: (text as NSString).length),
            withTemplate: template)
    }
}
