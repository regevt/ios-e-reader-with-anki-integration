import Foundation
import NaturalLanguage

/// Languages offered for translation. Apple's on-device translator
/// (the Translation framework) supports all three, offline once downloaded.
enum TranslationLanguage: String, Codable, CaseIterable, Identifiable {
    case en, nl, he
    var id: String { rawValue }

    var title: String {
        switch self {
        case .en: return "English"
        case .nl: return "Dutch"
        case .he: return "Hebrew"
        }
    }

    var localeLanguage: Locale.Language { Locale.Language(identifier: rawValue) }
    var isRightToLeft: Bool { self == .he }

    /// Maps a BCP 47 tag such as "nl-BE" or "iw" to one of the supported languages.
    init?(tag: String?) {
        guard let tag = tag?.lowercased() else { return nil }
        let base = tag.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? tag
        switch base {
        case "en": self = .en
        case "nl": self = .nl
        case "he", "iw": self = .he
        default: return nil
        }
    }

    /// Best guess of the language of `text`, using the book's language as a
    /// hint (a single word is often ambiguous between English and Dutch).
    static func detect(_ text: String, bookLanguage: String?) -> TranslationLanguage {
        if text.unicodeScalars.contains(where: { (0x0590 ... 0x05FF).contains($0.value) }) {
            return .he
        }
        if let book = TranslationLanguage(tag: bookLanguage), book != .he {
            return book
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.english, .dutch, .hebrew]
        recognizer.processString(text)
        return TranslationLanguage(tag: recognizer.dominantLanguage?.rawValue) ?? .en
    }
}

/// Sends a note to AnkiMobile through its URL scheme
/// (anki://x-callback-url/addnote). AnkiMobile must be installed.
enum Anki {
    /// The note for a saved word: the translation on one side, the original
    /// (with its sentence, word in bold) on the other, as the settings say.
    static func addNoteURL(for entry: VocabularyEntry, settings v: ReaderSettings.Values) -> URL? {
        var original = html(entry.original)
        if v.ankiIncludeSentence, let context = entry.context {
            original += "<br><br><span style=\"font-size: 0.8em; opacity: 0.8\">"
                + contextHTML(context, word: entry.original) + "</span>"
        }
        let translation = html(entry.translation)
        return addNoteURL(
            frontHTML: v.ankiTranslationOnFront ? translation : original,
            backHTML: v.ankiTranslationOnFront ? original : translation,
            deck: v.ankiDeck,
            noteType: v.ankiNoteType
        )
    }

    static func addNoteURL(frontHTML: String, backHTML: String, deck: String, noteType: String) -> URL? {
        let params: [(String, String)] = [
            ("type", noteType),
            ("deck", deck),
            // Anki reads field text as HTML.
            ("fldFront", frontHTML),
            ("fldBack", backHTML),
            ("tags", "EReader"),
            // Return to EReader after Anki has added the card.
            ("x-success", "ereader://anki-added"),
        ]
        let query = params.map { "\($0.0)=\(encode($0.1))" }.joined(separator: "&")
        return URL(string: "anki://x-callback-url/addnote?\(query)")
    }

    /// The sentence with the word in bold.
    private static func contextHTML(_ sentence: String, word: String) -> String {
        let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = sentence.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return html(sentence)
        }
        return html(String(sentence[..<range.lowerBound]))
            + "<b>" + html(String(sentence[range])) + "</b>"
            + html(String(sentence[range.upperBound...]))
    }

    private static func html(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\n", with: "<br>")
    }

    /// Strict percent-encoding: Anki would read a bare "+" or "&" literally or as a separator.
    private static func encode(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
