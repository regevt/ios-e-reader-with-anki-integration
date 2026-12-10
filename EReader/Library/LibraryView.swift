import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(LibraryStore.self) private var library
    @State private var openBook: Book?
    @State private var showImporter = false
    @State private var showTransfer = false
    @State private var showAddHelp = false
    @State private var showWords = false
    @State private var bookToDelete: Book?
    @State private var importErrors: [String] = []
    @State private var searchText = ""
    @State private var statusFilter: Book.Status?
    @State private var collection: String?

    private let columns = [GridItem(.adaptive(minimum: 110, maximum: 160), spacing: 20, alignment: .top)]

    var body: some View {
        @Bindable var library = library
        NavigationStack {
            Group {
                if library.books.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 28) {
                            ForEach(visibleBooks) { book in
                                Button { openBook = book } label: { BookCell(book: book) }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        if book.status == .finished {
                                            Button("Mark as Not Finished", systemImage: "book") {
                                                library.setFinished(book, false)
                                            }
                                        } else {
                                            Button("Mark as Finished", systemImage: "checkmark.circle") {
                                                library.setFinished(book, true)
                                            }
                                        }
                                        Button("Delete", systemImage: "trash", role: .destructive) { bookToDelete = book }
                                    }
                            }
                        }
                        .padding(20)
                    }
                    .refreshable { await library.scan() }
                    .overlay {
                        if visibleBooks.isEmpty {
                            if searchText.isEmpty {
                                ContentUnavailableView(
                                    "No Matching Books",
                                    systemImage: "line.3.horizontal.decrease.circle",
                                    description: Text("No books match the current filter.")
                                )
                            } else {
                                ContentUnavailableView.search(text: searchText)
                            }
                        }
                    }
                    .searchable(text: $searchText, prompt: "Title or author")
                }
            }
            .navigationTitle(collection ?? statusFilter?.rawValue ?? "Library")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Show", selection: $statusFilter) {
                            Text("All Books").tag(Book.Status?.none)
                            ForEach(Book.Status.allCases) { Text($0.rawValue).tag(Book.Status?.some($0)) }
                        }
                        if !library.collections.isEmpty {
                            Picker("Collection", selection: $collection) {
                                Text("All Collections").tag(String?.none)
                                ForEach(library.collections, id: \.self) { Text($0).tag(String?.some($0)) }
                            }
                            .pickerStyle(.menu)
                        }
                        Picker("Sort", selection: $library.sort) {
                            ForEach(LibrarySort.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.menu)
                    } label: {
                        Label("Sort and Filter", systemImage: isFiltered
                            ? "line.3.horizontal.decrease.circle.fill"
                            : "line.3.horizontal.decrease.circle")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showWords = true } label: {
                        Label("Saved Words", systemImage: "character.book.closed")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Import from Files…", systemImage: "folder") { showImporter = true }
                        Button("Wi-Fi Transfer", systemImage: "wifi") { showTransfer = true }
                        Button("Other Ways to Add Books", systemImage: "questionmark.circle") { showAddHelp = true }
                    } label: {
                        Label("Add Books", systemImage: "plus")
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if library.isScanning {
                    ProgressView("Updating library…")
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 12)
                }
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [UTType(filenameExtension: "epub") ?? .data, .pdf, UTType(filenameExtension: "cbz") ?? .zip],
            allowsMultipleSelection: true
        ) { result in
            guard case let .success(urls) = result else { return }
            Task { importErrors = await library.importFiles(urls) }
        }
        .fullScreenCover(item: $openBook) { book in
            ReaderScreen(book: book)
        }
        .sheet(isPresented: $showTransfer) { TransferView() }
        .sheet(isPresented: $showAddHelp) { AddBooksHelpView() }
        .sheet(isPresented: $showWords) { VocabularyView() }
        .confirmationDialog(
            "Delete “\(bookToDelete?.title ?? "")”?",
            isPresented: Binding(get: { bookToDelete != nil }, set: { if !$0 { bookToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete File", role: .destructive) {
                if let book = bookToDelete { Task { await library.delete(book) } }
            }
        } message: {
            Text("The file is removed from this device.")
        }
        .alert("Some files were not imported", isPresented: Binding(get: { !importErrors.isEmpty }, set: { if !$0 { importErrors = [] } })) {
            Button("OK") {}
        } message: {
            Text(importErrors.joined(separator: "\n"))
        }
    }

    private var isFiltered: Bool { statusFilter != nil || collection != nil }

    /// Books after search, status filter and collection.
    private var visibleBooks: [Book] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        return library.sortedBooks.filter { book in
            if let statusFilter, book.status != statusFilter { return false }
            if let collection, !(book.folder == collection || book.folder?.hasPrefix(collection + "/") == true) { return false }
            if !query.isEmpty {
                let haystack = [book.title, book.author ?? "", book.folder ?? ""].joined(separator: " ")
                if haystack.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) == nil { return false }
            }
            return true
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Books Yet", systemImage: "books.vertical")
        } description: {
            Text("Add EPUB, PDF or CBZ (comic) files from the Files app, over Wi-Fi from any computer, or with Finder on a Mac.")
        } actions: {
            Button("Import from Files") { showImporter = true }
                .buttonStyle(.borderedProminent)
            Button("Wi-Fi Transfer") { showTransfer = true }
            Button("Other Ways") { showAddHelp = true }
        }
    }
}

