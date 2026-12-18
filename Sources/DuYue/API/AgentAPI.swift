import Foundation

enum DuYueError: LocalizedError {
    case noAPIKey
    case noCookie
    case cookieExpired(String)
    case lockedChapter
    case api(code: Int, message: String)
    case network(String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .noAPIKey: return "还没有填写 API Key，请到「设置」里粘贴"
        case .noCookie: return "还没有扫码登录，阅读正文需要先扫码"
        case .cookieExpired(let m): return "登录已过期，请重新扫码。\(m)"
        case .lockedChapter: return "这一章需要购买或会员，读阅不会绕过付费"
        case .api(_, let m): return m.isEmpty ? "微信读书接口返回错误" : m
        case .network(let m): return "网络请求失败：\(m)"
        case .badResponse: return "接口返回了无法识别的数据"
        }
    }
}

/// Official WeChat Reading Agent API (Tencent/WeChatReading, skill 1.0.7).
/// Single gateway, flat params, Bearer key. Metadata/notes/stats only —
/// no chapter text (that goes through WebAPI).
final class AgentAPI {
    static let shared = AgentAPI()
    var apiKeyProvider: () -> String? = { nil }
    private let skillVersion = "1.0.7"
    private let gateway = URL(string: "https://i.weread.qq.com/api/agent/gateway")!

