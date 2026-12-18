import SwiftUI
import UIKit
import ImageIO

// MARK: - Theme (warm paper beige, like reference screenshots)

enum Theme {
    static var groupedBackground: Color { Color(uiColor: .systemGroupedBackground) }
    static var cardBackground: Color { Color(uiColor: .secondarySystemGroupedBackground) }
    static var insetBackground: Color { Color(uiColor: .tertiarySystemGroupedBackground) }
    /// Warm beige page background (light) / deep warm charcoal (dark).
    static var paperBackground: Color {
        Color(UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: 0.09, green: 0.085, blue: 0.075, alpha: 1)
                : UIColor(red: 0.965, green: 0.945, blue: 0.905, alpha: 1)
        })
    }
}

@MainActor
final class ThemeStore: ObservableObject {
    nonisolated static let storageKey = "themeColorHex"
    nonisolated static let defaultHex = "0FA968"   // 读阅青绿

    @Published var themeColorHex: String {
        didSet { UserDefaults.standard.set(themeColorHex, forKey: Self.storageKey) }
    }

    init() {
        themeColorHex = UserDefaults.standard.string(forKey: Self.storageKey) ?? Self.defaultHex
    }

    var accent: Color { Color(hex: themeColorHex) ?? Color(hex: Self.defaultHex)! }
    var accentDeep: Color { accent.darkened(by: 0.16) }
    var accentGradient: LinearGradient {
        LinearGradient(colors: [accent, accentDeep],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    struct Preset: Identifiable, Sendable {
        let name: String
        let hex: String
        var id: String { hex }
        var color: Color { Color(hex: hex)! }
    }

    nonisolated static let presets: [Preset] = [
        Preset(name: "读阅青绿", hex: "0FA968"),
        Preset(name: "微信绿", hex: "07C160"),
        Preset(name: "天空蓝", hex: "007AFF"),
        Preset(name: "靛蓝", hex: "5856D6"),
        Preset(name: "葡萄紫", hex: "AF52DE"),
        Preset(name: "玫粉", hex: "FF2D55"),
        Preset(name: "活力红", hex: "FF3B30"),
        Preset(name: "虎扑橙", hex: "FF6B00"),
        Preset(name: "琥珀", hex: "F5A623"),
        Preset(name: "墨色", hex: "3A3A3C")
    ]

    var accentHex: String { themeColorHex }
    func setAccent(hex: String) { themeColorHex = hex }

    var currentPresetName: String? {
        Self.presets.first { $0.hex.caseInsensitiveCompare(themeColorHex) == .orderedSame }?.name
    }
}

extension Color {
    init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt64(text, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }

    var hexString: String {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X",
                      Int((r * 255).rounded()),
                      Int((g * 255).rounded()),
                      Int((b * 255).rounded()))
    }

    func darkened(by amount: CGFloat) -> Color {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return self }
        let factor = max(0, 1 - amount)
        return Color(red: Double(r * factor),
                     green: Double(g * factor),
                     blue: Double(b * factor))
    }

    func mixed(with other: Color, amount: CGFloat) -> Color {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        guard UIColor(self).getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
              UIColor(other).getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        else { return self }
        let t = min(max(amount, 0), 1)
        return Color(red: Double(r1 + (r2 - r1) * t),
                     green: Double(g1 + (g2 - g1) * t),
                     blue: Double(b1 + (b2 - b1) * t))
    }
}

// MARK: - Ambient background (warm paper + theme glow)

