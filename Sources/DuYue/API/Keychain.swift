import Foundation
import Security
import SwiftUI
import CoreText

enum KeychainStore {
    private static let service = "com.hannah.duyue"

    static func save(_ value: String, key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func read(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Credentials: official Agent API key + web-reader cookies.
/// Both live in Keychain only, never in UserDefaults/logs.
@MainActor
final class SessionStore: ObservableObject {
    @Published var apiKey: String? {
        didSet { persist(apiKey, key: "weread-api-key") }
    }
    @Published var cookie: String? {
        didSet { persist(cookie, key: "weread-cookie") }
    }
    @Published var cookieSavedAt: Date? {
        didSet {
            if let cookieSavedAt {
                UserDefaults.standard.set(cookieSavedAt.timeIntervalSince1970,
                                          forKey: "weread-cookie-saved-at")
            } else {
                UserDefaults.standard.removeObject(forKey: "weread-cookie-saved-at")
            }
        }
    }
    @Published var profile: UserProfile?

    var hasAPIKey: Bool { !(apiKey ?? "").isEmpty }
    var hasCookie: Bool { !(cookie ?? "").isEmpty }
    /// Web cookies last ~3 days; treat >2.5 days as likely expired.
    var cookieLikelyExpired: Bool {
        guard hasCookie, let cookieSavedAt else { return hasCookie }
        return Date().timeIntervalSince(cookieSavedAt) > 2.5 * 24 * 3600
    }

    init() {
        apiKey = KeychainStore.read(key: "weread-api-key")
        cookie = KeychainStore.read(key: "weread-cookie")
        let ts = UserDefaults.standard.double(forKey: "weread-cookie-saved-at")
        cookieSavedAt = ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

    private func persist(_ value: String?, key: String) {
        if let value, !value.isEmpty {
            KeychainStore.save(value, key: key)
        } else {
            KeychainStore.delete(key: key)
        }
    }

    func setCookie(_ newCookie: String) {
        cookie = newCookie
        cookieSavedAt = Date()
    }

    var profileName: String {
        get { profile?.name ?? "" }
        set {
            var p = profile ?? UserProfile()
            p.name = newValue
            profile = p
        }
    }
    var profileAvatar: String {
        get { profile?.avatar ?? "" }
        set {
            var p = profile ?? UserProfile()
            p.avatar = newValue
            profile = p
        }
    }

    func clearAPIKey() { apiKey = nil }

    func clearCookie() {
        cookie = nil
        cookieSavedAt = nil
    }
}

enum ReaderThemeOption: String, CaseIterable {
    case paper, parchment, green, night, system
    var label: String {
        switch self {
        case .paper: return "纸色"
        case .parchment: return "羊皮纸"
        case .green: return "护眼绿"
        case .night: return "夜间"
        case .system: return "跟随系统"
        }
    }
}

enum PageTurnMode: String, CaseIterable {
    case curl, slide, scroll, none
    var label: String {
        switch self {
        case .curl: return "仿真"
        case .slide: return "平移"
        case .scroll: return "上下滚动"
        case .none: return "无动画"
        }
    }
}

enum AppearanceOption: String, CaseIterable {
    case system, light, dark
    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

enum BackgroundStyleOption: String, CaseIterable {
    case ambient, pure, deep
    var label: String {
        switch self {
        case .ambient: return "氛围渐变"
        case .pure: return "纯净"
        case .deep: return "深邃"
        }
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    @AppStorage("appearance") var appearance: String = "system"
    @AppStorage("backgroundStyle") var backgroundStyleRaw: String = BackgroundStyleOption.ambient.rawValue
    @AppStorage("shelfGrid") var shelfGrid: Bool = true
    @AppStorage("hapticFeedbackEnabled") var hapticsEnabled: Bool = true
    // Reader
    @AppStorage("readerFontSize") var readerFontSize: Double = 19
    @AppStorage("readerLineSpacing") var readerLineSpacing: Double = 1.55
    @AppStorage("readerMargin") var readerMargin: Double = 24
    @AppStorage("readerTheme") var readerThemeRaw: String = ReaderThemeOption.paper.rawValue
    @AppStorage("readerFontName") var readerFontName: String = ""
    @AppStorage("pageTurnMode") var pageTurnRaw: String = PageTurnMode.curl.rawValue
    @AppStorage("keepAwake") var keepAwake: Bool = true
    @AppStorage("readerBrightness") var readerBrightness: Double = -1  // -1 = system

    var appearanceOption: AppearanceOption {
        get { AppearanceOption(rawValue: appearance) ?? .system }
        set { appearance = newValue.rawValue }
    }
    var backgroundStyle: BackgroundStyleOption {
        get { BackgroundStyleOption(rawValue: backgroundStyleRaw) ?? .ambient }
        set { backgroundStyleRaw = newValue.rawValue }
    }
    var readerTheme: ReaderThemeOption {
        get { ReaderThemeOption(rawValue: readerThemeRaw) ?? .paper }
        set { readerThemeRaw = newValue.rawValue }
    }
    var pageTurnMode: PageTurnMode {
        get { PageTurnMode(rawValue: pageTurnRaw) ?? .curl }
        set { pageTurnRaw = newValue.rawValue }
    }
    var colorScheme: ColorScheme? {
        switch appearance {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}

/// Local reading progress (per book), independent of official progress.
enum LocalProgress {
    private static let key = "duyue-local-progress"

    struct Entry: Codable {
        var chapterUid: Int
        var chapterIdx: Int
        var page: Int
        var percent: Double
        var updatedAt: Double
    }

    static func load() -> [String: Entry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let dict = try? JSONDecoder().decode([String: Entry].self, from: data)
        else { return [:] }
        return dict
    }

    static func entry(bookId: String) -> Entry? { load()[bookId] }

    static func save(bookId: String, entry: Entry) {
        var dict = load()
        dict[bookId] = entry
        if let data = try? JSONEncoder().encode(dict) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// Custom font import + registration.
@MainActor
final class FontStore: ObservableObject {
    @Published var importedFonts: [ImportedFont] = []

    struct ImportedFont: Identifiable, Hashable {
        var fileName: String
        var familyName: String
        var id: String { fileName }
    }

    nonisolated static var fontsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Fonts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() { reload() }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: Self.fontsDirectory, includingPropertiesForKeys: nil)) ?? []
        importedFonts = files
            .filter { ["ttf", "otf", "ttc"].contains($0.pathExtension.lowercased()) }
            .compactMap { url in
                register(url: url)
                guard let family = Self.familyName(of: url) else { return nil }
                return ImportedFont(fileName: url.lastPathComponent, familyName: family)
            }
            .sorted { $0.familyName < $1.familyName }
    }

    @discardableResult
    func importFont(from source: URL) throws -> ImportedFont {
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        let dest = Self.fontsDirectory.appendingPathComponent(source.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: source, to: dest)
        register(url: dest)
        guard let family = Self.familyName(of: dest) else {
            try? FileManager.default.removeItem(at: dest)
            throw NSError(domain: "DuYue.Font", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "无法识别这个字体文件"])
        }
        reload()
        return ImportedFont(fileName: dest.lastPathComponent, familyName: family)
    }

    func delete(_ font: ImportedFont) {
        let url = Self.fontsDirectory.appendingPathComponent(font.fileName)
        CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil)
        try? FileManager.default.removeItem(at: url)
        reload()
    }

    private func register(url: URL) {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }

    nonisolated static func familyName(of url: URL) -> String? {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL)
                as? [CTFontDescriptor], let first = descriptors.first else { return nil }
        return CTFontDescriptorCopyAttribute(first, kCTFontFamilyNameAttribute) as? String
    }

    /// Built-in choices: (display name, UIFont family name; "" = system)
    nonisolated static let builtinFonts: [(name: String, family: String)] = [
        ("系统默认", ""),
        ("苹方", "PingFang SC"),
        ("宋体-简", "Songti SC"),
        ("楷体-简", "Kaiti SC"),
        ("圆体-简", "Yuanti SC")
    ]

    /// UIFont creation is thread-safe; nonisolated so Paginator can call it sync.
    nonisolated static func uiFont(family: String, size: CGFloat, bold: Bool = false) -> UIFont {
        if family.isEmpty {
            return bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)
        }
        if let font = UIFont(name: family, size: size) {
            if bold, let descriptor = font.fontDescriptor.withSymbolicTraits(.traitBold) {
                return UIFont(descriptor: descriptor, size: size)
            }
            return font
        }
        // Family name may need a specific face; pick first member.
        if let member = UIFont.fontNames(forFamilyName: family).first,
           let font = UIFont(name: member, size: size) {
            return font
        }
        return bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)
    }
}
