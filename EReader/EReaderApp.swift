import SwiftUI

@main
struct EReaderApp: App {
    @State private var library = LibraryStore()
    @State private var settings = ReaderSettings()
    @State private var vocabulary = VocabularyStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(library)
                .environment(settings)
                .environment(vocabulary)
                .task { await library.scan() }
                // Files added with Finder / ifuse while the app was in the background.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { library.scheduleRescan() }
                }
                // "Open in EReader" / Share sheet from other apps, and
                // ereader://anki-added when AnkiMobile has added a card.
                .onOpenURL { url in
                    if url.scheme == "ereader" {
                        if url.host() == "anki-added" { vocabulary.ankiDidAdd() }
                        return
                    }
                    guard url.isFileURL else { return }
                    Task { _ = await library.importFiles([url]) }
                }
        }
    }
}