struct AmbientBackgroundView: View {
    @EnvironmentObject private var theme: ThemeStore
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }
    private var style: BackgroundStyleOption { settings.backgroundStyle }

    private var baseColors: [Color] {
        switch (style, isDark) {
        case (.deep, true):
            return [Color(red: 0.10, green: 0.09, blue: 0.075),
                    Color(red: 0.06, green: 0.055, blue: 0.045),
                    Color(red: 0.03, green: 0.028, blue: 0.024)]
        case (_, true):
            return [Color(red: 0.13, green: 0.12, blue: 0.10),
                    Color(red: 0.09, green: 0.085, blue: 0.07),
                    Color(red: 0.055, green: 0.05, blue: 0.042)]
        case (.deep, false):
            return [Color(red: 0.96, green: 0.935, blue: 0.885),
                    Color(red: 0.94, green: 0.91, blue: 0.85),
                    Color(red: 0.90, green: 0.865, blue: 0.79)]
        case (_, false):
            return [Color(red: 0.975, green: 0.955, blue: 0.92),
                    Color(red: 0.96, green: 0.94, blue: 0.90),
                    Color(red: 0.935, green: 0.905, blue: 0.855)]
        }
    }

    private var glowAmount: CGFloat {
        switch (style, isDark) {
        case (.deep, true): return 0.34
        case (_, true): return 0.26
        case (.deep, false): return 0.20
        case (_, false): return 0.13
        }
    }

    var body: some View {
        Group {
            if style == .pure {
                Theme.paperBackground
            } else if #available(iOS 18.0, *) {
                meshBackground
            } else {
                layeredBackground
            }
        }
        .ignoresSafeArea()
        .animation(Motion.elegant, value: theme.themeColorHex)
        .animation(Motion.elegant, value: settings.backgroundStyleRaw)
    }

    @available(iOS 18.0, *)
    private var meshBackground: some View {
        let top = baseColors[0]
        let mid = baseColors[1]
        let bottom = baseColors[2]
        let glowTop = top.mixed(with: theme.accent, amount: glowAmount)
        let glowCorner = top.mixed(with: theme.accent, amount: glowAmount * 0.55)
        let glowBottom = bottom.mixed(with: theme.accentDeep, amount: glowAmount * 0.4)
        return MeshGradient(
            width: 3, height: 3,
            points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.45], [0.5, 0.45], [1, 0.45],
                [0, 1], [0.5, 1], [1, 1]
            ],
            colors: [
                glowCorner, glowTop, glowCorner,
                mid, mid.mixed(with: theme.accent, amount: glowAmount * 0.22), mid,
                bottom, glowBottom, bottom
            ]
        )
    }

    private var layeredBackground: some View {
        ZStack {
            LinearGradient(colors: baseColors, startPoint: .top, endPoint: .bottom)
            RadialGradient(
                colors: [theme.accent.opacity(isDark ? 0.24 : 0.12), Color.clear],
                center: UnitPoint(x: 0.5, y: -0.05),
                startRadius: 0, endRadius: 480)
            RadialGradient(
                colors: [theme.accentDeep.opacity(isDark ? 0.13 : 0.07), Color.clear],
                center: UnitPoint(x: 1.05, y: 1.05),
                startRadius: 0, endRadius: 420)
        }
    }
}

// MARK: - Motion

enum Motion {
    static let springy = Animation.spring(response: 0.35, dampingFraction: 0.68)
    static let elegant = Animation.spring(response: 0.45, dampingFraction: 0.85)
    static let snappy = Animation.spring(response: 0.28, dampingFraction: 0.82)
    static let fade = Animation.easeOut(duration: 0.3)
}

struct SpringyCardButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.97
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(configuration.isPressed ? 0.94 : 1)
            .animation(reduceMotion ? Motion.fade : Motion.springy,
                       value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == SpringyCardButtonStyle {
    static var springyCard: SpringyCardButtonStyle { SpringyCardButtonStyle() }
    static func springyCard(scale: CGFloat) -> SpringyCardButtonStyle {
        SpringyCardButtonStyle(pressedScale: scale)
    }
}

final class EntranceRegistry {
    static let shared = EntranceRegistry()
    private var seen: Set<String> = []
    private let lock = NSLock()

    func hasSeen(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return seen.contains(id)
    }

    func claim(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if seen.count > 2000 { seen.removeAll() }
        return seen.insert(id).inserted
    }
}

private struct StaggeredEntranceModifier: ViewModifier {
    let id: String
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Bool
    @State private var decided = false

    init(id: String, index: Int) {
        self.id = id
        self.index = index
        _shown = State(initialValue: EntranceRegistry.shared.hasSeen(id))
    }

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 14)
            .scaleEffect(shown || reduceMotion ? 1 : 0.985)
            .onAppear {
                guard !decided else { return }
                decided = true
                if reduceMotion || index >= 12 || !EntranceRegistry.shared.claim(id) {
                    shown = true
                } else {
                    let delay = Double(min(index, 10)) * 0.035
                    withAnimation(Motion.elegant.delay(delay)) { shown = true }
                }
            }
    }
}

private struct FadeInModifier: ViewModifier {
    var duration: Double = 0.3
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .onAppear {
                if reduceMotion {
                    shown = true
                } else {
                    withAnimation(.easeOut(duration: duration)) { shown = true }
                }
            }
    }
}

