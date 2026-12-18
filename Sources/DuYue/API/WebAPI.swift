import Foundation
import CryptoKit

/// Web-reader channel (weread.qq.com) for chapter text.
/// Protocol transcribed from the public web reader behavior as
/// documented by open-source projects (wereadx, MIT). Original
/// Swift implementation. Only fetches chapters the account is
/// entitled to; locked chapters surface as errors, never bypassed.
final class WebAPI {
    static let shared = WebAPI()
    var cookieProvider: () -> String? = { nil }
    var onCookieRenewed: ((String) -> Void)?

    private let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/117.0.0.0 Safari/537.36"
    private let referer = "https://weread.qq.com/web/reader/bb432f60813ab8444g014d61"

    // MARK: - Hashing / signing (web reader protocol)

    static func md5Hex(_ string: String) -> String {
        Insecure.MD5.hash(data: Data(string.utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    /// calcHash from the web reader: encodes a numeric/string id.
    static func calcHash(_ data: String) -> String {
        let dataMd5 = md5Hex(data)
        var result = String(dataMd5.prefix(3))
        let isNumeric = data.allSatisfy { $0.isNumber } && !data.isEmpty
        let flag: String
        var parts: [String] = []
        if isNumeric {
            flag = "3"
            var i = data.startIndex
            while i < data.endIndex {
                let j = data.index(i, offsetBy: 9, limitedBy: data.endIndex) ?? data.endIndex
                let chunk = String(data[i..<j])
                parts.append(String(Int(chunk) ?? 0, radix: 16))
                i = j
            }
        } else {
            flag = "4"
            var hex = ""
            for scalar in data.unicodeScalars {
                hex += String(scalar.value, radix: 16)
            }
            parts = [hex]
        }
        result += flag
        result += "2" + String(dataMd5.suffix(2))
        for (index, part) in parts.enumerated() {
            var lenHex = String(part.count, radix: 16)
            if lenHex.count == 1 { lenHex = "0" + lenHex }
            result += lenHex + part
            if index < parts.count - 1 { result += "g" }
        }
        if result.count < 20 {
            result += String(dataMd5.prefix(20 - result.count))
        }
        return result + String(md5Hex(result).prefix(3))
    }

    static func calcHash(_ data: Int) -> String { calcHash(String(data)) }

    /// Param signature `s`: sorted key=value pairs, custom hash.
    static func sign(_ params: [String: Any]) -> String {
        let joined = params.keys.sorted().map { key -> String in
            let value = params[key]!
            let text: String
            if let n = value as? NSNumber {
                // Match JS number stringification for integers.
                text = n.doubleValue == Double(n.int64Value)
                    ? String(n.int64Value) : n.stringValue
            } else {
                text = "\(value)"
            }
            let encoded = text.addingPercentEncoding(
                withAllowedCharacters: .alphanumerics.union(
                    CharacterSet(charactersIn: "-_.!~*'()"))) ?? text
            return "\(key)=\(encoded)"
        }.joined(separator: "&")
        return signHash(joined)
    }

    static func signHash(_ data: String) -> String {
        let chars = Array(data.utf16)
        let length = chars.count
        var n1: Int64 = 0x15051505
        var n2: Int64 = 0x15051505
        var i = length - 1
        while i > 0 {
            n1 = 0x7fffffff & (n1 ^ (Int64(chars[i]) << ((length - i) % 30)))
            n2 = 0x7fffffff & (n2 ^ (Int64(chars[i - 1]) << (i % 30)))
            i -= 2
        }
        return String(n1 + n2, radix: 16)
    }

    static func appId(userAgent: String) -> String {
        let parts = userAgent.split(separator: " ").map(String.init)
        var rnd1 = ""
        for part in parts.prefix(12) {
            rnd1 += String(part.count % 10)
        }
        var num: Int64 = 0
        for scalar in userAgent.utf16 {
            num = (131 * num + Int64(scalar)) & 0x7fffffff
        }
        var rnd2 = String(num)
        if rnd2.count > 16 { rnd2 = String(rnd2.prefix(16)) }
        return "wb" + rnd1 + "h" + rnd2
    }

    // MARK: - Chapter payload decryption

    /// chk(): strip 32-char MD5 header, verify.
    static func chk(_ data: String) -> String {
        guard data.count > 32 else { return data }
        let header = String(data.prefix(32))
        let body = String(data.dropFirst(32))
        return header == md5Hex(body).uppercased() ? body : ""
    }

    /// Full decrypt with tail-derived swap indices (actual entry point).
    static func decryptPayload(_ data: String) -> String {
        guard data.count > 1 else { return "" }
        var chars = Array(String(data.dropFirst()))
        let len = chars.count
        var swaps: [Int] = []
        if len >= 4 {
            if len < 11 {
                swaps = [0, 2]
            } else {
                let tailCount = min(4, Int(ceil(Double(len) / 10)))
                var digits = ""
                var i = len - 1
                while i > len - 1 - tailCount {
                    let code = chars[i].unicodeScalars.first?.value ?? 0
                    // JS: parseInt(charCode.toString(2), 4) appended as decimal
                    let binary = String(code, radix: 2)
                    digits += String(Int(binary, radix: 4) ?? 0)
                    i -= 1
                }
                let base = len - tailCount - 2
                let width = String(base).count
                var pos = 0
                let digitChars = Array(digits)
                while swaps.count < 10, pos + width < digitChars.count {
                    let slice1 = String(digitChars[pos..<(pos + width)])
                    swaps.append((Int(slice1) ?? 0) % base)
                    let slice2 = String(digitChars[(pos + 1)..<(pos + 1 + width)])
                    swaps.append((Int(slice2) ?? 0) % base)
                    pos += width
                }
            }
        }
        var i = swaps.count - 1
        while i >= 1 {
            for j in stride(from: 1, through: 0, by: -1) {
                let a = swaps[i] + j
                let b = swaps[i - 1] + j
                if a < chars.count, b < chars.count {
                    chars.swapAt(a, b)
                }
            }
            i -= 2
        }
        var b64 = String(chars).filter { !$0.isWhitespace }
        while b64.count % 4 != 0 { b64.append("=") }
        guard let decoded = Data(base64Encoded: b64),
              let text = String(data: decoded, encoding: .utf8) else { return "" }
        return text
    }

    // MARK: - HTTP plumbing

    private func makeRequest(url: String, method: String = "POST",
                             jsonBody: [String: Any]? = nil,
                             referer overrideReferer: String? = nil,
                             cookie: String? = nil,
                             timeout: TimeInterval = 30) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(overrideReferer ?? referer, forHTTPHeaderField: "Referer")
        request.setValue("https://weread.qq.com", forHTTPHeaderField: "Origin")
        if let cookie, !cookie.isEmpty {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        if let jsonBody {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: jsonBody)
        }
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw DuYueError.badResponse
            }
            return (data, http)
        } catch let error as DuYueError {
            throw error
        } catch {
            throw DuYueError.network(error.localizedDescription)
        }
    }

