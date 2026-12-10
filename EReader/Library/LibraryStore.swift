import CryptoKit
import Foundation
import Observation
import UIKit

enum LibrarySort: String, CaseIterable, Identifiable {
    case recent = "Recently Read"
    case added = "Recently Added"
    case title = "Title"
    case author = "Author"

    var id: String { rawValue }
}

/// The book shelf. Mirrors the app's Documents folder: any EPUB or PDF put
/// there (by Finder, the Files app, ifuse on Linux, Wi-Fi transfer or the
/// in-app importer) shows up, and deleting the file removes the book.
@MainActor
@Observable
final class LibraryStore {
    private(set) var books: [Book] = []
    private(set) var isScanning = false
    var sort: LibrarySort = .recent {
        didSet { UserDefaults.standard.set(sort.rawValue, forKey: "librarySort") }
    }

    let documentsURL: URL
    private let supportURL: URL
    private let coversURL: URL
    private var metadata: [String: CachedMetadata] = [:]
    private var states: [String: ReadingState] = [:]
    private var watcher: DispatchSourceFileSystemObject?
    private var rescanTask: Task<Void, Never>?

    init() {
        let fm = FileManager.default
        documentsURL = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        supportURL = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Library", isDirectory: true)
        coversURL = supportURL.appendingPathComponent("Covers", isDirectory: true)
        try? fm.createDirectory(at: coversURL, withIntermediateDirectories: true)

        metadata = Self.load([String: CachedMetadata].self, from: supportURL.appendingPathComponent("metadata.json")) ?? [:]
        states = Self.load([String: ReadingState].self, from: supportURL.appendingPathComponent("state.json")) ?? [:]
        if let raw = UserDefaults.standard.string(forKey: "librarySort"), let saved = LibrarySort(rawValue: raw) {
            sort = saved
        }
        startWatching()
    }

    var sortedBooks: [Book] {
        switch sort {
        case .recent:
            return books.sorted {
                ($0.lastOpenedAt ?? .distantPast, $0.addedAt) > ($1.lastOpenedAt ?? .distantPast, $1.addedAt)
            }
        case .added:
            return books.sorted { $0.addedAt > $1.addedAt }
        case .title:
            return books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .author:
            return books.sorted {
                ($0.author ?? "~").localizedStandardCompare($1.author ?? "~") == .orderedAscending
            }
        }
    }

    // MARK: - Scanning

    /// Re-reads the Documents folder and extracts metadata for new or changed files.
    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        let files = Self.findBookFiles(in: documentsURL)
        var seen = Set<String>()
        var result: [Book] = []

        for file in files {
            seen.insert(file.id)
            var cached = metadata[file.id]
            if cached == nil || cached!.fileModifiedAt != file.modifiedAt || cached!.fileSize != file.size {
                cached = await readMetadata(for: file, previous: cached)
                metadata[file.id] = cached
            }
            guard let meta = cached else { continue }
            let state = states[file.id]
            result.append(Book(
                id: file.id,
                fileURL: file.url,
                format: file.format,
                fileSize: file.size,
                addedAt: meta.addedAt,
                title: meta.title,
                author: meta.author,
                coverURL: meta.hasCover ? coverURL(for: file.id) : nil,
                progress: state?.progress,
                lastOpenedAt: state?.lastOpenedAt,
                finishedOverride: state?.finished
            ))
        }