extension View {
    func staggeredEntrance(id: String, index: Int) -> some View {
        modifier(StaggeredEntranceModifier(id: id, index: index))
    }

    func staggeredEntrance(index: Int) -> some View {
        modifier(StaggeredEntranceModifier(id: "entrance-\(index)", index: index))
    }

    func fadeInOnAppear(duration: Double = 0.3) -> some View {
        modifier(FadeInModifier(duration: duration))
    }
}

// MARK: - Liquid Glass (background layers only; never wrap buttons
// in GlassEffectContainer — that swallows taps on iOS 26)

private struct LiquidGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color? = nil
    var interactive: Bool = false

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(glass, in: shape)
        } else {
            content
                .background {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        if let tint { shape.fill(tint) }
                    }
                }
                .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.05), radius: 4, x: 0, y: 1)
        }
    }

    @available(iOS 26.0, *)
    private var glass: Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}

extension View {
    func liquidGlass<S: InsettableShape>(in shape: S,
                                         tint: Color? = nil,
                                         interactive: Bool = false) -> some View {
        modifier(LiquidGlassModifier(shape: shape, tint: tint, interactive: interactive))
    }

    func liquidGlassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        liquidGlass(in: Capsule(), tint: tint, interactive: interactive)
    }

    func flatTintCapsule(tint: Color) -> some View {
        flatTint(in: Capsule(), tint: tint)
    }

    func flatTint<S: InsettableShape>(in shape: S, tint: Color) -> some View {
        self
            .background {
                ZStack {
                    shape.fill(tint)
                    shape.fill(LinearGradient(
                        colors: [Color.white.opacity(0.38), Color.clear],
                        startPoint: .top, endPoint: .center))
                }
            }
            .overlay(shape.strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(0.55),
                             Color.primary.opacity(0.07)],
                    startPoint: .top, endPoint: .bottom),
                lineWidth: 1))
    }

    @ViewBuilder
    func prominentActionButtonStyle() -> some View {
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }
}

// MARK: - Cards

extension View {
    func cardStyle(padding: CGFloat = 0, cornerRadius: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.cardBackground,
                        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.55),
                                     Color.primary.opacity(0.05),
                                     Color.primary.opacity(0.09)],
                            startPoint: .top, endPoint: .bottom),
                        lineWidth: 1)
            )
    }

    func cardRow(top: CGFloat = 5, bottom: CGFloat = 5) -> some View {
        self
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: top, leading: 16, bottom: bottom, trailing: 16))
    }

    func groupedList() -> some View {
        self
            .background(Theme.cardBackground.opacity(0.88),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct PremiumCardModifier: ViewModifier {
    @EnvironmentObject private var theme: ThemeStore
    @Environment(\.colorScheme) private var colorScheme
    var padding: CGFloat = 0
    var cornerRadius: CGFloat = 20
    var highlighted: Bool = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }
    private var isDark: Bool { colorScheme == .dark }

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    shape.fill(Theme.cardBackground.opacity(isDark ? 0.78 : 0.82))
                    shape.fill(LinearGradient(
                        colors: [Color.white.opacity(isDark ? 0.10 : 0.50),
                                 Color.clear],
                        startPoint: .top, endPoint: .center))
                    shape.fill(RadialGradient(
                        colors: [theme.accent.opacity(isDark ? 0.18 : 0.11),
                                 Color.clear],
                        center: UnitPoint(x: 0.08, y: 0),
                        startRadius: 0, endRadius: 240))
                    if highlighted {
                        shape.fill(theme.accent.opacity(isDark ? 0.09 : 0.055))
                    }
                }
            }
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(isDark ? 0.30 : 0.75),
                                 Color.primary.opacity(0.05),
                                 Color.primary.opacity(0.10)],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(isDark ? 0.32 : 0.07),
                    radius: 12, x: 0, y: 4)
    }
}

extension View {
    func premiumCardStyle(padding: CGFloat = 0,
                          cornerRadius: CGFloat = 20,
                          highlighted: Bool = false) -> some View {
        modifier(PremiumCardModifier(padding: padding,
                                     cornerRadius: cornerRadius,
                                     highlighted: highlighted))
    }
}

// MARK: - Haptics

enum Haptics {
    static let storageKey = "hapticFeedbackEnabled"
}

