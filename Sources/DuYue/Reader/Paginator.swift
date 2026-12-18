import SwiftUI
import UIKit
import CoreText

struct ReaderPalette {
    var background: Color
    var text: Color
    var secondary: Color
    var isDark: Bool

    static func palette(for theme: ReaderThemeOption, systemDark: Bool) -> ReaderPalette {
        switch theme {
        case .paper:
            return ReaderPalette(background: Color(red: 0.98, green: 0.965, blue: 0.93),
                                 text: Color(red: 0.16, green: 0.15, blue: 0.13),
                                 secondary: Color(red: 0.55, green: 0.52, blue: 0.47),
                                 isDark: false)
        case .parchment:
            return ReaderPalette(background: Color(red: 0.945, green: 0.885, blue: 0.76),
                                 text: Color(red: 0.25, green: 0.19, blue: 0.12),
                                 secondary: Color(red: 0.58, green: 0.50, blue: 0.38),
                                 isDark: false)
        case .green:
            return ReaderPalette(background: Color(red: 0.87, green: 0.93, blue: 0.85),
                                 text: Color(red: 0.14, green: 0.20, blue: 0.14),
                                 secondary: Color(red: 0.42, green: 0.52, blue: 0.42),
                                 isDark: false)
        case .night:
            return ReaderPalette(background: Color(red: 0.07, green: 0.07, blue: 0.075),
                                 text: Color(red: 0.82, green: 0.82, blue: 0.80),
                                 secondary: Color(red: 0.50, green: 0.50, blue: 0.50),
                                 isDark: true)
        case .system:
            return systemDark
                ? palette(for: .night, systemDark: true)
                : palette(for: .paper, systemDark: false)
        }
    }
}

struct ReaderStyleConfig: Equatable {
    var fontFamily: String
    var fontSize: CGFloat
    var lineSpacingMultiple: CGFloat
    var margin: CGFloat
}

/// Builds an attributed string for a chapter and paginates it with
/// CoreText so page-curl rendering matches measurement exactly.
enum Paginator {
    static func attributedString(blocks: [ChapterBlock],
                                 chapterTitle: String,
                                 style: ReaderStyleConfig,
                                 palette: ReaderPalette,
                                 pageWidth: CGFloat) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let textColor = UIColor(palette.text)
        let secondaryColor = UIColor(palette.secondary)

        func paragraphStyle(indent: Bool, spacingAfter: CGFloat,
                            alignment: NSTextAlignment = .justified) -> NSMutableParagraphStyle {
            let p = NSMutableParagraphStyle()
            p.lineHeightMultiple = style.lineSpacingMultiple
            p.paragraphSpacing = spacingAfter
            p.alignment = alignment
            if indent {
                p.firstLineHeadIndent = style.fontSize * 2
            }
            return p
        }

        // Chapter title
        let titleFont = FontStore.uiFont(family: style.fontFamily,
                                         size: style.fontSize * 1.35, bold: true)
        result.append(NSAttributedString(string: chapterTitle + "\n\n", attributes: [
            .font: titleFont,
            .foregroundColor: textColor,
            .paragraphStyle: paragraphStyle(indent: false, spacingAfter: style.fontSize)
        ]))

        let bodyFont = FontStore.uiFont(family: style.fontFamily, size: style.fontSize)
        let headingFont = FontStore.uiFont(family: style.fontFamily,
                                           size: style.fontSize * 1.15, bold: true)

