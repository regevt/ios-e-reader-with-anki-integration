import Foundation
import Observation
import ReadiumGCDWebServer

/// A small web server for adding and managing books from any computer's
/// browser on the same Wi-Fi (Linux, Windows, ChromeOS, another phone…).
/// It only runs while the Wi-Fi Transfer screen is open.
@MainActor
@Observable
final class TransferServer {
    private(set) var isRunning = false
    private(set) var address: String?
    private(set) var errorMessage: String?
    private(set) var lastEvent: String?

    @ObservationIgnored private var server: ReadiumGCDWebServer?
    @ObservationIgnored private let documentsURL: URL
    @ObservationIgnored private let onChange: @MainActor () -> Void

    static let port: UInt = 8080

    init(documentsURL: URL, onChange: @escaping @MainActor () -> Void) {
        self.documentsURL = documentsURL
        self.onChange = onChange
    }

    func start() {
        guard server == nil else { return }
        errorMessage = nil
        let server = ReadiumGCDWebServer()
        let root = documentsURL

        // Web page
        server.addHandler(forMethod: "GET", path: "/", request: ReadiumGCDWebServerRequest.self) { _ in
            ReadiumGCDWebServerDataResponse(html: TransferPage.html)
        }

        // List books
        server.addHandler(forMethod: "GET", path: "/api/books", request: ReadiumGCDWebServerRequest.self) { _ in
            let files = LibraryStore.findBookFiles(in: root)
                .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
                .map { ["path": $0.id, "size": $0.size] as [String: Any] }
            return ReadiumGCDWebServerDataResponse(jsonObject: files)
        }

        // Upload (multipart form, field "files")
        server.addHandler(forMethod: "POST", path: "/api/upload", request: ReadiumGCDWebServerMultiPartFormRequest.self) { [weak self] request in
            guard let form = request as? ReadiumGCDWebServerMultiPartFormRequest else {
                return ReadiumGCDWebServerResponse(statusCode: 400)
            }
            var saved: [String] = []
            var rejected: [String] = []
            for file in form.files {
                let name = Self.safeFileName(file.fileName)
                guard BookFormat(fileExtension: (name as NSString).pathExtension) != nil else {
                    rejected.append(file.fileName)
                    continue
                }
                let destination = LibraryStore.uniqueURL(for: name, in: root)
                do {
                    try FileManager.default.moveItem(atPath: file.temporaryPath, toPath: destination.path)
                    saved.append(destination.lastPathComponent)
                } catch {
                    rejected.append(file.fileName)
                }
            }
            Task { @MainActor in self?.didChange("Received \(saved.count) book(s)") }
            return ReadiumGCDWebServerDataResponse(jsonObject: ["saved": saved, "rejected": rejected])
        }

        // Download
        server.addHandler(forMethod: "GET", pathRegex: "^/download/.+", request: ReadiumGCDWebServerRequest.self) { request in
            guard let url = Self.resolve(request.path, prefix: "/download/", in: root),
                  FileManager.default.fileExists(atPath: url.path)
            else { return ReadiumGCDWebServerResponse(statusCode: 404) }
            return ReadiumGCDWebServerFileResponse(file: url.path, isAttachment: true)
        }

        // Delete
        server.addHandler(forMethod: "DELETE", pathRegex: "^/api/books/.+", request: ReadiumGCDWebServerRequest.self) { [weak self] request in
            guard let url = Self.resolve(request.path, prefix: "/api/books/", in: root),
                  (try? FileManager.default.removeItem(at: url)) != nil
            else { return ReadiumGCDWebServerResponse(statusCode: 404) }
            Task { @MainActor in self?.didChange("Deleted \(url.lastPathComponent)") }
            return ReadiumGCDWebServerResponse(statusCode: 204)
        }

        do {
            try server.start(options: [
                ReadiumGCDWebServerOption_Port: Self.port,
                ReadiumGCDWebServerOption_AutomaticallySuspendInBackground: true,
            ])
            self.server = server
            isRunning = true
            address = NetworkAddress.wifiIPv4().map { "http://\($0):\(Self.port)" }
                ?? server.serverURL?.absoluteString
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func stop() {
        server?.stop()
        server = nil
        isRunning = false
    }

    private func didChange(_ event: String) {
        lastEvent = event
        onChange()
    }

    // MARK: - Path safety

    /// Turns "/download/Novels/Some%20Book.epub" into a URL inside Documents,
    /// refusing anything that escapes it (e.g. "..").
    nonisolated static func resolve(_ path: String, prefix: String, in root: URL) -> URL? {
        guard path.hasPrefix(prefix) else { return nil }
        let relative = String(path.dropFirst(prefix.count)).removingPercentEncoding ?? ""
        guard !relative.isEmpty else { return nil }
        let url = root.appendingPathComponent(relative).standardizedFileURL
        let rootPath = root.standardizedFileURL.path + "/"
        guard url.path.hasPrefix(rootPath),
              BookFormat(fileExtension: url.pathExtension) != nil
        else { return nil }
        return url
    }

    nonisolated static func safeFileName(_ name: String) -> String {
        let last = (name as NSString).lastPathComponent
        let cleaned = last.replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return cleaned.isEmpty ? "Book" : cleaned
    }
}

enum NetworkAddress {
    /// The device's IPv4 address on Wi-Fi (en0), or another active interface.
    static func wifiIPv4() -> String? {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return nil }
        defer { freeifaddrs(pointer) }
        var fallback: String?
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = entry.pointee
            guard let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: interface.ifa_name)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            if name == "en0" { return ip }
            if fallback == nil, name.hasPrefix("en"), !ip.hasPrefix("169.254") { fallback = ip }
        }
        return fallback
    }
}
