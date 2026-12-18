import Foundation

struct Book: Identifiable, Hashable {
    var bookId: String
    var title: String
    var author: String
    var cover: String
    var intro: String = ""
    var category: String = ""
    var publisher: String = ""
    var rating: Double? = nil        // 0-100
    var ratingCount: Int? = nil
    var ratingTitle: String? = nil
    var readingCount: Int? = nil
    var price: Int? = nil            // cents
    var payType: Int? = nil
    var finishReading: Bool = false
    var readUpdateTime: Int = 0
    var updateTime: Int = 0
    var isTop: Bool = false
    var secret: Bool = false
    var readerLink: String? = nil
    var deepLink: String? = nil
    var reason: String? = nil
    var id: String { bookId }
    var coverURL: URL? { URL(string: cover) }
    var ratingText: String? {
        guard let rating else { return nil }
        return String(format: "%.1f", rating / 10)
    }
}

struct Album: Identifiable, Hashable {
    var albumId: String
    var name: String
    var authorName: String
    var cover: String
    var trackCount: Int = 0
    var intro: String = ""
    var id: String { albumId }
}

struct ShelfData {
    var books: [Book] = []
    var albums: [Album] = []
    var archives: [(name: String, bookIds: [String])] = []
}

struct Chapter: Identifiable, Hashable {
    var chapterUid: Int
    var chapterIdx: Int
    var title: String
    var wordCount: Int = 0
    var level: Int = 1
    var price: Int = 0
    var paid: Bool = false
    var updateTime: Int = 0
    var id: Int { chapterUid }
    var isLocked: Bool { price > 0 && !paid }
}

struct BookProgress: Hashable {
    var chapterUid: Int = 0
    var chapterOffset: Int = 0
    var progress: Int = 0           // 0-100
    var updateTime: Int = 0
    var recordReadingTime: Int = 0
    var isStartReading: Bool = false
    var finishTime: Int? = nil
}

struct Highlight: Identifiable, Hashable {
    var bookmarkId: String
    var bookId: String
    var chapterUid: Int
    var markText: String
    var createTime: Int = 0
    var range: String = ""
    var colorStyle: Int = 0
    var totalCount: Int? = nil      // popular highlights heat
    var chapterTitle: String = ""
    var id: String { bookmarkId }
}

struct Thought: Identifiable, Hashable {
    var reviewId: String
    var content: String
    var abstract: String? = nil
    var chapterUid: Int? = nil
    var chapterName: String? = nil
    var createTime: Int = 0
    var star: Int = -1
    var id: String { reviewId }
}

struct NotebookBook: Identifiable, Hashable {
    var book: Book
    var reviewCount: Int = 0
    var noteCount: Int = 0
    var bookmarkCount: Int = 0
    var readingProgress: Int = 0
    var markedStatus: Int = 0
    var sort: Int = 0
    var id: String { book.bookId }
    var totalNotes: Int { reviewCount + noteCount + bookmarkCount }
}

struct SearchGroup: Identifiable {
    var title: String
    var scope: Int
    var books: [Book]
    var searchIdxs: [Int]
    var id: String { "\(scope)-\(title)" }
}

struct FriendReading: Identifiable {
    var book: Book
    var userNames: [String]
    var updateTime: Int
    var id: String { book.bookId + "-\(updateTime)" }
}

struct ReadStats {
    var totalReadTime: Int = 0
    var readDays: Int = 0
    var dayAverage: Int = 0
    var compare: Double? = nil
    var buckets: [(time: Int, seconds: Int)] = []
    var longest: [(book: Book?, title: String, readTime: Int)] = []
    var categories: [(title: String, readingTime: Int, count: Int)] = []
    var preferCategoryWord: String? = nil
    var rankText: String? = nil
    var registTime: Int? = nil
}

struct UserProfile {
    var userVid: String = ""
    var name: String = ""
    var avatar: String = ""
    var signature: String = ""
}

// MARK: - Flexible JSON access

typealias JSONDict = [String: Any]

func jDict(_ v: Any?) -> JSONDict { v as? JSONDict ?? [:] }
func jArr(_ v: Any?) -> [Any] { v as? [Any] ?? [] }
func jStr(_ v: Any?) -> String {
    if let s = v as? String { return s }
    if let n = v as? NSNumber { return n.stringValue }
    return ""
}
func jInt(_ v: Any?) -> Int {
    if let n = v as? NSNumber { return n.intValue }
    if let s = v as? String { return Int(s) ?? 0 }
    return 0
}
func jDouble(_ v: Any?) -> Double {
    if let n = v as? NSNumber { return n.doubleValue }
    if let s = v as? String { return Double(s) ?? 0 }
    return 0
}
func jBool(_ v: Any?) -> Bool {
    if let b = v as? Bool { return b }
    return jInt(v) != 0
}

func parseBook(_ d: JSONDict) -> Book {
    var b = Book(bookId: jStr(d["bookId"]),
                 title: jStr(d["title"]),
                 author: jStr(d["author"]),
                 cover: jStr(d["cover"]))
    b.intro = jStr(d["intro"])
    b.category = jStr(d["category"])
    b.publisher = jStr(d["publisher"])
    if d["newRating"] != nil { b.rating = jDouble(d["newRating"]) }
    if d["newRatingCount"] != nil { b.ratingCount = jInt(d["newRatingCount"]) }
    b.ratingTitle = jStr(jDict(d["newRatingDetail"])["title"]).nilIfEmpty
    if d["readingCount"] != nil { b.readingCount = jInt(d["readingCount"]) }
    if d["price"] != nil { b.price = jInt(d["price"]) }
    if d["payType"] != nil { b.payType = jInt(d["payType"]) }
    b.finishReading = jBool(d["finishReading"])
    b.readUpdateTime = jInt(d["readUpdateTime"])
    b.updateTime = jInt(d["updateTime"])
    b.isTop = jBool(d["isTop"])
    b.secret = jBool(d["secret"])
    b.readerLink = jStr(d["readerLink"]).nilIfEmpty
    b.deepLink = jStr(d["deepLink"]).nilIfEmpty
    b.reason = jStr(d["reason"]).nilIfEmpty
    return b
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

func formatDuration(_ seconds: Int) -> String {
    if seconds < 60 { return "\(seconds)秒" }
    let minutes = seconds / 60
    if minutes < 60 { return "\(minutes)分钟" }
    let hours = minutes / 60
    let rest = minutes % 60
    return rest == 0 ? "\(hours)小时" : "\(hours)小时\(rest)分"
}

func formatCount(_ n: Int) -> String {
    if n >= 10000 {
        return String(format: "%.1f万", Double(n) / 10000)
    }
    return "\(n)"
}

func formatDate(_ ts: Int) -> String {
    guard ts > 0 else { return "" }
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
}