    func call(_ apiName: String, params: [String: Any] = [:]) async throws -> JSONDict {
        guard let key = apiKeyProvider(), !key.isEmpty else { throw DuYueError.noAPIKey }
        var body: [String: Any] = ["api_name": apiName, "skill_version": skillVersion]
        for (k, v) in params { body[k] = v }
        var request = URLRequest(url: gateway)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 30
        let data: Data
        do {
            (data, _) = try await URLSession.shared.data(for: request)
        } catch {
            throw DuYueError.network(error.localizedDescription)
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? JSONDict else { throw DuYueError.badResponse }
        if let code = dict["errcode"] as? NSNumber, code.intValue != 0 {
            throw DuYueError.api(code: code.intValue,
                                 message: jStr(dict["errmsg"]))
        }
        return dict
    }

    // MARK: Profile / shelf

    func profile() async throws -> UserProfile {
        let d = try await call("/user")
        return UserProfile(userVid: jStr(d["userVid"]), name: jStr(d["name"]),
                           avatar: jStr(d["avatar"]), signature: jStr(d["signature"]))
    }

    func shelf() async throws -> ShelfData {
        let d = try await call("/shelf/sync")
        var shelf = ShelfData()
        shelf.books = jArr(d["books"]).map { parseBook(jDict($0)) }
        shelf.albums = jArr(d["albums"]).map { item in
            let info = jDict(jDict(item)["albumInfo"])
            return Album(albumId: jStr(info["albumId"]), name: jStr(info["name"]),
                         authorName: jStr(info["authorName"]), cover: jStr(info["cover"]),
                         trackCount: jInt(info["trackCount"]), intro: jStr(info["intro"]))
        }
        shelf.archives = jArr(d["archive"]).map { item in
            let a = jDict(item)
            return (name: jStr(a["name"]),
                    bookIds: jArr(a["bookIds"]).map { jStr($0) })
        }
        return shelf
    }

    // MARK: Book

    func bookInfo(bookId: String) async throws -> Book {
        let d = try await call("/book/info", params: ["bookId": bookId])
        var book = parseBook(d)
        if book.bookId.isEmpty { book.bookId = bookId }
        return book
    }

    func chapters(bookId: String) async throws -> [Chapter] {
        let d = try await call("/book/chapterinfo", params: ["bookId": bookId])
        return jArr(d["chapters"]).map { item in
            let c = jDict(item)
            return Chapter(chapterUid: jInt(c["chapterUid"]),
                           chapterIdx: jInt(c["chapterIdx"]),
                           title: jStr(c["title"]),
                           wordCount: jInt(c["wordCount"]),
                           level: max(1, jInt(c["level"])),
                           price: jInt(c["price"]),
                           paid: jBool(c["paid"]),
                           updateTime: jInt(c["updateTime"]))
        }.sorted { $0.chapterIdx < $1.chapterIdx }
    }

    func progress(bookId: String) async throws -> BookProgress {
        let d = try await call("/book/getprogress", params: ["bookId": bookId])
        let b = jDict(d["book"])
        return BookProgress(chapterUid: jInt(b["chapterUid"]),
                            chapterOffset: jInt(b["chapterOffset"]),
                            progress: jInt(b["progress"]),
                            updateTime: jInt(b["updateTime"]),
                            recordReadingTime: jInt(b["recordReadingTime"]),
                            isStartReading: jBool(b["isStartReading"]),
                            finishTime: b["finishTime"] != nil ? jInt(b["finishTime"]) : nil)
    }

    /// Progress for many books, chunked concurrency (no bulk endpoint).
    func progressMap(bookIds: [String]) async -> [String: BookProgress] {
        var result: [String: BookProgress] = [:]
        let chunkSize = 8
        var index = 0
        while index < bookIds.count {
            let chunk = Array(bookIds[index..<min(index + chunkSize, bookIds.count)])
            await withTaskGroup(of: (String, BookProgress?).self) { group in
                for bookId in chunk {
                    group.addTask { [self] in
                        (bookId, try? await progress(bookId: bookId))
                    }
                }
                for await (bookId, value) in group {
                    if let value { result[bookId] = value }
                }
            }
            index += chunkSize
        }
        return result
    }

    // MARK: Search / discover

    func search(keyword: String, scope: Int, maxIdx: Int = 0, count: Int = 20)
        async throws -> (groups: [SearchGroup], hasMore: Bool) {
        let d = try await call("/store/search", params: [
            "keyword": keyword, "scope": scope, "maxIdx": maxIdx,
            "count": count, "context": keyword
        ])
        let groups = jArr(d["results"]).map { item -> SearchGroup in
            let g = jDict(item)
            var books: [Book] = []
            var idxs: [Int] = []
            for entry in jArr(g["books"]) {
                let e = jDict(entry)
                var book = parseBook(jDict(e["bookInfo"]))
                if book.title.isEmpty { book = parseBook(e) }
                if d["newRating"] == nil, e["newRating"] != nil {
                    book.rating = jDouble(e["newRating"])
                    book.ratingCount = jInt(e["newRatingCount"])
                    book.ratingTitle = jStr(jDict(e["newRatingDetail"])["title"]).nilIfEmpty
                    book.readingCount = jInt(e["readingCount"])
                }
                if !book.bookId.isEmpty {
                    books.append(book)
                    idxs.append(jInt(e["searchIdx"]))
                }
            }
            return SearchGroup(title: jStr(g["title"]), scope: jInt(g["scope"]),
                               books: books, searchIdxs: idxs)
        }.filter { !$0.books.isEmpty }
        return (groups, jBool(d["hasMore"]))
    }

    func recommend(count: Int = 24, maxIdx: Int = 0) async throws -> [Book] {
        let d = try await call("/book/recommend", params: [
            "count": count, "maxIdx": maxIdx, "context": "为你推荐"
        ])
        return jArr(d["books"]).map { parseBook(jDict($0)) }
            .filter { !$0.bookId.isEmpty }
    }

    func similar(bookId: String, count: Int = 12) async throws -> [Book] {
        let d = try await call("/book/similar", params: [
            "bookId": bookId, "count": count, "maxIdx": 0, "context": "相似推荐"
        ])
        let container = jDict(d["booksimilar"])
        return jArr(container["books"]).map { item in
            parseBook(jDict(jDict(item)["bookInfo"]))
        }.filter { !$0.bookId.isEmpty }
    }

    func friendsReading(count: Int = 20, maxIdx: Int? = nil)
        async throws -> (items: [FriendReading], hasMore: Bool, nextMaxIdx: Int) {
        var params: [String: Any] = ["count": count]
        if let maxIdx { params["maxIdx"] = maxIdx }
        let d = try await call("/discover/interact/type3", params: params)
        let items = jArr(d["items"]).compactMap { item -> FriendReading? in
            let it = jDict(item)
            let book = parseBook(jDict(it["book"]))
            guard !book.bookId.isEmpty else { return nil }
            let names = jArr(it["users"]).map { jStr(jDict($0)["name"]) }
                .filter { !$0.isEmpty }
            return FriendReading(book: book, userNames: names,
                                 updateTime: jInt(it["updateTime"]))
        }
        return (items, jBool(d["hasMore"]), jInt(d["nextMaxIdx"]))
    }

    // MARK: Notes

    func notebooks(count: Int = 50, lastSort: Int? = nil)
        async throws -> (books: [NotebookBook], totalBooks: Int, totalNotes: Int, hasMore: Bool) {
        var params: [String: Any] = ["count": count]
        if let lastSort { params["lastSort"] = lastSort }
        let d = try await call("/user/notebooks", params: params)
        let books = jArr(d["books"]).map { item -> NotebookBook in
            let it = jDict(item)
            var book = parseBook(jDict(it["book"]))
            if book.bookId.isEmpty { book.bookId = jStr(it["bookId"]) }
            return NotebookBook(book: book,
                                reviewCount: jInt(it["reviewCount"]),
                                noteCount: jInt(it["noteCount"]),
                                bookmarkCount: jInt(it["bookmarkCount"]),
                                readingProgress: jInt(it["readingProgress"]),
                                markedStatus: jInt(it["markedStatus"]),
                                sort: jInt(it["sort"]))
        }
        return (books, jInt(d["totalBookCount"]), jInt(d["totalNoteCount"]),
                jBool(d["hasMore"]))
    }

    func myHighlights(bookId: String) async throws -> [Highlight] {
        let d = try await call("/book/bookmarklist", params: ["bookId": bookId])
        return jArr(d["updated"]).map { item in
            let h = jDict(item)
            return Highlight(bookmarkId: jStr(h["bookmarkId"]),
                             bookId: jStr(h["bookId"]).isEmpty ? bookId : jStr(h["bookId"]),
                             chapterUid: jInt(h["chapterUid"]),
                             markText: jStr(h["markText"]),
                             createTime: jInt(h["createTime"]),
                             range: jStr(h["range"]),
                             colorStyle: jInt(h["colorStyle"]))
        }.filter { !$0.markText.isEmpty }
    }

    func myThoughts(bookId: String) async throws -> [Thought] {
        // NOTE: this endpoint takes lowercase `bookid`.
        let d = try await call("/review/list/mine",
                               params: ["bookid": bookId, "count": 50, "synckey": 0])
        return jArr(d["reviews"]).map { item in
            let r = jDict(jDict(item)["review"])
            let src = r.isEmpty ? jDict(item) : r
            return Thought(reviewId: jStr(src["reviewId"]),
                           content: jStr(src["content"]),
                           abstract: jStr(src["abstract"]).nilIfEmpty,
                           chapterUid: src["chapterUid"] != nil ? jInt(src["chapterUid"]) : nil,
                           chapterName: jStr(src["chapterName"]).nilIfEmpty,
                           createTime: jInt(src["createTime"]),
                           star: src["star"] != nil ? jInt(src["star"]) : -1)
        }.filter { !$0.content.isEmpty }
    }

    func popularHighlights(bookId: String, chapterUid: Int = 0) async throws -> [Highlight] {
        let d = try await call("/book/bestbookmarks",
                               params: ["bookId": bookId, "chapterUid": chapterUid, "synckey": 0])
        return jArr(d["items"]).map { item in
            let h = jDict(item)
            return Highlight(bookmarkId: jStr(h["bookmarkId"]),
                             bookId: bookId,
                             chapterUid: jInt(h["chapterUid"]),
                             markText: jStr(h["markText"]),
                             range: jStr(h["range"]),
                             totalCount: jInt(h["totalCount"]))
        }.filter { !$0.markText.isEmpty }
    }

    /// Official file import (HTML/Markdown) into the WeRead shelf.
    func importFile(content: String, fileName: String) async throws -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        let format = ext == "html" || ext == "htm" ? "html" : "markdown"
        do {
            let d = try await call("/file/import", params: [
                "content": content, "fileName": fileName, "format": format])
            switch jInt(d["status"]) {
            case 0: return "已导入到微信读书书架"
            case 1: return "已提交导入，稍等片刻后在书架刷新查看"
            case 3: return "这本书已经在你的微信读书书架里了"
            default: return "导入已提交，请稍后在书架确认"
            }
        } catch DuYueError.api(let code, _) where code == -2447 {
            return "正在导入中，稍等片刻后在书架刷新查看"
        }
    }

