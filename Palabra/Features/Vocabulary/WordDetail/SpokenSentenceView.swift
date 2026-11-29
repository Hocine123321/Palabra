import SwiftUI

/// An example sentence as tappable words: the word being read aloud lights up, words already in the
/// library are underlined, and tapping a word asks for its lookup. Spanish always lays out left to right.
///
/// One `Text` with a link on each word (not a view per word): a word page has three paragraphs of dozens of words, and a
/// view and a layout pass per word made every open of a word visibly slow.
struct SpokenSentenceView: View {
    static let wordScheme = "palabra-word"

    let sentence: String
    /// The characters being spoken (from `SentenceSpeaker`), or nil.
    var spokenRange: NSRange?
    /// Accent-folded keys (`WordKey.search`) of the words in the library.
    var knownKeys: Set<String>
    var onTapWord: (String) -> Void

    var body: some View {
        Text(attributed)
            .foregroundStyle(Theme.ink)
            .tint(Theme.ink)
            .lineSpacing(5)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, .leftToRight)
            .environment(\.openURL, OpenURLAction { handle($0) })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: sentence))
    }

    private var attributed: AttributedString {
        let ns = sentence as NSString
        var result = AttributedString()
        var cursor = 0
        for chunk in SentenceTokens.chunks(of: sentence) {
            if chunk.range.location > cursor {
                result.append(AttributedString(ns.substring(with: NSRange(location: cursor, length: chunk.range.location - cursor))))
            }
            var run = AttributedString(chunk.text)
            if !chunk.core.isEmpty {
                run.link = url(for: chunk.core)
                if knownKeys.contains(WordKey.search(chunk.core)) {
                    run.underlineStyle = .single
                    run.underlineColor = Theme.accentDeep
                }
            }
            if SentenceTokens.isSpoken(chunk, at: spokenRange) {
                run.backgroundColor = Theme.accentSoft
            }
            result.append(run)
            cursor = chunk.range.location + chunk.range.length
        }
        if cursor < ns.length {
            result.append(AttributedString(ns.substring(from: cursor)))
        }
        return result
    }

    private func url(for word: String) -> URL? {
        var components = URLComponents()
        components.scheme = Self.wordScheme
        components.host = "w"
        components.path = "/" + word
        return components.url
    }

    private func handle(_ url: URL) -> OpenURLAction.Result {
        guard url.scheme == Self.wordScheme else { return .discarded }
        onTapWord(String(url.path.dropFirst()))
        return .handled
    }
}