private struct HapticFeedbackModifier<Trigger: Equatable>: ViewModifier {
    @AppStorage(Haptics.storageKey) private var enabled = true
    let feedback: SensoryFeedback
    let trigger: Trigger

    func body(content: Content) -> some View {
        content.sensoryFeedback(feedback, trigger: trigger) { _, _ in enabled }
    }
}

extension View {
    func haptic<Trigger: Equatable>(_ feedback: SensoryFeedback,
                                     trigger: Trigger) -> some View {
        modifier(HapticFeedbackModifier(feedback: feedback, trigger: trigger))
    }
}

// MARK: - Images (downsampled decode + cache)

final class ImageCache {
    static let shared = ImageCache()
    private let cache = NSCache<NSString, UIImage>()

    func image(for url: URL, maxPixel: CGFloat) async -> UIImage? {
        let key = "\(url.absoluteString)|\(Int(maxPixel))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return UIImage(data: data) }
        let image = UIImage(cgImage: cg)
        cache.setObject(image, forKey: key)
        return image
    }
}

struct RemoteImage: View {
    let url: URL?
    var maxPixel: CGFloat = 400

    init(url: URL?, maxPixel: CGFloat = 400) {
        self.url = url
        self.maxPixel = maxPixel
    }

    init(urlString: String, maxPixel: CGFloat = 400) {
        self.url = urlString.isEmpty ? nil : URL(string: urlString)
        self.maxPixel = maxPixel
    }
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .fadeInOnAppear(duration: 0.25)
            } else {
                Theme.insetBackground
                    .overlay {
                        Image(systemName: "book.closed")
                            .foregroundStyle(.tertiary)
                    }
            }
        }
        .task(id: url) {
            guard let url else { return }
            image = await ImageCache.shared.image(for: url, maxPixel: maxPixel)
        }
    }
}

/// Book cover with rounded corners, hairline, soft shadow and the
/// thin progress bar overlaid at the bottom edge (reference UI).
struct BookCoverView: View {
    let book: Book
    var progress: Int? = nil
    var finished: Bool = false
    var cornerRadius: CGFloat = 8
    var fixedWidth: CGFloat? = nil

    init(book: Book, progress: Int? = nil, finished: Bool = false,
         cornerRadius: CGFloat = 8) {
        self.book = book
        self.progress = progress
        self.finished = finished
        self.cornerRadius = cornerRadius
    }

    init(urlString: String, width: CGFloat, progress: Int = 0) {
        self.book = Book(bookId: urlString, title: "", author: "",
                         cover: urlString)
        self.progress = progress > 0 ? progress : nil
        self.fixedWidth = width
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                RemoteImage(url: book.coverURL, maxPixel: 360)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                if let progress, progress > 0, !finished {
                    Capsule()
                        .fill(Color.white.opacity(0.85))
                        .frame(width: geo.size.width * CGFloat(min(progress, 100)) / 100,
                               height: 3)
                }
            }
        }
        .frame(width: fixedWidth)
        .aspectRatio(0.72, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 6, x: 0, y: 3)
    }
}

// MARK: - Shared bits

struct CardSectionHeader: View {
    @EnvironmentObject private var theme: ThemeStore
    let title: String
    var systemImage: String? = nil
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(theme.accent)
                    .frame(width: 28, height: 28)
                    .flatTint(in: RoundedRectangle(cornerRadius: 9, style: .continuous),
                              tint: theme.accent.opacity(0.15))
            }
            Text(title)
                .font(.headline)
                .tracking(0.2)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct StateView: View {
    let systemImage: String
    let title: String
    var message: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.headline)
            if let message {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .prominentActionButtonStyle()
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, 32)
    }
}

struct RatingBadge: View {
    @EnvironmentObject private var theme: ThemeStore
    let book: Book

    init(book: Book) { self.book = book }

    init(rating: Double) {
        var b = Book(bookId: "", title: "", author: "", cover: "")
        b.rating = rating
        self.book = b
    }

    var body: some View {
        if let rating = book.ratingText {
            HStack(spacing: 3) {
                Image(systemName: "star.fill")
                    .font(.caption2)
                Text(rating)
                    .font(.caption.weight(.semibold))
                if let title = book.ratingTitle {
                    Text(title)
                        .font(.caption2)
                }
            }
            .foregroundStyle(theme.accent)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .flatTintCapsule(tint: theme.accent.opacity(0.14))
        }
    }
}
