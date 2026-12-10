import Foundation
import NaturalLanguage
import UIKit

/// A word or sentence the reader translated.
struct VocabularyEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var original: String
    var translation: String
    var source: TranslationLanguage
    var target: TranslationLanguage
    /// The sentence the word was found in, when it was more than the word itself.
    var context: String?
    var bookTitle: String?
    var createdAt = Date()
    var addedToAnki = false
}

/// Every translation made while reading, kept in
/// Application Support/Library/Vocabulary.json. Also sends entries to
/// AnkiMobile, one after another when several are chosen.
@Observable
@MainActor
final class VocabularyStore {
    private(set) var entries: [VocabularyEntry] = []
    /// Error to show (for example, AnkiMobile isn't installed).
    var ankiMessage: String?
    /// Entries still waiting to be sent to Anki, including the one in Anki now.
    private(set) var ankiRemaining = 0

    @ObservationIgnored private var ankiQueue: [UUID] = []
    @ObservationIgnored private var ankiCurrent: UUID?
    @ObservationIgnored private var ankiSettings = ReaderSettings.Values()

    private let fileURL: URL = {
        let folder = URL.applicationSupportDirectory.appending(path: "Library", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: "Vocabulary.json")
    }()

    init() {
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([VocabularyEntry].self, from: data) {
            entries = saved
        }
    }

    func entry(_ id: UUID?) -> VocabularyEntry? {
        guard let id else { return nil }
        return entries.first { $0.id == id }
    }

    /// Saves a translation. Translating the same text again updates the
    /// existing entry and moves it to the top instead of adding a copy.
    @discardableResult
    func record(original: String, translation: String, source: TranslationLanguage,
                target: TranslationLanguage, context: String?, bookTitle: String?) -> UUID {
        let key = Self.key(original)
        if let index = entries.firstIndex(where: {
            Self.key($0.original) == key && $0.source == source && $0.target == target
        }) {
            var entry = entries.remove(at: index)
            entry.translation = translation
            entry.context = context ?? entry.context
            entry.bookTitle = bookTitle ?? entry.bookTitle
            entry.createdAt = Date()
            entries.insert(entry, at: 0)
            save()
            return entry.id
        }
        let entry = VocabularyEntry(original: original, translation: translation, source: source,
                                    target: target, context: context, bookTitle: bookTitle)
        entries.insert(entry, at: 0)
        save()
        return entry.id
    }

    func delete(_ ids: Set<UUID>) {
        entries.removeAll { ids.contains($0.id) }
        save()
    }

    // MARK: - Anki

    /// Opens AnkiMobile once per entry. Anki comes back to EReader after each
    /// card (ereader://anki-added), which sends the next one.
    func sendToAnki(_ ids: [UUID], settings: ReaderSettings.Values) {
        ankiSettings = settings
        ankiQueue = ids
        ankiCurrent = nil
        sendNext()
    }

    /// Called when AnkiMobile reports that it added the card.
    func ankiDidAdd() {
        if let id = ankiCurrent, let index = entries.firstIndex(where: { $0.id == id }) {
            entries[index].addedToAnki = true
            save()
        }
        ankiCurrent = nil
        guard !ankiQueue.isEmpty else {
            ankiRemaining = 0
            return
        }
        // Let EReader finish coming back before switching to Anki again.
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            sendNext()
        }
    }

    private func sendNext() {
        ankiRemaining = ankiQueue.count
        guard !ankiQueue.isEmpty else { return }
        let id = ankiQueue.removeFirst()
        guard let entry = entry(id), let url = Anki.addNoteURL(for: entry, settings: ankiSettings) else {
            sendNext()
            return
        }
        ankiCurrent = id
        Task {
            if !(await UIApplication.shared.open(url)) {
                ankiQueue = []
                ankiCurrent = nil
                ankiRemaining = 0
                ankiMessage = "AnkiMobile isn't installed. Install it from the App Store to add cards."
            }
        }
    }

    // MARK: - Storage

    private static func key(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(entries)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            print("Saving vocabulary failed: \(error)")
        }
    }
}

/// Finds the sentence around a selection, from the text Readium gives
/// before and after it.
enum SentenceContext {
    static func sentence(before: String?, selection: String, after: String?) -> String? {
        let before = before ?? ""
        let full = before + selection + (after ?? "")
        guard !selection.isEmpty, full.count > selection.count else { return nil }
        let start = full.index(full.startIndex, offsetBy: before.count)
        guard let end = full.index(start, offsetBy: selection.count, limitedBy: full.endIndex) else { return nil }

        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = full
        var lower = start
        var upper = end
        tokenizer.enumerateTokens(in: full.startIndex ..< full.endIndex) { range, _ in
            if range.overlaps(start ..< end) || range.contains(start) {
                lower = min(lower, range.lowerBound)
                upper = max(upper, range.upperBound)
            }
            return range.lowerBound < end
        }
        var sentence = full[lower ..< upper]
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        // Readium's text before the selection is short and may start mid-sentence.
        if lower == full.startIndex, !before.isEmpty, sentence.first?.isLowercase == true {
            sentence = "…" + sentence
        }
        let selected = selection.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // The selection already is the whole sentence: nothing to add.
        guard sentence.count > selected.count + 3, sentence.count <= 500 else { return nil }
        return sentence
    }
}
