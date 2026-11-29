import SwiftUI
import UIKit

/// A font of the book, described so both SwiftUI text (reading) and UIKit text (editing) can draw it the same way.
struct BookFont {
    var style: Font.TextStyle
    var weight: Font.Weight = .regular
    var monospacedDigit = false

    static let body = BookFont(style: .body)
}

/// Which of the book's colours a string uses.
enum BookInk {
    case ink, secondary, accent

    func color(_ palette: Theme.Textbook.Palette) -> Color {
        switch self {
        case .ink: palette.ink
        case .secondary: palette.inkSecondary
        case .accent: palette.accent
        }
    }
}

extension Theme.Textbook.Palette {
    func font(_ spec: BookFont) -> Font {
        let base = font(spec.style, weight: spec.weight)
        return spec.monospacedDigit ? base.monospacedDigit() : base
    }

    /// The same font as `font(_:)` for a UIKit text view, at the reader's text size.
    func uiFont(_ spec: BookFont, category: UIContentSizeCategory) -> UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        let base = UIFont.preferredFont(forTextStyle: Self.uiStyle(spec.style), compatibleWith: traits)
        var descriptor = base.fontDescriptor
        if let designed = descriptor.withDesign(Self.uiDesign(design)) { descriptor = designed }
        descriptor = descriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: Self.uiWeight(spec.weight)]])
        return UIFont(descriptor: descriptor, size: base.pointSize)
    }

    private static func uiStyle(_ style: Font.TextStyle) -> UIFont.TextStyle {
        switch style {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .body: .body
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        @unknown default: .body
        }
    }

    private static func uiDesign(_ design: Font.Design) -> UIFontDescriptor.SystemDesign {
        switch design {
        case .serif: .serif
        case .rounded: .rounded
        case .monospaced: .monospaced
        default: .default
        }
    }

    private static func uiWeight(_ weight: Font.Weight) -> UIFont.Weight {
        switch weight {
        case .ultraLight: .ultraLight
        case .thin: .thin
        case .light: .light
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        default: .regular
        }
    }
}

extension UIContentSizeCategory {
    /// The UIKit size category for a SwiftUI Dynamic Type size (the reader moves the size by its own step).
    init(_ size: DynamicTypeSize) {
        switch size {
        case .xSmall: self = .extraSmall
        case .small: self = .small
        case .medium: self = .medium
        case .large: self = .large
        case .xLarge: self = .extraLarge
        case .xxLarge: self = .extraExtraLarge
        case .xxxLarge: self = .extraExtraExtraLarge
        case .accessibility1: self = .accessibilityMedium
        case .accessibility2: self = .accessibilityLarge
        case .accessibility3: self = .accessibilityExtraLarge
        case .accessibility4: self = .accessibilityExtraExtraLarge
        case .accessibility5: self = .accessibilityExtraExtraExtraLarge
        @unknown default: self = .large
        }
    }
}

/// What the text view needs to draw one string the way the page does.
struct RichTextStyle {
    var font: UIFont
    var color: UIColor
    var accent: UIColor
    var lineSpacing: CGFloat = 6

    /// Changes whenever the text would have to be drawn differently (size, colour, font).
    var signature: String { "\(font.fontName)-\(font.pointSize)-\(color.hashValue)-\(accent.hashValue)" }
}

/// Turns lesson text with its light markup (`**bold**`, `{{term|id}}`, `[[recall|e]]`) into styled text a person can
/// edit like any note, and back. The markup never shows while editing: bold is bold, a term is underlined, a recall
/// target is highlighted. Typing next to a styled word continues the style, like in Notes.
enum RichTextCodec {
    static let styleKey = NSAttributedString.Key("palabra.inline")

    /// The value of `styleKey`: "b" (bold), "t:<term id>" or "r:<level tag>". No value is plain text.
    static let bold = "b"
    static func recall(_ level: RecallLevel) -> String { "r:\(level.tag)" }

    // MARK: Styles

    static func attributes(_ value: String?, style: RichTextStyle) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = style.lineSpacing
        var out: [NSAttributedString.Key: Any] = [
            .font: style.font,
            .foregroundColor: style.color,
            .paragraphStyle: paragraph
        ]
        guard let value else { return out }
        out[styleKey] = value
        if value == bold {
            out[.font] = boldVariant(style.font)
        } else if value.hasPrefix("t:") {
            out[.underlineStyle] = NSUnderlineStyle.single.rawValue
            out[.foregroundColor] = style.accent
        } else if value.hasPrefix("r:") {
            out[.backgroundColor] = style.accent.withAlphaComponent(0.18)
        }
        return out
    }

    static func boldVariant(_ font: UIFont) -> UIFont {
        guard let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitBold)) else { return font }
        return UIFont(descriptor: descriptor, size: font.pointSize)
    }

    // MARK: Markup -> styled text

    static func attributed(_ source: String, style: RichTextStyle, markup: Bool = true) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        guard markup else {
            result.append(NSAttributedString(string: source, attributes: attributes(nil, style: style)))
            return result
        }
        for segment in InlineMarkup.parse(source) {
            switch segment {
            case .text(let text):
                result.append(NSAttributedString(string: text, attributes: attributes(nil, style: style)))
            case .bold(let text):
                result.append(NSAttributedString(string: text, attributes: attributes(bold, style: style)))
            case .term(let text, let id):
                result.append(NSAttributedString(string: text, attributes: attributes("t:\(id)", style: style)))
            case .recall(let text, let level, _):
                result.append(NSAttributedString(string: text, attributes: attributes(recall(level), style: style)))
            }
        }
        return result
    }

    // MARK: Styled text -> markup

    static func source(from text: NSAttributedString, markup: Bool = true) -> String {
        guard markup else { return text.string }
        let full = NSRange(location: 0, length: text.length)
        var out = ""
        text.enumerateAttribute(styleKey, in: full, options: []) { value, range, _ in
            let piece = (text.string as NSString).substring(with: range)
            guard !piece.isEmpty else { return }
            guard let value = value as? String else {
                out += piece
                return
            }
            if value == bold {
                out += "**\(piece)**"
            } else if value.hasPrefix("t:") {
                out += "{{\(piece)|\(value.dropFirst(2))}}"
            } else if value.hasPrefix("r:") {
                out += "[[\(piece)|\(value.dropFirst(2))]]"
            } else {
                out += piece
            }
        }
        return out
    }

    // MARK: Restyling a range

    /// Gives `range` a style (nil = plain). Replaces every attribute in the range, which is only ever these.
    static func setStyle(_ value: String?, on text: NSMutableAttributedString, range: NSRange, style: RichTextStyle) {
        guard range.length > 0 else { return }
        text.setAttributes(attributes(value, style: style), range: range)
    }

    /// True when every character of `range` has exactly this style.
    static func isEntirely(_ value: String, in text: NSAttributedString, range: NSRange) -> Bool {
        guard range.length > 0 else { return false }
        var all = true
        text.enumerateAttribute(styleKey, in: range, options: []) { found, _, stop in
            if (found as? String) != value {
                all = false
                stop.pointee = true
            }
        }
        return all
    }
}