private struct BookCell: View {
    let book: Book

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            BookCover(book: book)
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(alignment: .bottom) {
                    if let progress = book.progress, progress > 0 {
                        GeometryReader { geo in
                            Rectangle().fill(.tint)
                                .frame(width: geo.size.width * min(progress, 1), height: 3)
                        }
                        .frame(height: 3)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
            Text(book.title)
                .font(.footnote.weight(.semibold))
                .lineLimit(2)
            HStack(spacing: 4) {
                if let author = book.author {
                    Text(author).lineLimit(1)
                }
                Spacer(minLength: 0)
                if book.status == .finished {
                    Image(systemName: "checkmark.circle.fill").accessibilityLabel("Finished")
                } else if let progress = book.progress, progress > 0 {
                    Text(progress.formatted(.percent.precision(.fractionLength(0))))
                        .monospacedDigit()
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }
}

struct BookCover: View {
    let book: Book

    var body: some View {
        if let url = book.coverURL, let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            ZStack {
                LinearGradient(colors: [placeholderColor, placeholderColor.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                VStack(spacing: 8) {
                    Text(book.title)
                        .font(.system(.callout, design: .serif).weight(.semibold))
                        .multilineTextAlignment(.center)
                    if let author = book.author {
                        Text(author).font(.caption2)
                    }
                    Text(book.format.rawValue.uppercased())
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(lineWidth: 1))
                }
                .foregroundStyle(.white)
                .padding(10)
            }
        }
    }

    private var placeholderColor: Color {
        let palette: [Color] = [.indigo, .teal, .brown, .purple, .orange, .blue, .green]
        // Stable across launches (hashValue is randomized per run).
        let index = book.id.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF } % palette.count
        return palette[index]
    }
}

struct AddBooksHelpView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Mac — Finder") {
                    Text("Connect the iPhone with a cable, select it in the Finder sidebar, open the **Files** tab, then drag books onto **EReader**. You can also drag them out or delete them there.")
                }
                Section("Linux") {
                    Text("Use **Wi-Fi Transfer** from the + menu and open the address it shows in any browser.")
                    Text("Or mount the library over USB with libimobiledevice:")
                    Text("ifuse --documents \(Bundle.main.bundleIdentifier ?? "<bundle id>") ~/ereader")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
                Section("Windows") {
                    Text("In the **Apple Devices** app (or iTunes), open the iPhone's **Files** section and drag books onto EReader. Wi-Fi Transfer works too.")
                }
                Section("On the iPhone") {
                    Text("In the **Files** app, books can be moved into **On My iPhone › EReader**. From Safari, Mail or other apps, use **Share › EReader**.")
                }
                Section {
                    Text("Sub-folders are fine: books in them still show up. Only DRM-free EPUB, PDF and CBZ (comic) files can be opened.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Adding Books")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