        for block in blocks {
            switch block {
            case .heading(let text):
                result.append(NSAttributedString(string: text + "\n", attributes: [
                    .font: headingFont,
                    .foregroundColor: textColor,
                    .paragraphStyle: paragraphStyle(indent: false,
                                                    spacingAfter: style.fontSize * 0.8)
                ]))
            case .paragraph(let text):
                result.append(NSAttributedString(string: text + "\n", attributes: [
                    .font: bodyFont,
                    .foregroundColor: textColor,
                    .paragraphStyle: paragraphStyle(indent: true,
                                                    spacingAfter: style.fontSize * 0.55)
                ]))
            case .quote(let text):
                result.append(NSAttributedString(string: text + "\n", attributes: [
                    .font: bodyFont,
                    .foregroundColor: secondaryColor,
                    .paragraphStyle: paragraphStyle(indent: true,
                                                    spacingAfter: style.fontSize * 0.55)
                ]))
            case .divider:
                result.append(NSAttributedString(string: "· · ·\n", attributes: [
                    .font: bodyFont,
                    .foregroundColor: secondaryColor,
                    .paragraphStyle: paragraphStyle(indent: false,
                                                    spacingAfter: style.fontSize * 0.8,
                                                    alignment: .center)
                ]))
            case .image(let url):
                let attachment = ImageAttachment(url: url, pageWidth: pageWidth)
                let attr = NSMutableAttributedString(attachment: attachment)
                attr.addAttributes([
                    .font: bodyFont,
                    .paragraphStyle: paragraphStyle(indent: false,
                                                    spacingAfter: style.fontSize * 0.8,
                                                    alignment: .center)
                ], range: NSRange(location: 0, length: attr.length))
                result.append(attr)
                result.append(NSAttributedString(string: "\n", attributes: [
                    .font: bodyFont,
                    .paragraphStyle: paragraphStyle(indent: false,
                                                    spacingAfter: style.fontSize * 0.4)
                ]))
            }
        }
        return result
    }

    /// Split into page ranges fitting `pageSize`.
    static func paginate(_ attributed: NSAttributedString,
                         pageSize: CGSize) -> [NSRange] {
        guard attributed.length > 0, pageSize.width > 10, pageSize.height > 10 else {
            return [NSRange(location: 0, length: attributed.length)]
        }
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        var ranges: [NSRange] = []
        var location = 0
        let path = CGPath(rect: CGRect(origin: .zero, size: pageSize), transform: nil)
        while location < attributed.length {
            let frame = CTFramesetterCreateFrame(
                framesetter,
                CFRange(location: location, length: 0),
                path, nil)
            let visible = CTFrameGetVisibleStringRange(frame)
            if visible.length == 0 {
                // Single oversized element (huge image): force one char.
                ranges.append(NSRange(location: location, length: 1))
                location += 1
            } else {
                ranges.append(NSRange(location: visible.location,
                                      length: visible.length))
                location = visible.location + visible.length
            }
            if ranges.count > 2000 { break }
        }
        return ranges.isEmpty ? [NSRange(location: 0, length: 0)] : ranges
    }
}

/// NSTextAttachment that loads its image async and reports a size
/// fitting the page width (aspect preserved, height capped).
final class ImageAttachment: NSTextAttachment {
    let url: URL
    let pageWidth: CGFloat
    private var loadedSize: CGSize?

    init(url: URL, pageWidth: CGFloat) {
        self.url = url
        self.pageWidth = pageWidth
        super.init(data: nil, ofType: nil)
        Task { [weak self] in
            if let image = await ImageCache.shared.image(for: url, maxPixel: 1200) {
                await MainActor.run {
                    self?.image = image
                    self?.loadedSize = image.size
                }
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func attachmentBounds(for textContainer: NSTextContainer?,
                                   proposedLineFragment lineFrag: CGRect,
                                   glyphPosition position: CGPoint,
                                   characterIndex charIndex: Int) -> CGRect {
        let maxWidth = min(pageWidth, lineFrag.width > 0 ? lineFrag.width : pageWidth)
        if let size = loadedSize ?? image?.size, size.width > 0 {
            let scale = min(maxWidth / size.width, 1)
            var height = size.height * scale
            height = min(height, 520)
            let width = min(size.width * scale, maxWidth)
            return CGRect(x: 0, y: 0, width: width, height: height)
        }
        // Placeholder box until the image arrives.
        return CGRect(x: 0, y: 0, width: maxWidth * 0.8, height: maxWidth * 0.5)
    }
}

/// UIView that draws one page's CTFrame exactly as paginated.
final class PageDrawView: UIView {
    var attributed: NSAttributedString?
    var range: NSRange = NSRange(location: 0, length: 0)
    var backgroundUIColor: UIColor = .white {
        didSet { backgroundColor = backgroundUIColor; setNeedsDisplay() }
    }

    override func draw(_ rect: CGRect) {
        guard let attributed, range.length > 0,
              let context = UIGraphicsGetCurrentContext() else { return }
        backgroundUIColor.setFill()
        context.fill(rect)
        context.saveGState()
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        let path = CGPath(rect: bounds, transform: nil)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let frame = CTFramesetterCreateFrame(
            framesetter,
            CFRange(location: range.location, length: range.length),
            path, nil)
        CTFrameDraw(frame, context)
        context.restoreGState()
    }
}

struct PageContentView: UIViewRepresentable {
    let attributed: NSAttributedString
    let range: NSRange
    let background: Color

    func makeUIView(context: Context) -> PageDrawView {
        let view = PageDrawView()
        view.isOpaque = true
        return view
    }

    func updateUIView(_ view: PageDrawView, context: Context) {
        view.attributed = attributed
        view.range = range
        view.backgroundUIColor = UIColor(background)
        view.setNeedsDisplay()
    }
}
