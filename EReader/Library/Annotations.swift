import CryptoKit
import Foundation
import ReadiumShared
import SwiftUI
import UIKit

enum HighlightColor: String, Codable, CaseIterable, Identifiable {
    case yellow, green, blue, pink
    var id: String { rawValue }

    var uiColor: UIColor {
        switch self {
        case .yellow: return UIColor(red: 1.00, green: 0.85, blue: 0.20, alpha: 1)
        case .green: return UIColor(red: 0.45, green: 0.85, blue: 0.40, alpha: 1)
        case .blue: return UIColor(red: 0.40, green: 0.70, blue: 1.00, alpha: 1)
        case .pink: return UIColor(red: 1.00, green: 0.50, blue: 0.70, alpha: 1)
        }
    }

    var color: SwiftUI.Color { SwiftUI.Color(uiColor: uiColor) }
}

struct Bookmark: Codable, Identifiable, Hashable {
    var id = UUID()
    var locatorJSON: String
    var chapter: String?
    var snippet: String?
    var progress: Double?
    var createdAt = Date()

    var locator: Locator? { try? Locator(jsonString: locatorJSON) }
}

struct Highlight: Codable, Identifiable, Hashable {
    var id = UUID()
    var locatorJSON: String
    var text: String
    var color: HighlightColor = .yellow
    var note: String?
    var chapter: String?
    var progress: Double?
    var createdAt = Date()

    var locator: Locator? { try? Locator(jsonString: locatorJSON) }
}

/// Bookmarks and highlights of one book, stored as a small JSON file in
/// Application Support/Library/Annotations. Like the reading position, they
/// survive deleting and re-adding the same file.
struct BookAnnotations: Codable {
    var bookmarks: [Bookmark] = []
    var highlights: [Highlight] = []

    static func load(bookID: String) -> BookAnnotations {
        guard let data = try? Data(contentsOf: fileURL(for: bookID)),
              let value = try? JSONDecoder().decode(BookAnnotations.self, from: data)
        else { return BookAnnotations() }
        return value
    }

    func save(bookID: String) {
        let url = Self.fileURL(for: bookID)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(self) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func fileURL(for bookID: String) -> URL {
        let hash = SHA256.hash(data: Data(bookID.utf8)).map { String(format: "%02x", $0) }.joined()
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Library/Annotations", isDirectory: true)
            .appendingPathComponent(String(hash.prefix(32)))
            .appendingPathExtension("json")
    }
}
