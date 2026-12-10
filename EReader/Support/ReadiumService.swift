import Foundation
import ReadiumShared
import ReadiumStreamer
import UIKit

enum ReadiumServiceError: LocalizedError {
    case invalidURL
    case retrieve(String)
    case open(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "The book's file could not be found."
        case let .retrieve(message): return "Could not read the file: \(message)"
        case let .open(message): return "Could not open the book: \(message)"
        }
    }
}

/// Shared Readium components used to open publications.
@MainActor
final class ReadiumService {
    static let shared = ReadiumService()

    private let httpClient: HTTPClient
    private let assetRetriever: AssetRetriever
    private let publicationOpener: PublicationOpener

    private init() {
        httpClient = DefaultHTTPClient()
        assetRetriever = AssetRetriever(httpClient: httpClient)
        publicationOpener = PublicationOpener(
            parser: DefaultPublicationParser(
                httpClient: httpClient,
                assetRetriever: assetRetriever,
                pdfFactory: DefaultPDFDocumentFactory()
            )
        )
    }

    func openPublication(at url: URL) async throws -> Publication {
        guard let fileURL = FileURL(url: url) else {
            throw ReadiumServiceError.invalidURL
        }
        let asset: Asset
        switch await assetRetriever.retrieve(url: fileURL) {
        case let .success(value): asset = value
        case let .failure(error): throw ReadiumServiceError.retrieve(String(describing: error))
        }
        let opened = await publicationOpener.open(
            asset: asset,
            allowUserInteraction: false,
            onCreatePublication: { manifest, container, services in
                // Full-text search inside EPUBs (Readium doesn't add it by default).
                services.setSearchServiceFactory(ContentSearchService.makeFactory())
                ChapterBreaks.apply(manifest: manifest, container: &container)
            }
        )
        switch opened {
        case let .success(publication): return publication
        case let .failure(error): throw ReadiumServiceError.open(String(describing: error))
        }
    }

    /// Reads title, author and cover without keeping the book open.
    func extractMetadata(from url: URL) async throws -> (title: String?, author: String?, cover: UIImage?) {
        let publication = try await openPublication(at: url)
        defer { publication.close() }
        let title = publication.metadata.title
        let author = publication.metadata.authors.map(\.name).joined(separator: ", ")
        let cover = try? await publication.cover().get()
        return (title, author.isEmpty ? nil : author, cover)
    }
}

/// Makes every table-of-contents entry start on a new page.
///
/// Each HTML file of an EPUB already starts on a new page, but many books put
/// several chapters in one file. For those, a small style sheet is added that
/// forces a page break before each chapter the table of contents points to.
enum ChapterBreaks {
    static func apply(manifest: Manifest, container: inout Container) {
        // File (without #fragment) -> ids of the chapters inside it.
        var anchors: [String: Set<String>] = [:]
        func collect(_ links: [Link]) {
            for link in links {
                let url = link.url()
                if let id = url.fragment, !id.isEmpty {
                    anchors[url.removingFragment().normalized.string, default: []].insert(id)
                }
                collect(link.children)
            }
        }
        collect(manifest.tableOfContents)
        guard !anchors.isEmpty else { return }

        container = container.map { href, resource in
            guard let ids = anchors[href.removingFragment().normalized.string] else { return resource }
            return resource.mapAsString { html in
                insertStyle(css(for: ids), into: html)
            }
        }
    }

    private static func css(for ids: Set<String>) -> String {
        let selectors = ids.sorted().flatMap { id -> [String] in
            let quoted = "\"" + id.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"") + "\""
            return [
                // The id is on the chapter's block itself (div, section, h2...).
                "[id=\(quoted)]:not(a, span, b, i, em, strong)",
                // An anchor at the start of a heading or paragraph.
                ":has(> a[id=\(quoted)]:first-child)",
                // An empty anchor right before the chapter's first block.
                "a[id=\(quoted)]:empty + *",
            ]
        }
        return "<style id=\"ereader-chapter-breaks\">"
            + selectors.joined(separator: ",\n")
            + " { -webkit-column-break-before: always; break-before: column; }</style>"
    }

    private static func insertStyle(_ style: String, into html: String) -> String {
        if let range = html.range(of: "</head>", options: .caseInsensitive) {
            return html.replacingCharacters(in: range, with: style + "</head>")
        }
        return html
    }
}