    // MARK: Stats

    func readStats(mode: String) async throws -> ReadStats {
        let d = try await call("/readdata/detail",
                               params: ["mode": mode, "baseTime": 0])
        var stats = ReadStats()
        stats.totalReadTime = jInt(d["totalReadTime"])
        stats.readDays = jInt(d["readDays"])
        stats.dayAverage = jInt(d["dayAverageReadTime"])
        if d["compare"] != nil { stats.compare = jDouble(d["compare"]) }
        let times = jDict(d["readTimes"])
        stats.buckets = times.map { (time: Int($0.key) ?? 0, seconds: jInt($0.value)) }
            .filter { $0.time > 0 }
            .sorted { $0.time < $1.time }
        stats.longest = jArr(d["readLongest"]).map { item in
            let it = jDict(item)
            let bookDict = jDict(it["book"])
            let albumDict = jDict(it["albumInfo"])
            if !bookDict.isEmpty {
                let book = parseBook(bookDict)
                return (book: book, title: book.title, readTime: jInt(it["readTime"]))
            }
            return (book: nil, title: jStr(albumDict["name"]),
                    readTime: jInt(it["readTime"]))
        }.filter { !$0.title.isEmpty }
        stats.categories = jArr(d["preferCategory"]).map { item in
            let c = jDict(item)
            return (title: jStr(c["categoryTitle"]),
                    readingTime: jInt(c["readingTime"]),
                    count: jInt(c["readingCount"]))
        }.filter { !$0.title.isEmpty }
        stats.preferCategoryWord = jStr(d["preferCategoryWord"]).nilIfEmpty
        stats.rankText = jStr(jDict(d["rank"])["text"]).nilIfEmpty
        if d["registTime"] != nil { stats.registTime = jInt(d["registTime"]) }
        return stats
    }
}