    private func jsonDict(_ data: Data) -> JSONDict {
        (try? JSONSerialization.jsonObject(with: data)) as? JSONDict ?? [:]
    }

    /// Throws for known auth error codes in a JSON body.
    private func checkAuthError(_ dict: JSONDict) throws {
        let code = jInt(dict["errCode"] ?? dict["errcode"])
        guard code != 0 else { return }
        let message = jStr(dict["errMsg"] ?? dict["errmsg"])
        switch code {
        case -2012, -2013, -12013:
            throw DuYueError.cookieExpired(message)
        case -2038:
            throw DuYueError.lockedChapter
        case -2010:
            throw DuYueError.cookieExpired(message)
        case -2014:
            throw DuYueError.api(code: code,
                                 message: "请求太频繁了，稍等一会儿再试")
        case -2041:
            throw DuYueError.api(
                code: code,
                message: "触发了微信读书的安全验证，请先打开微信读书 App 完成验证，再回来重试")
        default:
            throw DuYueError.api(code: code, message: message)
        }
    }

    // MARK: - QR login

    struct LoginSession {
        var uid: String
        var confirmURL: String
    }

    func beginQRLogin() async throws -> LoginSession {
        let (data, _) = try await send(makeRequest(
            url: "https://weread.qq.com/web/login/getuid", jsonBody: [:]))
        let dict = jsonDict(data)
        let uid = jStr(dict["uid"])
        guard !uid.isEmpty else { throw DuYueError.badResponse }
        return LoginSession(uid: uid,
                            confirmURL: "https://weread.qq.com/web/confirm?pf=2&uid=\(uid)")
    }

