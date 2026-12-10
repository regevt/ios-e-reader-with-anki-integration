import Foundation
import Observation
import ReadiumNavigator
import ReadiumShared
import UIKit

/// A table-of-contents entry, flattened with its nesting depth.
struct TOCEntry: Identifiable {
    let id = UUID()
    let link: Link
    let title: String
    let depth: Int
}

/// Text direction of a book: read from the book itself, or forced by the reader.
enum TextDirection: String, CaseIterable, Identifiable {
    case automatic, leftToRight, rightToLeft
    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .leftToRight: return "Left to Right"
        case .rightToLeft: return "Right to Left"
        }
    }
}

/// Drives one open book: creates the Readium navigator, tracks the reading
/// position, and keeps the book's bookmarks, highlights and search results.
@MainActor
@Observable
final class ReaderModel: EPUBNavigatorDelegate, PDFNavigatorDelegate {
    enum Phase {
        case loading
        case ready
        case failed(String)
    }

    /// Selection-menu items, sent up the responder chain to `NavigatorHostController`.
    static let highlightAction = EditingAction(title: "Highlight", action: #selector(NavigatorHostController.highlightSelection(_:)))
    static let translateAction = EditingAction(title: "Translate", action: #selector(NavigatorHostController.translateSelection(_:)))

    let book: Book
    private(set) var phase: Phase = .loading
    var chromeVisible = true
    /// Set by the view while a sheet is open or the slider is being dragged,
    /// so the toolbars don't vanish under the user's finger.
    var holdChrome = false {
        didSet {
            // Coming back from Contents/Settings/Search: show the bars again
            // (opening a sheet can relayout the page and hide them), then fade.
            if oldValue, !holdChrome {
                chromeVisible = true
                scheduleAutoHide()
            }
        }
    }
    private(set) var progress: Double = 0
    private(set) var position: Int?
    private(set) var positionCount: Int?
    private(set) var chapterTitle: String?
    private(set) var toc: [TOCEntry] = []
    private(set) var errorMessage: String?
    private(set) var currentLocator: Locator?

    // Annotations
    private(set) var annotations: BookAnnotations
    /// Highlight the reader tapped in the text, shown in an edit sheet.
    var editingHighlight: Highlight?
    /// Selection the reader asked to translate.
    var translationRequest: TranslationRequest?

    // Search
    private(set) var searchResults: [Locator] = []
    private(set) var isSearching = false
    private(set) var searchedQuery = ""

    // Text direction
    var direction: TextDirection {
        didSet {
            UserDefaults.standard.set(direction.rawValue, forKey: "direction.\(book.id)")
            if let settings { apply(settings) }
        }
    }

    @ObservationIgnored private(set) var navigator: (VisualNavigator & UIViewController)?
    @ObservationIgnored private var publication: Publication?
    @ObservationIgnored private weak var library: LibraryStore?
    @ObservationIgnored private weak var settings: ReaderSettings?
    @ObservationIgnored private var inputTokens = Set<InputObservableToken>()
    /// Pages turn by swiping only (handled by the navigator itself); taps never
    /// turn pages. Arrow keys still work with a hardware keyboard.
    @ObservationIgnored private let directionalAdapter = DirectionalNavigationAdapter(
        pointerPolicy: .init(types: [])
    )
    @ObservationIgnored private var hasReportedFirstLocation = false
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var autoHideTask: Task<Void, Never>?
    @ObservationIgnored private let comicZoom = ComicZoom()
    @ObservationIgnored private var pendingToggle: Task<Void, Never>?
    @ObservationIgnored private var lastDoubleTap = Date.distantPast

    init(book: Book) {
        self.book = book
        progress = book.progress ?? 0
        annotations = BookAnnotations.load(bookID: book.id)
        direction = UserDefaults.standard.string(forKey: "direction.\(book.id)")
            .flatMap(TextDirection.init(rawValue:)) ?? .automatic
    }

    var isEPUB: Bool { book.format == .epub }
    var isComic: Bool { book.format == .cbz }
    var canSearch: Bool { isEPUB && publication?.isSearchable == true }

    /// Main language of the book (BCP 47), guessed from the title when the book doesn't say.
    var bookLanguage: String? {
        if let tag = publication?.metadata.languages.first { return tag }
        return book.title.containsHebrew ? "he" : nil
    }

    /// Whether the book reads right to left (Hebrew, Arabic…), after any override.
    var isRightToLeft: Bool {
        switch direction {
        case .leftToRight: return false
        case .rightToLeft: return true
        case .automatic:
            if publication?.metadata.readingProgression == .rtl { return true }
            let base = bookLanguage?.lowercased().split(separator: "-").first.map(String.init)
            return ["he", "iw", "ar", "fa", "ur", "yi"].contains(base ?? "")
        }
    }

    func load(library: LibraryStore, settings: ReaderSettings) async {
        guard navigator == nil else { return }
        self.library = library
        self.settings = settings
        do {
            let publication = try await ReadiumService.shared.openPublication(at: book.fileURL)
            self.publication = publication

            let initialLocation = library.readingState(for: book)?.locatorJSON
                .flatMap { try? Locator(jsonString: $0) }

            let navigator: VisualNavigator & UIViewController
            if publication.conforms(to: .epub) {
                let epub = try EPUBNavigatorViewController(
                    publication: publication,
                    initialLocation: initialLocation,
                    config: .init(
                        preferences: epubPreferences(settings),
                        editingActions: [.copy, .lookup, Self.highlightAction, Self.translateAction, .share]
                    )
                )
                epub.delegate = self
                epub.observeDecorationInteractions(inGroup: "highlights") { [weak self] event in
                    guard let self, let id = UUID(uuidString: event.decoration.id) else { return }
                    self.editingHighlight = self.annotations.highlights.first { $0.id == id }
                }
                navigator = epub
            } else if publication.conforms(to: .divina) {
                // Comics: Readium shows page images in its fixed-layout
                // EPUB navigator. There's no text, so no editing actions.
                let comic = try EPUBNavigatorViewController(
                    publication: publication,
                    initialLocation: initialLocation,
                    config: .init(
                        preferences: comicPreferences(settings),
                        editingActions: []
                    )
                )
                comic.delegate = self
                comicZoom.attach(to: comic.view)
                comicZoom.onDoubleTap = { [weak self] in
                    self?.pendingToggle?.cancel()
                    self?.lastDoubleTap = .now
                }
                navigator = comic
            } else if publication.conforms(to: .pdf) {
                navigator = try PDFNavigatorViewController(
                    publication: publication,
                    initialLocation: initialLocation,
                    config: .init(
                        preferences: settings.pdfPreferences,
                        editingActions: [.copy, .lookup, Self.translateAction, .share]
                    ),
                    delegate: self
                )
            } else {
                throw ReadiumServiceError.open("This format isn't supported yet.")
            }

            // Arrow keys turn pages; a tap anywhere shows or hides the toolbars.
            directionalAdapter.bind(to: navigator)
            // `.activate` (not `.tap`) so the tap is recognized however the
            // device's web view reports the pointer type.
            navigator.addObserver(.activate { [weak self] _ in
                guard let self else { return false }
                self.autoHideTask?.cancel()
                if self.isComic {
                    // The second tap of a double tap (zoom) arrives here too.
                    if Date.now.timeIntervalSince(self.lastDoubleTap) < 0.5 { return true }
                    // Wait to see whether this is the first tap of a double
                    // tap (zoom) before showing or hiding the toolbars.
                    self.pendingToggle?.cancel()
                    self.pendingToggle = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(320))
                        guard !Task.isCancelled else { return }
                        self?.chromeVisible.toggle()
                    }
                } else {
                    self.chromeVisible.toggle()
                }
                return true
            }).store(in: &inputTokens)

            self.navigator = navigator
            phase = .ready
            scheduleAutoHide()
            applyHighlights()

            await loadTableOfContents(publication)
            if case let .success(positions) = await publication.positions() {
                positionCount = positions.count
            }
            if let locator = navigator.currentLocation { updatePagesLeft(for: locator) }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func apply(_ settings: ReaderSettings) {
        if let epub = navigator as? EPUBNavigatorViewController {
            epub.submitPreferences(isComic ? comicPreferences(settings) : epubPreferences(settings))
        } else if let pdf = navigator as? PDFNavigatorViewController {
            pdf.submitPreferences(settings.pdfPreferences)
        }
    }

    /// Comic settings plus this book's reading direction (right to left for manga).
    private func comicPreferences(_ settings: ReaderSettings) -> EPUBPreferences {
        var prefs = settings.comicPreferences
        switch direction {
        case .automatic: break
        case .leftToRight: prefs.readingProgression = .ltr
        case .rightToLeft: prefs.readingProgression = .rtl
        }
        return prefs
    }

    /// App-wide reading settings plus this book's language and direction.
    private func epubPreferences(_ settings: ReaderSettings) -> EPUBPreferences {
        var prefs = settings.epubPreferences
        switch direction {
        case .automatic:
            // A Hebrew book that doesn't declare its language: tell Readium,
            // so it lays the pages out right to left with Hebrew typography.
            if publication?.metadata.languages.isEmpty != false, book.title.containsHebrew {
                prefs.language = Language(code: .bcp47("he"))
                prefs.readingProgression = .rtl
            }
        case .leftToRight:
            prefs.readingProgression = .ltr
        case .rightToLeft:
            prefs.readingProgression = .rtl
        }
        return prefs
    }

    func go(to entry: TOCEntry) async {
        _ = await navigator?.go(to: entry.link)
    }

    func go(to locator: Locator) async {
        _ = await navigator?.go(to: locator)
    }

    /// Jumps to a fraction (0...1) of the whole book.
    func seek(to progression: Double) async {
        guard let publication, let navigator,
              let locator = await publication.locate(progression: progression)
        else { return }
        _ = await navigator.go(to: locator)
    }

    func close() {
        saveLocation(navigator?.currentLocation)
        searchTask?.cancel()
        publication?.close()
    }

    // MARK: - Bookmarks

    /// The bookmark on the page being read, if any.
    var currentBookmark: Bookmark? {
        guard let current = currentLocator else { return nil }
        return annotations.bookmarks.first { bookmark in
            guard let locator = bookmark.locator else { return false }
            return Self.isSamePage(locator, current)
        }
    }

    func toggleBookmark() {
        if let existing = currentBookmark {
            deleteBookmark(existing)
            return
        }
        guard let locator = currentLocator ?? navigator?.currentLocation,
              let json = try? locator.jsonString()
        else { return }
        let snippet = locator.text.highlight ?? locator.text.after
        annotations.bookmarks.append(Bookmark(
            locatorJSON: json,
            chapter: locator.title ?? chapterTitle,
            snippet: snippet?.trimmingCharacters(in: .whitespacesAndNewlines),
            progress: locator.locations.totalProgression
        ))
        annotations.bookmarks.sort { ($0.progress ?? 0) < ($1.progress ?? 0) }
        saveAnnotations()
    }

    func deleteBookmark(_ bookmark: Bookmark) {
        annotations.bookmarks.removeAll { $0.id == bookmark.id }
        saveAnnotations()
    }

    /// Two locations are on the same page when they share a Readium position
    /// (or, without positions, are within 1 % of the same chapter).
    private static func isSamePage(_ a: Locator, _ b: Locator) -> Bool {
        guard a.href == b.href else { return false }
        if let pa = a.locations.position, let pb = b.locations.position { return pa == pb }
        return abs((a.locations.progression ?? 0) - (b.locations.progression ?? 0)) < 0.01
    }

    // MARK: - Highlights

    /// Called from the selection menu's "Highlight".
    func highlightSelection() {
        guard let selectable = navigator as? SelectableNavigator,
              let selection = selectable.currentSelection,
              let json = try? selection.locator.jsonString()
        else { return }
        let text = selection.locator.text.highlight?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        annotations.highlights.append(Highlight(
            locatorJSON: json,
            text: text,
            color: .yellow,
            chapter: selection.locator.title ?? chapterTitle,
            progress: selection.locator.locations.totalProgression ?? currentLocator?.locations.totalProgression
        ))
        annotations.highlights.sort { ($0.progress ?? 0) < ($1.progress ?? 0) }
        selectable.clearSelection()
        saveAnnotations()
        applyHighlights()
    }

    func updateHighlight(_ highlight: Highlight) {
        guard let index = annotations.highlights.firstIndex(where: { $0.id == highlight.id }) else { return }
        annotations.highlights[index] = highlight
        saveAnnotations()
        applyHighlights()
    }

    func deleteHighlight(_ highlight: Highlight) {
        annotations.highlights.removeAll { $0.id == highlight.id }
        saveAnnotations()
        applyHighlights()
    }

    private func applyHighlights() {
        guard let decorable = navigator as? DecorableNavigator else { return }
        let decorations = annotations.highlights.compactMap { highlight -> Decoration? in
            guard let locator = highlight.locator else { return nil }
            return Decoration(
                id: highlight.id.uuidString,
                locator: locator,
                style: .highlight(tint: highlight.color.uiColor)
            )
        }
        decorable.apply(decorations: decorations, in: "highlights")
    }

    // MARK: - Translation

    /// Called from the selection menu's "Translate".
    func translateSelection() {
        guard let selectable = navigator as? SelectableNavigator,
              let selection = selectable.currentSelection
        else { return }
        translate(selection.locator.text)
    }

    /// Translates text with its surroundings (from a selection or a highlight).
    func translate(_ text: Locator.Text) {
        guard let selected = text.highlight?.trimmingCharacters(in: .whitespacesAndNewlines),
              !selected.isEmpty
        else { return }
        translationRequest = TranslationRequest(
            text: selected,
            bookLanguage: bookLanguage,
            context: SentenceContext.sentence(before: text.before, selection: text.highlight ?? selected, after: text.after),
            bookTitle: book.title
        )
    }

    // MARK: - Search

    func search(_ query: String) {
        searchTask?.cancel()
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchedQuery = query
        searchResults = []
        guard let publication, !query.isEmpty else {
            isSearching = false
            return
        }
        isSearching = true
        searchTask = Task { [weak self] in
            defer { if !Task.isCancelled { self?.isSearching = false } }
            guard case let .success(iterator) = await publication.search(query: query) else { return }
            defer { iterator.close() }
            while !Task.isCancelled {
                guard case let .success(page) = await iterator.next(), let page else { break }
                guard !Task.isCancelled else { return }
                self?.searchResults.append(contentsOf: page.locators)
                if (self?.searchResults.count ?? 0) >= 500 { break }
            }
        }
    }

    /// Jumps to a search result and marks it in the text.
    func goToSearchResult(_ locator: Locator) async {
        (navigator as? DecorableNavigator)?.apply(
            decorations: [Decoration(id: "search", locator: locator, style: .underline(tint: .systemOrange))],
            in: "search"
        )
        _ = await navigator?.go(to: locator)
    }

    func clearSearch() {
        searchTask?.cancel()
        searchResults = []
        searchedQuery = ""
        isSearching = false
        (navigator as? DecorableNavigator)?.apply(decorations: [], in: "search")
    }

    // MARK: - Pages left

    /// Pages after this one until the next chapter starts (EPUB), or until
    /// the end of the book (PDF). Nil while unknown.
    private(set) var pagesLeft: Int?

    /// "12 pages left in chapter", "1 page left in book", "Last page of chapter".
    var pagesLeftText: String? {
        guard let pagesLeft else { return nil }
        let scope = isEPUB ? "chapter" : "book"
        switch pagesLeft {
        case 0: return "Last page of \(scope)"
        case 1: return "1 page left in \(scope)"
        default: return "\(pagesLeft) pages left in \(scope)"
        }
    }

    /// Ids of the chapters (table-of-contents anchors) inside each file.
    @ObservationIgnored private var chapterAnchors: [String: [String]] = [:]

    @ObservationIgnored private var pagesTask: Task<Void, Never>?

    private func updatePagesLeft(for locator: Locator) {
        if !isEPUB {
            if let position, let positionCount { pagesLeft = max(positionCount - position, 0) }
            return
        }
        guard let epub = navigator as? EPUBNavigatorViewController else { return }
        let ids = chapterAnchors[locator.href.normalized.string] ?? []
        let vertical = settings?.values.scroll == true
        let idsJSON = (try? String(data: JSONEncoder().encode(ids), encoding: .utf8)) ?? "[]"
        // Counts screens in the current file: from this one to the next
        // chapter anchor, or to the end of the file. Works for left-to-right,
        // right-to-left and scrolling layouts.
        let script = """
        (function(ids, vertical) {
          var se = document.scrollingElement;
          var size = vertical ? window.innerHeight : window.innerWidth;
          if (!size) return null;
          var rtl = !vertical && getComputedStyle(document.documentElement).direction === 'rtl';
          var total = vertical ? se.scrollHeight : se.scrollWidth;
          var offset = Math.abs(vertical ? se.scrollTop : se.scrollLeft);
          var left = Math.max(0, Math.round((total - offset - size) / size));
          for (var i = 0; i < ids.length; i++) {
            var el = document.getElementById(ids[i]);
            if (!el) continue;
            var r = el.getBoundingClientRect();
            var start = vertical ? r.top : r.left;
            var ahead = rtl ? -Math.floor(start / size) : Math.floor(start / size);
            if (ahead >= 1 && ahead - 1 < left) left = ahead - 1;
          }
          return left;
        })(\(idsJSON), \(vertical))
        """
        pagesTask?.cancel()
        pagesTask = Task { [weak self] in
            // Let the page-turn animation finish before measuring.
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            if case let .success(value) = await epub.evaluateJavaScript(script) {
                self?.pagesLeft = (value as? NSNumber)?.intValue
            }
        }
    }

    // MARK: - NavigatorDelegate

    func navigator(_ navigator: Navigator, locationDidChange locator: Locator) {
        if let total = locator.locations.totalProgression { progress = total }
        position = locator.locations.position
        chapterTitle = locator.title
        updatePagesLeft(for: locator)
        currentLocator = locator
        saveLocation(locator)
        // Turning the page hides the toolbars so they don't cover the text.
        if hasReportedFirstLocation, !holdChrome { chromeVisible = false }
        hasReportedFirstLocation = true
    }

    func navigator(_ navigator: Navigator, presentError error: NavigatorError) {
        errorMessage = String(describing: error)
    }

    func navigator(_ navigator: SelectableNavigator, canPerformAction action: EditingAction, for selection: Selection) -> Bool {
        // Highlights are drawn by the EPUB navigator only.
        action == Self.highlightAction ? isEPUB : true
    }

    // MARK: - Private

    /// Shows the toolbars briefly, then gets out of the way.
    private func scheduleAutoHide() {
        autoHideTask?.cancel()
        autoHideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled, !self.holdChrome else { return }
            self.chromeVisible = false
        }
    }

    private func saveAnnotations() {
        annotations.save(bookID: book.id)
    }

    private func saveLocation(_ locator: Locator?) {
        guard let locator else { return }
        library?.saveReadingState(
            for: book.id,
            locatorJSON: try? locator.jsonString(),
            progress: locator.locations.totalProgression
        )
    }

    private func loadTableOfContents(_ publication: Publication) async {
        guard case let .success(links) = await publication.tableOfContents() else { return }
        var entries: [TOCEntry] = []
        func walk(_ links: [Link], depth: Int) {
            for link in links {
                let title = link.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                entries.append(TOCEntry(link: link, title: title.isEmpty ? "Untitled" : title, depth: depth))
                walk(link.children, depth: depth + 1)
            }
        }
        walk(links, depth: 0)
        toc = entries
        var anchors: [String: [String]] = [:]
        for entry in entries {
            let url = entry.link.url()
            if let id = url.fragment, !id.isEmpty {
                anchors[url.removingFragment().normalized.string, default: []].append(id)
            }
        }
        chapterAnchors = anchors
    }
}

extension String {
    /// True when the string contains Hebrew letters.
    var containsHebrew: Bool {
        unicodeScalars.contains { (0x05D0 ... 0x05EA).contains($0.value) }
    }
}
