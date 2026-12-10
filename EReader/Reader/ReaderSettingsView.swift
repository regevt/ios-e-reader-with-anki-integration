import SwiftUI

struct ReaderSettingsView: View {
    let format: BookFormat
    @Binding var direction: TextDirection
    @Environment(ReaderSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section {
                    Picker("Theme", selection: $settings.values.theme) {
                        ForEach(ReaderTheme.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }

                if format == .epub {
                    epubSections(settings: $settings.values)
                } else if format == .cbz {
                    comicSections(settings: $settings.values)
                } else {
                    Section("Layout") {
                        Toggle("Continuous Scrolling", isOn: $settings.values.pdfScroll)
                    }
                }

                Section {
                    Toggle("Pages Left on Page", isOn: $settings.values.showPagesLeft)
                } footer: {
                    Text("Shows how many pages are left in the chapter (in the book, for PDFs and comics) at the bottom of the page.")
                }

                translationSection(settings: $settings.values)

                Section {
                    Button("Reset to Defaults", role: .destructive) { settings.reset() }
                }
            }
            .navigationTitle("Reading Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        // A sheet doesn't pick up the reader's color scheme change while it's
        // open, so it applies the theme itself.
        .preferredColorScheme(settings.values.theme.colorScheme)
    }

    @ViewBuilder
    private func epubSections(settings values: Binding<ReaderSettings.Values>) -> some View {
        Section("Text") {
            HStack {
                Text("Size")
                Spacer()
                Button { step(values.fontSize, by: -0.1, in: ReaderSettings.fontSizeRange) } label: {
                    Image(systemName: "textformat.size.smaller")
                }
                .buttonStyle(.bordered)
                Text(values.wrappedValue.fontSize.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit()
                    .frame(minWidth: 52)
                Button { step(values.fontSize, by: 0.1, in: ReaderSettings.fontSizeRange) } label: {
                    Image(systemName: "textformat.size.larger")
                }
                .buttonStyle(.bordered)
            }

            Picker("Font", selection: values.font) {
                ForEach(ReaderFont.allCases) { font in
                    Text(font.title)
                        .font(font.family.map { .custom($0.rawValue, size: 17) } ?? .body)
                        .tag(font)
                }
            }
        }

        Section {
            Toggle("Publisher's Formatting", isOn: values.publisherStyles)
            Group {
                LabeledSlider(title: "Line Spacing", value: values.lineHeight, range: ReaderSettings.lineHeightRange, step: 0.1) {
                    $0.formatted(.number.precision(.fractionLength(1)))
                }
                Toggle("Justify Text", isOn: values.justify)
                Toggle("Hyphenation", isOn: values.hyphenate)
            }
            .disabled(values.wrappedValue.publisherStyles)
        } header: {
            Text("Paragraphs")
        } footer: {
            if values.wrappedValue.publisherStyles {
                Text("Turn off Publisher's Formatting to change line spacing, alignment and hyphenation.")
            }
        }

        Section("Page") {
            LabeledSlider(title: "Margins", value: values.pageMargins, range: ReaderSettings.marginRange, step: 0.25) {
                $0.formatted(.number.precision(.fractionLength(2)))
            }
            Picker("Page Turning", selection: values.scroll) {
                Text("Pages").tag(false)
                Text("Scroll").tag(true)
            }
            .pickerStyle(.segmented)
        }

        Section {
            Picker("Text Direction", selection: $direction) {
                ForEach(TextDirection.allCases) { Text($0.title).tag($0) }
            }
        } footer: {
            Text("Hebrew books are laid out right to left automatically. Change this only if a book shows the wrong way. Applies to this book only.")
        }
    }

    @ViewBuilder
    private func comicSections(settings values: Binding<ReaderSettings.Values>) -> some View {
        Section {
            Picker("Two Pages Side by Side", selection: values.comicSpread) {
                Text("When Wide Enough").tag("auto")
                Text("Never").tag("never")
                Text("Always").tag("always")
            }
        } header: {
            Text("Layout")
        } footer: {
            Text("\"When Wide Enough\" shows two pages on an iPad or an iPhone held sideways.")
        }

        Section {
            Picker("Reading Direction", selection: $direction) {
                Text("Automatic").tag(TextDirection.automatic)
                Text("Left to Right").tag(TextDirection.leftToRight)
                Text("Right to Left (Manga)").tag(TextDirection.rightToLeft)
            }
        } footer: {
            Text("Automatic uses the direction the comic declares, or left to right. Applies to this comic only.")
        }
    }

    @ViewBuilder
    private func translationSection(settings values: Binding<ReaderSettings.Values>) -> some View {
        Section {
            Picker("Translate To", selection: values.translateTo) {
                ForEach(TranslationLanguage.allCases) { Text($0.title).tag($0) }
            }
            Picker("Card Front", selection: values.ankiTranslationOnFront) {
                Text("Translation").tag(true)
                Text("Original Text").tag(false)
            }
            Toggle("Include Sentence", isOn: values.ankiIncludeSentence)
            LabeledContent("Anki Deck") {
                TextField("Default", text: values.ankiDeck)
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
            LabeledContent("Note Type") {
                TextField("Basic", text: values.ankiNoteType)
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
        } header: {
            Text("Translation & Anki")
        } footer: {
            Text("Select text and choose Translate. “Add to Anki” needs AnkiMobile; the deck and note type must already exist there, and the note type needs fields named Front and Back. With Include Sentence, the sentence the word came from goes under the original text, with the word in bold.")
        }
    }

    private func step(_ value: Binding<Double>, by delta: Double, in range: ClosedRange<Double>) {
        let next = ((value.wrappedValue + delta) * 10).rounded() / 10
        value.wrappedValue = min(max(next, range.lowerBound), range.upperBound)
    }
}

private struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value)).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range, step: step)
        }
    }
}