    /// Long-poll for scan confirmation; returns cookie string on success.
    /// Returns nil if the QR expired unscanned (scan == 0).
    func pollQRLogin(uid: String) async throws -> String? {
        let (data, _) = try await send(makeRequest(
            url: "https://weread.qq.com/web/login/getinfo",
            jsonBody: ["uid": uid], timeout: 180))
        var info = jsonDict(data)
        if jInt(info["scan"]) == 0, info["vid"] == nil {
            return nil
        }
        info.removeValue(forKey: "redirect_uri")
        info.removeValue(forKey: "expireMode")
        info.removeValue(forKey: "pf")
        info["fp"] = ""
        let (authData, _) = try await send(makeRequest(
            url: "https://weread.qq.com/web/login/weblogin", jsonBody: info))
        let auth = jsonDict(authData)
        let vid = jStr(auth["vid"])
        let skey = jStr(auth["accessToken"])
        let rt = jStr(auth["refreshToken"])
        guard !vid.isEmpty, !skey.isEmpty else {
            throw DuYueError.api(code: jInt(auth["errCode"]),
                                 message: jStr(auth["errMsg"] ?? auth["errmsg"]))
        }
        // session/init to activate the web session (best effort)
        _ = try? await send(makeRequest(
            url: "https://weread.qq.com/web/login/session/init",
            jsonBody: ["vid": auth["vid"] ?? vid, "pf": 0,
                       "skey": skey, "rt": rt]))
        return "wr_vid=\(vid);wr_skey=\(skey);wr_rt=\(rt);"
    }

    /// Try to renew wr_skey with existing cookie; returns new cookie.
    func renewCookie(cookie: String) async throws -> String {
        let rq = "%2Fweb%2Fshelf%2Fsync"
        for payload in [["rq": rq, "ql": false], ["rq": rq, "ql": true], ["rq": rq]]
            as [[String: Any]] {
            let (data, http) = try await send(makeRequest(
                url: "https://weread.qq.com/web/login/renewal",
                jsonBody: payload, cookie: cookie))
            let dict = jsonDict(data)
            if jInt(dict["succ"]) == 1 {
                var vid = "", skey = "", rt = ""
                let setCookie = http.value(forHTTPHeaderField: "Set-Cookie") ?? ""
                for part in setCookie.split(separator: ",") {
                    let pair = part.split(separator: ";").first ?? ""
                    let kv = pair.split(separator: "=", maxSplits: 1)
                    guard kv.count == 2 else { continue }
                    let name = kv[0].trimmingCharacters(in: .whitespaces)
                    let value = kv[1].trimmingCharacters(in: .whitespaces)
                        .removingPercentEncoding ?? String(kv[1])
                    if name == "wr_vid" { vid = value }
                    if name == "wr_skey" { skey = value }
                    if name == "wr_rt" { rt = value }
                }
                if !skey.isEmpty {
                    // Preserve old vid/rt if not re-issued.
                    let old = parseCookie(cookie)
                    return "wr_vid=\(vid.isEmpty ? (old["wr_vid"] ?? "") : vid);"
                        + "wr_skey=\(skey);"
                        + "wr_rt=\(rt.isEmpty ? (old["wr_rt"] ?? "") : rt);"
                }
            }
            if jInt(dict["errCode"]) == -12013 {
                throw DuYueError.cookieExpired(jStr(dict["errMsg"]))
            }
        }
        throw DuYueError.cookieExpired("续期失败")
    }

