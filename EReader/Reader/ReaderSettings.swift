import Foundation
import Observation
import ReadiumNavigator
import SwiftUI

enum ReaderTheme: String, Codable, CaseIterable, Identifiable {
    case light, sepia, dark
    var id: String { rawValue }

    var title: String { rawValue.capitalized }
    var readium: Theme {
        switch self {
        case .light: return .light
        case .sepia: return .sepia
        case .dark: return .dark
        }
    }

    /// Matches Readium's built-in theme colors so the chrome blends in.
    var background: SwiftUI.Color {
        switch self {
        case .light: return SwiftUI.Color(red: 1, green: 1, blue: 1)
        case .sepia: return SwiftUI.Color(red: 0.98, green: 0.96, blue: 0.91)
        case .dark: return SwiftUI.Color(red: 0, green: 0, blue: 0)
        }
    }

    var foreground: SwiftUI.Color {
        switch self {
        case .light: return .black
        case .sepia: return SwiftUI.Color(red: 0.07, green: 0.07, blue: 0.07)
        case .dark: return SwiftUI.Color(red: 0.996, green: 0.996, blue: 0.996)
        }
    }

    var colorScheme: ColorScheme { self == .dark ? .dark : .light }
}

enum ReaderFont: String, Codable, CaseIterable, Identifiable {
    case original, iowan, georgia, palatino, athelas, seravek, helvetica, openDyslexic
    // Fonts with Hebrew letters (the others fall back to the system font for Hebrew).
    case arialHebrew, newPeninim
    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return "Publisher"
        case .iowan: return "Iowan"
        case .georgia: return "Georgia"
        case .palatino: return "Palatino"
        case .athelas: return "Athelas"
        case .seravek: return "Seravek"
        case .helvetica: return "Helvetica"
        case .openDyslexic: return "OpenDyslexic"
        case .arialHebrew: return "Arial Hebrew"
        case .newPeninim: return "New Peninim"
        }
    }

    var family: FontFamily? {
        switch self {
        case .original: return nil
        case .iowan: return .iowanOldStyle
        case .georgia: return .georgia
        case .palatino: return .palatino
        case .athelas: return .athelas
        case .seravek: return .seravek
        case .helvetica: return .helveticaNeue
        case .openDyslexic: return .openDyslexic
        case .arialHebrew: return FontFamily(rawValue: "Arial Hebrew")
        case .newPeninim: return FontFamily(rawValue: "New Peninim MT")
        }
    }
}

/// App-wide reading preferences, saved between launches and applied to every book.
@MainActor
@Observable
final class ReaderSettings {
    struct Values: Codable, Equatable {
        var theme: ReaderTheme = .light
        var font: ReaderFont = .original
        var fontSize: Double = 1.0       // 1.0 = 100 %
        var lineHeight: Double = 1.5
        var pageMargins: Double = 1.0
        var justify: Bool = true
        var hyphenate: Bool = true
        var publisherStyles: Bool = true
        var scroll: Bool = false
        var pdfScroll: Bool = false
        /// Comics: show two pages side by side ("auto" = when the screen is wide enough).
        var comicSpread: String = "auto"

        // Translation and Anki
        var translateTo: TranslationLanguage = .en
        var ankiDeck: String = "Default"
        var ankiNoteType: String = "Basic"
        /// Front of the card: the translation (true) or the original text (false).
        var ankiTranslationOnFront: Bool = true
        /// Add the sentence the word came from under the original text.
        var ankiIncludeSentence: Bool = true
        /// Show the pages left in the chapter at the bottom of the page.
        var showPagesLeft: Bool = true

        init() {}

        /// Settings saved by an older version may lack newer fields: keep
        /// what's there and use the default for the rest.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Values()
            theme = (try? c.decode(ReaderTheme.self, forKey: .theme)) ?? d.theme
            font = (try? c.decode(ReaderFont.self, forKey: .font)) ?? d.font
            fontSize = (try? c.decode(Double.self, forKey: .fontSize)) ?? d.fontSize
            lineHeight = (try? c.decode(Double.self, forKey: .lineHeight)) ?? d.lineHeight
            pageMargins = (try? c.decode(Double.self, forKey: .pageMargins)) ?? d.pageMargins
            justify = (try? c.decode(Bool.self, forKey: .justify)) ?? d.justify
            hyphenate = (try? c.decode(Bool.self, forKey: .hyphenate)) ?? d.hyphenate
            publisherStyles = (try? c.decode(Bool.self, forKey: .publisherStyles)) ?? d.publisherStyles
            scroll = (try? c.decode(Bool.self, forKey: .scroll)) ?? d.scroll
            pdfScroll = (try? c.decode(Bool.self, forKey: .pdfScroll)) ?? d.pdfScroll
            comicSpread = (try? c.decode(String.self, forKey: .comicSpread)) ?? d.comicSpread
            translateTo = (try? c.decode(TranslationLanguage.self, forKey: .translateTo)) ?? d.translateTo
            ankiDeck = (try? c.decode(String.self, forKey: .ankiDeck)) ?? d.ankiDeck
            ankiNoteType = (try? c.decode(String.self, forKey: .ankiNoteType)) ?? d.ankiNoteType
            ankiTranslationOnFront = (try? c.decode(Bool.self, forKey: .ankiTranslationOnFront)) ?? d.ankiTranslationOnFront
            ankiIncludeSentence = (try? c.decode(Bool.self, forKey: .ankiIncludeSentence)) ?? d.ankiIncludeSentence
            showPagesLeft = (try? c.decode(Bool.self, forKey: .showPagesLeft)) ?? d.showPagesLeft
        }
    }

    var values: Values {
        didSet { if values != oldValue { save() } }
    }

    static let fontSizeRange = 0.6 ... 3.0
    static let lineHeightRange = 1.0 ... 2.2
    static let marginRange = 0.0 ... 3.0

    private static let key = "readerSettings"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(Values.self, from: data) {
            values = saved
        } else {
            values = Values()
        }
    }

    /// Resets the reading look; translation and Anki choices are kept.
    func reset() {
        var fresh = Values()
        fresh.translateTo = values.translateTo
        fresh.ankiDeck = values.ankiDeck
        fresh.ankiNoteType = values.ankiNoteType
        fresh.ankiTranslationOnFront = values.ankiTranslationOnFront
        fresh.ankiIncludeSentence = values.ankiIncludeSentence
        values = fresh
    }

    private func save() {
        if let data = try? JSONEncoder().encode(values) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    var epubPreferences: EPUBPreferences {
        let v = values
        return EPUBPreferences(
            fontFamily: v.font.family,
            fontSize: v.fontSize,
            hyphens: v.publisherStyles ? nil : v.hyphenate,
            lineHeight: v.publisherStyles ? nil : v.lineHeight,
            pageMargins: v.pageMargins,
            publisherStyles: v.publisherStyles,
            scroll: v.scroll,
            textAlign: v.publisherStyles ? nil : (v.justify ? .justify : .start),
            theme: v.theme.readium
        )
    }

    /// Comics are fixed-layout pages, shown by the EPUB navigator.
    var comicPreferences: EPUBPreferences {
        EPUBPreferences(
            spread: Spread(rawValue: values.comicSpread) ?? .auto,
            theme: values.theme.readium
        )
    }

    var pdfPreferences: PDFPreferences {
        PDFPreferences(
            backgroundColor: ReadiumNavigator.Color(uiColor: UIColor(values.theme.background)),
            scroll: values.pdfScroll
        )
    }
}
