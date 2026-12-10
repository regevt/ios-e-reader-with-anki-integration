import SwiftUI
import Translation
import UIKit

/// Text the reader asked to translate.
struct TranslationRequest: Identifiable {
    let id = UUID()
    let text: String
    let bookLanguage: String?
    /// The sentence around the text, for the Anki card.
    var context: String?
    var bookTitle: String?

    /// Starting languages: detected source, preferred target (never the same).
    func languages(preferred: TranslationLanguage) -> (source: TranslationLanguage, target: TranslationLanguage) {
        let source = TranslationLanguage.detect(text, bookLanguage: bookLanguage)
        var target = preferred
        if target == source { target = source == .en ? .he : .en }
        return (source, target)
    }
}

/// Translates a selection with Apple's on-device translator and can turn
/// the result into an Anki card.
struct TranslationView: View {
    let request: TranslationRequest
    @Environment(ReaderSettings.self) private var settings
    @Environment(VocabularyStore.self) private var vocabulary
    @Environment(\.dismiss) private var dismiss

    @State private var source: TranslationLanguage = .en
    @State private var target: TranslationLanguage = .en
    @State private var configuration: TranslationSession.Configuration?
    @State private var translated: String?
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var started = false
    @State private var entryID: UUID?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        languagePicker("From", selection: $source)
                        Button {
                            (source, target) = (target, source)
                        } label: {
                            Image(systemName: "arrow.left.arrow.right")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Swap Languages")
                        languagePicker("To", selection: $target)
                    }
                }

                Section(source.title) {
                    textBlock(request.text, language: source)
                    if let context = request.context {
                        Text(context)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .environment(\.layoutDirection, source.isRightToLeft ? .rightToLeft : .leftToRight)
                    }
                }

                Section(target.title) {
                    if let translated {
                        textBlock(translated, language: target)
                    } else if let errorMessage {
                        Text(errorMessage).foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Translating…").foregroundStyle(.secondary)
                        }
                    }
                }

                if let translated {
                    Section {
                        if vocabulary.entry(entryID)?.addedToAnki == true {
                            Label("Added to Anki", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        } else {
                            Button("Add to Anki", systemImage: "rectangle.stack.badge.plus") {
                                if let entryID { vocabulary.sendToAnki([entryID], settings: settings.values) }
                            }
                        }
                        Button("Copy Translation", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = translated
                            notice = "Copied."
                        }
                    } footer: {
                        Text(ankiFooter)
                    }
                }
            }
            .navigationTitle("Translate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button("OK") {}
            }
            .ankiAlert()
        }
        .preferredColorScheme(settings.values.theme.colorScheme)
        .translationTask(configuration) { session in
            await translate(with: session)
        }
        .onAppear(perform: start)
        .onChange(of: source) { restart() }
        .onChange(of: target) {
            settings.values.translateTo = target
            restart()
        }
    }

    private var ankiFooter: String {
        let v = settings.values
        let front = v.ankiTranslationOnFront ? "translation" : "original text"
        let back = v.ankiTranslationOnFront ? "original text" : "translation"
        return "Card: \(front) on the front, \(back) on the back, deck “\(v.ankiDeck)”. Change this in Reading Settings › Translation."
    }

    private func languagePicker(_ title: String, selection: Binding<TranslationLanguage>) -> some View {
        Picker(title, selection: selection) {
            ForEach(TranslationLanguage.allCases) { Text($0.title).tag($0) }
        }
        .labelsHidden()
        .frame(maxWidth: .infinity)
    }

    private func textBlock(_ text: String, language: TranslationLanguage) -> some View {
        Text(text)
            .font(.title3)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, language.isRightToLeft ? .rightToLeft : .leftToRight)
    }

    // MARK: - Translating

    private func start() {
        guard !started else { return }
        started = true
        (source, target) = request.languages(preferred: settings.values.translateTo)
        restart()
    }

    private func restart() {
        guard started else { return }
        translated = nil
        errorMessage = nil
        if source == target {
            translated = request.text
            return
        }
        configuration = TranslationSession.Configuration(
            source: source.localeLanguage,
            target: target.localeLanguage
        )
    }

    private func translate(with session: TranslationSession) async {
        do {
            let response = try await session.translate(request.text)
            translated = response.targetText
            entryID = vocabulary.record(
                original: request.text, translation: response.targetText, source: source,
                target: target, context: request.context, bookTitle: request.bookTitle
            )
        } catch {
            errorMessage = "Couldn't translate: \(error.localizedDescription)\n\nIf the language isn't downloaded yet, add it in Settings › Apps › Translate › Downloaded Languages."
        }
    }
}

/// Shows the store's Anki error (for example, AnkiMobile isn't installed).
private struct AnkiAlert: ViewModifier {
    @Environment(VocabularyStore.self) private var vocabulary

    func body(content: Content) -> some View {
        content.alert(
            vocabulary.ankiMessage ?? "",
            isPresented: Binding(
                get: { vocabulary.ankiMessage != nil },
                set: { if !$0 { vocabulary.ankiMessage = nil } }
            )
        ) {
            Button("OK") {}
        }
    }
}

extension View {
    func ankiAlert() -> some View { modifier(AnkiAlert()) }
}