    private func parseCookie(_ cookie: String) -> [String: String] {
        var result: [String: String] = [:]
        for part in cookie.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            if kv.count == 2 {
                result[kv[0].trimmingCharacters(in: .whitespaces)] =
                    kv[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return result
    }

    /// Run a cookie-authenticated operation; on auth expiry try one
    /// renewal + retry before surfacing cookieExpired.
    func withCookie<T>(_ operation: (String) async throws -> T) async throws -> T {
        guard let cookie = cookieProvider(), !cookie.isEmpty else {
            throw DuYueError.noCookie
        }
        do {
            return try await operation(cookie)
        } catch DuYueError.cookieExpired {
            let renewed = try await renewCookie(cookie: cookie)
            onCookieRenewed?(renewed)
            return try await operation(renewed)
        }
    }

    // MARK: - Book format / chapter content

    /// "epub" or "txt" via web book info (needs cookie).
    func bookFormat(bookId: String, cookie: String) async throws -> String {
        var components = URLComponents(string: "https://weread.qq.com/web/book/info")!
        components.queryItems = [URLQueryItem(name: "bookId", value: bookId)]
        let (data, _) = try await send(makeRequest(
            url: components.url!.absoluteString, method: "GET", cookie: cookie))
        let dict = jsonDict(data)
        try checkAuthError(dict)
        let format = jStr(dict["format"]).lowercased()
        return format.isEmpty ? "epub" : format
    }

    private func chapterPart(bookId: String, chapterUid: Int, part: String,
                             st: Int, cookie: String,
                             pc: Int, ps: Int) async throws -> String {
        var payload: [String: Any] = [
            "b": Self.calcHash(bookId),
            "c": Self.calcHash(chapterUid),
            "r": Int(pow(Double(Int.random(in: 0..<10000)), 2)),
            "st": st,
            "ct": Int(Date().timeIntervalSince1970),
            "ps": Self.calcHash(ps),
            "pc": Self.calcHash(pc)
        ]
        payload["s"] = Self.sign(payload)
        let (data, http) = try await send(makeRequest(
            url: "https://weread.qq.com/web/book/chapter/\(part)",
            jsonBody: payload,
            referer: "https://weread.qq.com/web/reader/\(Self.calcHash(bookId))",
            cookie: cookie))
        let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? ""
        if contentType.contains("json") {
            let dict = jsonDict(data)
            try checkAuthError(dict)
            throw DuYueError.api(code: jInt(dict["errCode"]),
                                 message: jStr(dict["errMsg"] ?? dict["errmsg"]))
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        return text.isEmpty ? "" : Self.chk(text)
    }

    /// Fetch + decrypt one chapter. Returns raw HTML (epub) or text (txt).
    func chapterHTML(bookId: String, chapterUid: Int, format: String,
                     cookie: String) async throws -> String {
        let pc = Int(Date().timeIntervalSince1970)
        let ps = pc - Int.random(in: 2...10)
        if format == "txt" {
            async let t0 = chapterPart(bookId: bookId, chapterUid: chapterUid,
                                       part: "t_0", st: 0, cookie: cookie, pc: pc, ps: ps)
            async let t1 = chapterPart(bookId: bookId, chapterUid: chapterUid,
                                       part: "t_1", st: 1, cookie: cookie, pc: pc, ps: ps)
            let parts = try await [t0, t1]
            guard parts.allSatisfy({ !$0.isEmpty }) else {
                throw DuYueError.lockedChapter
            }
            return Self.decryptPayload(parts[0] + parts[1])
        } else {
            async let e0 = chapterPart(bookId: bookId, chapterUid: chapterUid,
                                       part: "e_0", st: 0, cookie: cookie, pc: pc, ps: ps)
            async let e1 = chapterPart(bookId: bookId, chapterUid: chapterUid,
                                       part: "e_1", st: 0, cookie: cookie, pc: pc, ps: ps)
            async let e3 = chapterPart(bookId: bookId, chapterUid: chapterUid,
                                       part: "e_3", st: 0, cookie: cookie, pc: pc, ps: ps)
            let parts = try await [e0, e1, e3]
            guard parts.allSatisfy({ !$0.isEmpty }) else {
                throw DuYueError.lockedChapter
            }
            return Self.decryptPayload(parts[0] + parts[1] + parts[2])
        }
    }

    /// Report reading progress to WeRead (best effort, keeps official
    /// progress roughly in sync). Percent is 0-100.
    func reportProgress(bookId: String, chapterUid: Int, percent: Int,
                        chapterOffset: Int, format: String, cookie: String) async {
        let pc = Int(Date().timeIntervalSince1970)
        let ps = pc - Int.random(in: 2...10)
        let ts = Int(Date().timeIntervalSince1970 * 1000)
        let rn = Int.random(in: 0..<1000)
        let salt = "3c5c8717f3daf09iop3423zafeqoi"
        let sg = SHA256.hash(data: Data("\(ts)\(rn)\(salt)".utf8))
            .map { String(format: "%02x", $0) }.joined()
        var payload: [String: Any] = [
            "appId": Self.appId(userAgent: userAgent),
            "b": Self.calcHash(bookId),
            "c": Self.calcHash(chapterUid),
            "ci": chapterUid,
            "co": chapterOffset,
            "ct": Int(Date().timeIntervalSince1970),
            "dy": 0,
            "fm": format,
            "pc": Self.calcHash(pc),
            "pr": percent,
            "ps": Self.calcHash(ps),
            "sm": "",
            "rt": 60,
            "ts": ts,
            "rn": rn,
            "sg": sg
        ]
        payload["s"] = Self.sign(payload)
        _ = try? await send(makeRequest(
            url: "https://weread.qq.com/web/book/read",
            jsonBody: payload, cookie: cookie))
    }
}
