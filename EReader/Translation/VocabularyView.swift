import SwiftUI

/// Every word and sentence translated while reading. Entries can be sent to
/// Anki one at a time (swipe right) or several at once (Select).
struct VocabularyView: View {
    @Environment(VocabularyStore.self) private var vocabulary
    @Environment(ReaderSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @State private var onlyNew = false
    @State private var selection = Set<UUID>()
    @State private var editMode: EditMode = .inactive

    private var visible: [VocabularyEntry] {
        vocabulary.entries.filter { entry in
            if onlyNew, entry.addedToAnki { return false }
            guard !searchText.isEmpty else { return true }
            return [entry.original, entry.translation, entry.context ?? ""].contains {
                $0.range(of: searchText, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }

    private var newEntries: [VocabularyEntry] { vocabulary.entries.filter { !$0.addedToAnki } }

    var body: some View {
        NavigationStack {
            List(selection: $selection) {
                ForEach(visible) { entry in
                    row(entry)
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                vocabulary.delete([entry.id])
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button("Add to Anki", systemImage: "rectangle.stack.badge.plus") {
                                send([entry.id])
                            }
                            .tint(.blue)
                        }
                }
            }
            .listStyle(.plain)
            .overlay {
                if visible.isEmpty {
                    if !searchText.isEmpty {
                        ContentUnavailableView.search(text: searchText)
                    } else if onlyNew, !vocabulary.entries.isEmpty {
                        ContentUnavailableView(
                            "All in Anki",
                            systemImage: "checkmark.circle",
                            description: Text("Every saved word has been added to Anki.")
                        )
                    } else {
                        ContentUnavailableView(
                            "No Saved Words",
                            systemImage: "character.book.closed",
                            description: Text("Words and sentences you translate while reading are saved here.")
                        )
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Search words")
            .navigationTitle(onlyNew ? "Not in Anki" : "Saved Words")
            .navigationBarTitleDisplayMode(.inline)
            .environment(\.editMode, $editMode)
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) {
                if vocabulary.ankiRemaining > 1 {
                    Text("Sending to Anki… \(vocabulary.ankiRemaining) left")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 8)
                }
            }
            .ankiAlert()
        }
        .preferredColorScheme(settings.values.theme.colorScheme)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if editMode.isEditing {
                Button(selection.count == visible.count ? "Deselect All" : "Select All") {
                    selection = selection.count == visible.count ? [] : Set(visible.map(\.id))
                }
            } else {
                Button("Done") { dismiss() }
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if !editMode.isEditing {
                Menu {
                    Picker("Show", selection: $onlyNew) {
                        Text("All Words").tag(false)
                        Text("Not in Anki").tag(true)
                    }
                    Button("Add All New to Anki (\(newEntries.count))", systemImage: "rectangle.stack.badge.plus") {
                        send(newEntries.map(\.id))
                    }
                    .disabled(newEntries.isEmpty)
                } label: {
                    Label("More", systemImage: onlyNew
                        ? "line.3.horizontal.decrease.circle.fill"
                        : "line.3.horizontal.decrease.circle")
                }
            }
            Button(editMode.isEditing ? "Done" : "Select") {
                withAnimation {
                    editMode = editMode.isEditing ? .inactive : .active
                    selection = []
                }
            }
            .disabled(vocabulary.entries.isEmpty)
        }
        if editMode.isEditing {
            ToolbarItemGroup(placement: .bottomBar) {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    vocabulary.delete(selection)
                    selection = []
                }
                .disabled(selection.isEmpty)
                Spacer()
                Button("Add \(selection.count) to Anki") {
                    // Keep the list's order (newest first).
                    send(visible.map(\.id).filter(selection.contains))
                    selection = []
                    editMode = .inactive
                }
                .disabled(selection.isEmpty)
            }
        }
    }

    private func row(_ entry: VocabularyEntry) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.original)
                    .font(.headline)
                Text(entry.translation)
                    .foregroundStyle(.secondary)
                if let context = entry.context {
                    Text(context)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
                Text(caption(entry))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if entry.addedToAnki {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("In Anki")
            }
        }
        .padding(.vertical, 2)
    }

    private func caption(_ entry: VocabularyEntry) -> String {
        var parts = ["\(entry.source.title) → \(entry.target.title)"]
        if let book = entry.bookTitle { parts.append(book) }
        parts.append(entry.createdAt.formatted(date: .abbreviated, time: .omitted))
        return parts.joined(separator: " · ")
    }

    private func send(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        vocabulary.sendToAnki(ids, settings: settings.values)
    }
}
