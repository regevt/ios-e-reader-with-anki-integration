import ReadiumShared
import SwiftUI

// MARK: - Contents, bookmarks and highlights

struct ContentsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case contents = "Contents"
        case bookmarks = "Bookmarks"
        case highlights = "Highlights"
        var id: String { rawValue }
    }

    let model: ReaderModel
    let close: () -> Void
    @State private var tab: Tab = .contents

    var body: some View {
        NavigationStack {
            Group {
                switch tab {
                case .contents: tocList
                case .bookmarks: bookmarkList
                case .highlights: highlightList
                }
            }
            .safeAreaInset(edge: .top) {
                Picker("Show", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .navigationTitle(model.book.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done", action: close) }
        }
    }

    private var bookLayout: LayoutDirection { model.isRightToLeft ? .rightToLeft : .leftToRight }

    private var tocList: some View {
        ScrollViewReader { proxy in
            List(model.toc) { entry in
                Button {
                    close()
                    Task { await model.go(to: entry) }
                } label: {
                    HStack {
                        Text(entry.title)
                            .fontWeight(entry.title == model.chapterTitle ? .semibold : .regular)
                        Spacer()
                        if entry.title == model.chapterTitle {
                            Image(systemName: "book.fill").foregroundStyle(.tint)
                        }
                    }
                    .padding(.leading, CGFloat(entry.depth) * 16)
                }
                .foregroundStyle(.primary)
                .id(entry.id)
            }
            .listStyle(.plain)
            .environment(\.layoutDirection, bookLayout)
            .overlay {
                if model.toc.isEmpty {
                    ContentUnavailableView("No Table of Contents", systemImage: "list.bullet")
                }
            }
            .onAppear {
                if let current = model.toc.first(where: { $0.title == model.chapterTitle }) {
                    proxy.scrollTo(current.id, anchor: .center)
                }
            }
        }
    }

    private var bookmarkList: some View {
        List {
            ForEach(model.annotations.bookmarks) { bookmark in
                Button {
                    close()
                    if let locator = bookmark.locator { Task { await model.go(to: locator) } }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(bookmark.chapter ?? "Bookmark").font(.headline)
                            Spacer()
                            if let progress = bookmark.progress {
                                Text(progress.formatted(.percent.precision(.fractionLength(0))))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if let snippet = bookmark.snippet, !snippet.isEmpty {
                            Text(snippet).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Text(bookmark.createdAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                .foregroundStyle(.primary)
            }
            .onDelete { offsets in
                offsets.map { model.annotations.bookmarks[$0] }.forEach(model.deleteBookmark)
            }
        }
        .listStyle(.plain)
        .overlay {
            if model.annotations.bookmarks.isEmpty {
                ContentUnavailableView(
                    "No Bookmarks",
                    systemImage: "bookmark",
                    description: Text("Tap the bookmark button at the top of a page to mark it.")
                )
            }
        }
    }

    private var highlightList: some View {
        List {
            ForEach(model.annotations.highlights) { highlight in
                Button {
                    close()
                    if let locator = highlight.locator { Task { await model.go(to: locator) } }
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(highlight.color.color)
                            .frame(width: 4)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(highlight.text).lineLimit(4)
                                .environment(\.layoutDirection, highlight.text.containsHebrew ? .rightToLeft : .leftToRight)
                            if let note = highlight.note, !note.isEmpty {
                                Label(note, systemImage: "note.text")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            Text([highlight.chapter, highlight.progress.map { $0.formatted(.percent.precision(.fractionLength(0))) }]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
                .foregroundStyle(.primary)
            }
            .onDelete { offsets in
                offsets.map { model.annotations.highlights[$0] }.forEach(model.deleteHighlight)
            }
        }
        .listStyle(.plain)
        .overlay {
            if model.annotations.highlights.isEmpty {
                ContentUnavailableView(
                    "No Highlights",
                    systemImage: "highlighter",
                    description: Text("Select text in the book and choose Highlight.")
                )
            }
        }
    }
}

// MARK: - Search

struct SearchView: View {
    let model: ReaderModel
    let close: () -> Void
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(model.searchResults.enumerated()), id: \.offset) { _, locator in
                    Button {
                        close()
                        Task { await model.goToSearchResult(locator) }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            if let title = locator.title {
                                Text(title).font(.caption).foregroundStyle(.secondary)
                            }
                            snippet(locator.text)
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
            .listStyle(.plain)
            .environment(\.layoutDirection, model.isRightToLeft ? .rightToLeft : .leftToRight)
            .overlay { overlay }
            .safeAreaInset(edge: .top) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search in book", text: $query)
                        .focused($focused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onSubmit { model.search(query) }
                    if !query.isEmpty {
                        Button {
                            query = ""
                            model.clearSearch()
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear Search")
                    }
                }
                .padding(10)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .navigationTitle(resultTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done", action: close) }
            .onAppear {
                query = model.searchedQuery
                if query.isEmpty { focused = true }
            }
        }
    }

    private var resultTitle: String {
        if model.searchedQuery.isEmpty { return "Search" }
        let count = model.searchResults.count
        return model.isSearching ? "Searching… \(count)" : "\(count) Result\(count == 1 ? "" : "s")"
    }

    @ViewBuilder
    private var overlay: some View {
        if model.searchResults.isEmpty {
            if model.isSearching {
                ProgressView()
            } else if !model.searchedQuery.isEmpty {
                ContentUnavailableView.search(text: model.searchedQuery)
            }
        }
    }

    /// "…text before **match** text after…"
    private func snippet(_ text: Locator.Text) -> Text {
        let before = String((text.before ?? "").suffix(50)).replacingOccurrences(of: "\n", with: " ")
        let match = (text.highlight ?? "").replacingOccurrences(of: "\n", with: " ")
        let after = String((text.after ?? "").prefix(80)).replacingOccurrences(of: "\n", with: " ")
        return Text("…\(before)") + Text(match).bold().foregroundColor(.orange) + Text("\(after)…")
    }
}

// MARK: - Editing a highlight

struct HighlightEditView: View {
    @State var highlight: Highlight
    let model: ReaderModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(highlight.text)
                        .lineLimit(6)
                        .environment(\.layoutDirection, highlight.text.containsHebrew ? .rightToLeft : .leftToRight)
                }
                Section("Color") {
                    HStack(spacing: 18) {
                        ForEach(HighlightColor.allCases) { color in
                            Button {
                                highlight.color = color
                                model.updateHighlight(highlight)
                            } label: {
                                Circle()
                                    .fill(color.color)
                                    .frame(width: 34, height: 34)
                                    .overlay {
                                        if highlight.color == color {
                                            Image(systemName: "checkmark").font(.headline).foregroundStyle(.black.opacity(0.7))
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(color.rawValue.capitalized)
                        }
                    }
                }
                Section("Note") {
                    TextField("Add a note", text: Binding(
                        get: { highlight.note ?? "" },
                        set: { highlight.note = $0.isEmpty ? nil : $0 }
                    ), axis: .vertical)
                }
                Section {
                    Button("Translate", systemImage: "translate") {
                        let text = highlight.locator?.text ?? Locator.Text(highlight: highlight.text)
                        dismiss()
                        // Wait for this sheet to close before opening the next one.
                        Task {
                            try? await Task.sleep(for: .milliseconds(500))
                            model.translate(text)
                        }
                    }
                    Button("Copy Text", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = highlight.text
                    }
                    Button("Delete Highlight", systemImage: "trash", role: .destructive) {
                        model.deleteHighlight(highlight)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Highlight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .onDisappear {
                // Save the note when the sheet closes.
                if model.annotations.highlights.contains(where: { $0.id == highlight.id }) {
                    model.updateHighlight(highlight)
                }
            }
        }
    }
}