        // Forget metadata for files that are gone (reading state is kept, so
        // re-adding the same file resumes where you left off).
        for id in metadata.keys where !seen.contains(id) {
            metadata[id] = nil
            try? FileManager.default.removeItem(at: coverURL(for: id))
        }
        saveMetadata()
        books = result
    }

    private func readMetadata(for file: FoundFile, previous: CachedMetadata?) async -> CachedMetadata {
        let fallbackTitle = file.url.deletingPathExtension().lastPathComponent
        var title = fallbackTitle
        var author: String?
        var hasCover = false
        if let extracted = try? await ReadiumService.shared.extractMetadata(from: file.url) {
            if let t = extracted.title, !t.trimmingCharacters(in: .whitespaces).isEmpty { title = t }
            author = extracted.author
            if let cover = extracted.cover, let data = Self.thumbnailData(for: cover) {
                hasCover = (try? data.write(to: coverURL(for: file.id), options: .atomic)) != nil
            }
        }
        return CachedMetadata(
            title: title,
            author: author,
            hasCover: hasCover,
            fileModifiedAt: file.modifiedAt,
            fileSize: file.size,
            addedAt: previous?.addedAt ?? Date()
        )
    }

    // MARK: - Reading state

    func readingState(for book: Book) -> ReadingState? { states[book.id] }

    func saveReadingState(for bookID: String, locatorJSON: String?, progress: Double?) {
        var state = states[bookID] ?? ReadingState()
        state.locatorJSON = locatorJSON ?? state.locatorJSON
        state.progress = progress ?? state.progress
        state.lastOpenedAt = Date()
        states[bookID] = state
        if let index = books.firstIndex(where: { $0.id == bookID }) {
            books[index].progress = state.progress
            books[index].lastOpenedAt = state.lastOpenedAt
        }
        saveStates()
    }

    func setFinished(_ book: Book, _ finished: Bool?) {
        var state = states[book.id] ?? ReadingState()
        state.finished = finished
        states[book.id] = state
        if let index = books.firstIndex(where: { $0.id == book.id }) {
            books[index].finishedOverride = finished
        }
        saveStates()
    }

    /// Sub-folders of Documents that contain books, shown as collections.
    var collections: [String] {
        Array(Set(books.compactMap(\.folder))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    // MARK: - Import / delete

    /// Copies files picked in the Files app or shared from another app into the library.
    func importFiles(_ urls: [URL]) async -> [String] {
        var errors: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard BookFormat(fileExtension: url.pathExtension) != nil else {
                errors.append("\(url.lastPathComponent): only EPUB and PDF are supported")
                continue
            }
            // Already inside the library (e.g. opened from Files > On My iPhone > EReader).
            if url.standardizedFileURL.path.hasPrefix(documentsURL.standardizedFileURL.path) { continue }
            do {
                let destination = Self.uniqueURL(for: url.lastPathComponent, in: documentsURL)
                try FileManager.default.copyItem(at: url, to: destination)
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        await scan()
        return errors
    }

    func delete(_ book: Book) async {
        try? FileManager.default.removeItem(at: book.fileURL)
        states[book.id] = nil
        saveStates()
        await scan()
    }

    // MARK: - Folder watching

    /// Watches the top level of Documents so files dropped in from Finder or
    /// Wi-Fi transfer appear without a manual refresh.
    private func startWatching() {
        let fd = open(documentsURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleRescan() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    /// Coalesces bursts of file events (a copy can fire many) into one scan.
    func scheduleRescan() {
        rescanTask?.cancel()
        rescanTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            await self?.scan()
        }
    }

    // MARK: - Helpers

    struct FoundFile {
        let id: String
        let url: URL
        let format: BookFormat
        let size: Int64
        let modifiedAt: Date
    }

    nonisolated static func findBookFiles(in root: URL) -> [FoundFile] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        let rootPath = root.standardizedFileURL.path
        var found: [FoundFile] = []
        for case let url as URL in enumerator {
            if url.lastPathComponent == "Inbox" { enumerator.skipDescendants(); continue }
            guard let format = BookFormat(fileExtension: url.pathExtension),
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true
            else { continue }
            var relative = String(url.standardizedFileURL.path.dropFirst(rootPath.count))
            if relative.hasPrefix("/") { relative.removeFirst() }
            found.append(FoundFile(
                id: relative,
                url: url,
                format: format,
                size: Int64(values.fileSize ?? 0),
                modifiedAt: values.contentModificationDate ?? .distantPast
            ))
        }
        return found
    }

    nonisolated static func uniqueURL(for fileName: String, in folder: URL) -> URL {
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var candidate = folder.appendingPathComponent(fileName)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }

    private func coverURL(for id: String) -> URL {
        let hash = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return coversURL.appendingPathComponent(String(hash.prefix(32))).appendingPathExtension("jpg")
    }

    private static func thumbnailData(for image: UIImage) -> Data? {
        let maxHeight: CGFloat = 600
        let scale = min(1, maxHeight / max(image.size.height, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.jpegData(compressionQuality: 0.8)
    }

    private static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func saveMetadata() {
        save(metadata, to: supportURL.appendingPathComponent("metadata.json"))
    }

    private func saveStates() {
        save(states, to: supportURL.appendingPathComponent("state.json"))
    }

    private func save<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
