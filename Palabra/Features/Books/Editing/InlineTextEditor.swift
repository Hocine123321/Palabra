import SwiftUI
import UIKit

/// One string of the page, edited where it is drawn: a text view that looks exactly like the reading text, grows with
/// what is typed, and has a small bar above the keyboard (text style, bold, hide-when-recalling, done).
struct InlineTextEditor: UIViewRepresentable {
    let session: PageEditSession
    let key: FieldKey
    let font: BookFont
    let ink: BookInk
    var placeholder = ""

    @Environment(\.bookPalette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.locale) var locale

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.inputAccessoryView = context.coordinator.accessory
        view.accessibilityIdentifier = "edit.\(key.field.slot)"
        view.addSubview(context.coordinator.placeholderLabel)
        context.coordinator.textView = view
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        view.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        view.semanticContentAttribute = layoutDirection == .rightToLeft ? .forceRightToLeft : .forceLeftToRight

        let style = makeStyle()
        coordinator.style = style
        let markup = !key.field.isPlain
        let source = session.text(key)
        if coordinator.appliedSignature != style.signature || RichTextCodec.source(from: view.attributedText, markup: markup) != source {
            let selection = view.selectedRange
            view.attributedText = RichTextCodec.attributed(source, style: style, markup: markup)
            let length = view.attributedText.length
            view.selectedRange = NSRange(location: min(selection.location, length), length: 0)
            coordinator.appliedSignature = style.signature
        }
        if view.attributedText.length == 0 { view.typingAttributes = RichTextCodec.attributes(nil, style: style) }
        coordinator.updatePlaceholder(placeholder, style: style, rightToLeft: layoutDirection == .rightToLeft)

