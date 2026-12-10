import Foundation

/// File formats the reader can open.
enum BookFormat: String, Codable, CaseIterable {
    case epub
    case pdf
    /// Comic book: a ZIP of page images.
    case cbz

    init?(fileExtension: String) {
        self.init(rawValue: fileExtension.lowercased())
    }
}

/// One book on the shelf. The file in the app's Documents folder is the
/// source of truth; everything else here is cached metadata or reading state.
struct Book: Identifiable, Hashable {
    /// Path relative to the Documents folder, e.g. "Novels/Dracula.epub".
    let id: String
    let fileURL: URL
    let format: BookFormat
    let fileSize: Int64
    let addedAt: Date

    var title: String
    var author: String?
    var coverURL: URL?

    var progress: Double?
    var lastOpenedAt: Date?
    /// Set by "Mark as Finished / Not Finished"; nil means judge by progress.
    var finishedOverride: Bool?

    enum Status: String, CaseIterable, Identifiable {
        case unread = "Unread"
        case reading = "Reading"
        case finished = "Finished"
        var id: String { rawValue }
    }

    var status: Status {
        if let finishedOverride { return finishedOverride ? .finished : ((progress ?? 0) > 0 ? .reading : .unread) }
        if let progress, progress >= 0.995 { return .finished }
        return (progress ?? 0) > 0 ? .reading : .unread
    }

    /// Sub-folder the book lives in, if any (shown as a collection label).
    var folder: String? {
        let parts = id.split(separator: "/")
        return parts.count > 1 ? parts.dropLast().joined(separator: "/") : nil
    }
}

/// Metadata extracted from the file once, cached so the library opens fast.
struct CachedMetadata: Codable {
    var title: String
    var author: String?
    var hasCover: Bool
    /// File modification date and size when the metadata was read; if either
    /// changes the file is re-read.
    var fileModifiedAt: Date
    var fileSize: Int64
    var addedAt: Date
}

/// Per-book reading state.
struct ReadingState: Codable {
    /// Readium `Locator` serialized as JSON.
    var locatorJSON: String?
    var progress: Double?
    var lastOpenedAt: Date?
    /// Set by "Mark as Finished / Not Finished"; nil means judge by progress.
    var finished: Bool?
}