        if let request = session.focusRequest, request.key == key {
            coordinator.focus(request)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(fitted.height))
    }

    private func makeStyle() -> RichTextStyle {
        RichTextStyle(
            font: palette.uiFont(font, category: UIContentSizeCategory(typeSize)),
            color: UIColor(ink.color(palette)),
            accent: UIColor(palette.accent)
        )
    }

    // MARK: Coordinator

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: InlineTextEditor!
        var style: RichTextStyle!
        var appliedSignature = ""
        weak var textView: UITextView?
        let accessory = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        let placeholderLabel = UILabel()

        override init() {
            super.init()
            placeholderLabel.numberOfLines = 0
            placeholderLabel.isUserInteractionEnabled = false
            accessory.sizeToFit()
        }

        var locale: Locale { parent.locale }
        private var key: FieldKey { parent.key }
        private var session: PageEditSession { parent.session }
        private var markup: Bool { !parent.key.field.isPlain }

        // MARK: Placeholder

        func updatePlaceholder(_ text: String, style: RichTextStyle, rightToLeft: Bool) {
            placeholderLabel.text = text
            placeholderLabel.font = style.font
            placeholderLabel.textColor = style.color.withAlphaComponent(0.35)
            placeholderLabel.textAlignment = rightToLeft ? .right : .left
            placeholderLabel.isHidden = (textView?.attributedText.length ?? 0) > 0
            if let view = textView {
                placeholderLabel.frame = CGRect(x: 0, y: 0, width: max(view.bounds.width, 1), height: style.font.lineHeight)
            }
        }

        // MARK: Focus

        private var focusAttempts = 0

        func focus(_ request: PageEditSession.FocusRequest) {
            DispatchQueue.main.async { [weak self] in
                guard let self, let view = self.textView, self.session.focusRequest == request else { return }
                if view.becomeFirstResponder() {
                    let length = view.attributedText.length
                    view.selectedRange = NSRange(location: min(request.caret ?? length, length), length: 0)
                    self.session.focusRequest = nil
                    self.focusAttempts = 0
                    self.scrollCaretIntoView()
                } else if self.focusAttempts < 5 {
                    // The field was only just added to the page: try again once it is on screen.
                    self.focusAttempts += 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.focus(request) }
                }
            }
        }

        /// SwiftUI's scroll view does not follow the caret of a UIKit text view by itself.
        func scrollCaretIntoView() {
            guard let view = textView, let end = view.selectedTextRange?.end else { return }
            let caret = view.caretRect(for: end)
            var ancestor = view.superview
            while let current = ancestor, !(current is UIScrollView) { ancestor = current.superview }
            guard let scroll = ancestor as? UIScrollView else { return }
            let target = scroll.convert(caret, from: view).insetBy(dx: 0, dy: -28)
            scroll.scrollRectToVisible(target, animated: false)
        }

        // MARK: UITextViewDelegate

        func textViewDidBeginEditing(_ textView: UITextView) {
            session.focusedKey = key
            accessory.items = accessoryItems()
            if textView.attributedText.length == 0 { textView.typingAttributes = RichTextCodec.attributes(nil, style: style) }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            if session.focusedKey == key { session.focusedKey = nil }
        }

        func textViewDidChange(_ textView: UITextView) {
            sync(textView)
            scrollCaretIntoView()
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            scrollCaretIntoView()
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            // Let an input method (Arabic, Chinese ...) finish composing before the page takes over Return and Backspace.
            guard textView.markedTextRange == nil else { return true }
            if text == "\n" {
                let full = textView.attributedText ?? NSAttributedString()
                let head = full.attributedSubstring(from: NSRange(location: 0, length: range.location))
                let tailStart = range.location + range.length
                let tail = full.attributedSubstring(from: NSRange(location: tailStart, length: full.length - tailStart))
                session.returnPressed(
                    in: key,
                    head: RichTextCodec.source(from: head, markup: markup),
                    tail: RichTextCodec.source(from: tail, markup: markup)
                )
                return false
            }
            if range.location == 0, range.length == 0, text.isEmpty {
                return !session.backspaceAtStart(in: key)
            }
            if text.contains("\n") || text.contains("\r") {
                // Pasted lines become one line: a field holds a single paragraph.
                let flat = text.replacingOccurrences(of: "\r\n", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
                    .replacingOccurrences(of: "\r", with: " ")
                textView.textStorage.replaceCharacters(in: range, with: NSAttributedString(string: flat, attributes: textView.typingAttributes))
                textView.selectedRange = NSRange(location: range.location + (flat as NSString).length, length: 0)
                textViewDidChange(textView)
                return false
            }
            return true
        }

        private func sync(_ textView: UITextView) {
            if textView.attributedText.length == 0 { textView.typingAttributes = RichTextCodec.attributes(nil, style: style) }
            placeholderLabel.isHidden = textView.attributedText.length > 0
            session.setText(key, RichTextCodec.source(from: textView.attributedText, markup: markup))
        }

        // MARK: Bar above the keyboard

        private func accessoryItems() -> [UIBarButtonItem] {
            var items: [UIBarButtonItem] = []
            if let styleMenu = styleMenu() {
                items.append(UIBarButtonItem(image: UIImage(systemName: "textformat"), menu: styleMenu))
            }
            if markup {
                let bold = UIBarButtonItem(image: UIImage(systemName: "bold"), primaryAction: UIAction { [weak self] _ in self?.toggle(RichTextCodec.bold) })
                bold.accessibilityLabel = parent.locale.appString("Bold")
                items.append(bold)
                let recall = UIBarButtonItem(image: UIImage(systemName: "eye.slash"), menu: recallMenu())
                recall.accessibilityLabel = parent.locale.appString("Hide when recalling")
                items.append(recall)
            }
            items.append(UIBarButtonItem(systemItem: .flexibleSpace))
            let done = UIBarButtonItem(image: UIImage(systemName: "keyboard.chevron.compact.down"), primaryAction: UIAction { [weak self] _ in
                self?.textView?.resignFirstResponder()
            })
            done.accessibilityLabel = parent.locale.appString("Done")
            items.append(done)
            return items
        }

        private func styleMenu() -> UIMenu? {
            guard let id = key.block, let draft = session.blocks.first(where: { $0.id == id }), draft.block.restylableTexts != nil else { return nil }
            let titles: [(BlockStyle, String, String)] = [
                (.body, "Body", "text.alignleft"),
                (.title, "Title", "textformat.size.larger"),
                (.heading, "Heading", "textformat.size"),
                (.subheading, "Subheading", "textformat.size.smaller"),
                (.bulleted, "Bulleted list", "list.bullet"),
                (.numbered, "Numbered list", "list.number"),
                (.keyPoint, "Key point", "key"),
                (.quote, "Quote", "quote.opening")
            ]
            let actions = titles.map { style, title, symbol in
                UIAction(title: parent.locale.appString(title), image: UIImage(systemName: symbol)) { [weak self] _ in
                    guard let self else { return }
                    self.session.restyle(id, to: style)
                }
            }
            return UIMenu(children: actions)
        }

        private func recallMenu() -> UIMenu {
            let levels: [(RecallLevel, String)] = [(.essential, "Essential"), (.keyFacts, "Key facts"), (.intensive, "Intensive")]
            var actions = levels.map { level, title in
                UIAction(title: parent.locale.appString(title)) { [weak self] _ in self?.toggle(RichTextCodec.recall(level)) }
            }
            actions.append(UIAction(title: parent.locale.appString("Show again"), image: UIImage(systemName: "eye")) { [weak self] _ in self?.clearStyle() })
            return UIMenu(children: actions)
        }

        // MARK: Styling the selection

        /// Applies a style to the selection (or to what is typed next when nothing is selected); a style the whole
        /// selection already has is taken off.
        private func toggle(_ value: String) {
            guard let view = textView else { return }
            let range = view.selectedRange
            if range.length == 0 {
                let current = view.typingAttributes[RichTextCodec.styleKey] as? String
                view.typingAttributes = RichTextCodec.attributes(current == value ? nil : value, style: style)
                return
            }
            let on = !RichTextCodec.isEntirely(value, in: view.attributedText, range: range)
            RichTextCodec.setStyle(on ? value : nil, on: view.textStorage, range: range, style: style)
            view.selectedRange = range
            textViewDidChange(view)
        }

        private func clearStyle() {
            guard let view = textView else { return }
            let range = view.selectedRange
            guard range.length > 0 else {
                view.typingAttributes = RichTextCodec.attributes(nil, style: style)
                return
            }
            RichTextCodec.setStyle(nil, on: view.textStorage, range: range, style: style)
            view.selectedRange = range
            textViewDidChange(view)
        }
    }
}
