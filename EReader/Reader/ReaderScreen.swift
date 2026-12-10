import ReadiumNavigator
import SwiftUI

struct ReaderScreen: View {
    @Environment(LibraryStore.self) private var library
    @Environment(ReaderSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var model: ReaderModel
    @State private var showContents = false
    @State private var showSettings = false
    @State private var showSearch = false
    @State private var sliderValue: Double = 0
    @State private var isScrubbing = false

    init(book: Book) {
        _model = State(initialValue: ReaderModel(book: book))
    }

    private var theme: ReaderTheme { settings.values.theme }

    var body: some View {
        @Bindable var model = model
        ZStack {
            theme.background.ignoresSafeArea()

            switch model.phase {
            case .loading:
                ProgressView().tint(theme.foreground)
            case let .failed(message):
                ContentUnavailableView {
                    Label("Can't Open Book", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Close") { dismiss() }
                }
            case .ready:
                if let navigator = model.navigator {
                    NavigatorContainer(
                        navigator: navigator,
                        onHighlight: { model.highlightSelection() },
                        onTranslate: { model.translateSelection() }
                    )
                    .ignoresSafeArea()
                }
            }

            if case .ready = model.phase, settings.values.showPagesLeft, !model.chromeVisible,
               let left = model.pagesLeftText {
                // Small line in the space under the text, like a printed footer.
                VStack {
                    Spacer()
                    Text(left)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(theme.foreground.opacity(0.45))
                        .padding(.bottom, 10)
                }
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            if model.chromeVisible {
                chrome.transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.chromeVisible)
        .ankiAlert()
        .preferredColorScheme(theme.colorScheme)
        .statusBarHidden(!model.chromeVisible)
        .persistentSystemOverlays(model.chromeVisible ? .automatic : .hidden)
        .task { await model.load(library: library, settings: settings) }
        .onChange(of: settings.values) { model.apply(settings) }
        .onChange(of: model.progress) { if !isScrubbing { sliderValue = model.progress } }
        .onAppear { sliderValue = model.progress }
        .onChange(of: showContents || showSettings || showSearch || isScrubbing) { _, holding in
            model.holdChrome = holding
        }
        .sheet(isPresented: $showContents) {
            ContentsView(model: model) { showContents = false }
                .preferredColorScheme(theme.colorScheme)
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsView(format: model.book.format, direction: $model.direction)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        .sheet(isPresented: $showSearch) {
            SearchView(model: model) { showSearch = false }
                .preferredColorScheme(theme.colorScheme)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $model.translationRequest) { request in
            TranslationView(request: request)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $model.editingHighlight) { highlight in
            HighlightEditView(highlight: highlight, model: model)
                .preferredColorScheme(theme.colorScheme)
                .presentationDetents([.medium])
        }
    }

    // MARK: - Toolbars

    private var chrome: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button {
                    model.close()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("Close Book")

                Text(model.book.title)
                    .font(.headline)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)

                if model.canSearch {
                    Button { showSearch = true } label: { Image(systemName: "magnifyingglass") }
                        .accessibilityLabel("Search in Book")
                }
                Button { model.toggleBookmark() } label: {
                    Image(systemName: model.currentBookmark == nil ? "bookmark" : "bookmark.fill")
                }
                .accessibilityLabel(model.currentBookmark == nil ? "Add Bookmark" : "Remove Bookmark")
                Button { showContents = true } label: { Image(systemName: "list.bullet") }
                    .accessibilityLabel("Contents, Bookmarks and Highlights")
                Button { showSettings = true } label: { Image(systemName: "textformat.size") }
                    .accessibilityLabel("Reading Settings")
            }
            .font(.title3)
            // Bigger tap targets: the close button sits close to the screen edge.
            .buttonStyle(ToolbarButtonStyle())
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(.bar)

            Spacer()

            VStack(spacing: 6) {
                if let chapter = model.chapterTitle, !chapter.isEmpty {
                    Text(chapter).font(.footnote).lineLimit(1).foregroundStyle(.secondary)
                }
                Slider(value: $sliderValue, in: 0 ... 1) { editing in
                    isScrubbing = editing
                    if !editing {
                        Task { await model.seek(to: sliderValue) }
                    }
                }
                // A right-to-left book starts on the right, so its progress bar does too.
                .environment(\.layoutDirection, model.isRightToLeft ? .rightToLeft : .leftToRight)
                if let left = model.pagesLeftText {
                    Text(left)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                HStack {
                    if let position = model.position, let count = model.positionCount {
                        Text("\(position) of \(count)")
                    }
                    Spacer()
                    Text((isScrubbing ? sliderValue : model.progress).formatted(.percent.precision(.fractionLength(0))))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
        }
    }
}

/// Hosts a Readium navigator (a UIKit view controller) inside SwiftUI.
private struct NavigatorContainer: UIViewControllerRepresentable {
    let navigator: UIViewController
    let onHighlight: () -> Void
    let onTranslate: () -> Void

    func makeUIViewController(context: Context) -> NavigatorHostController {
        NavigatorHostController(navigator: navigator)
    }

    func updateUIViewController(_ host: NavigatorHostController, context: Context) {
        host.onHighlight = onHighlight
        host.onTranslate = onTranslate
    }
}

/// Wraps the navigator and receives the custom selection-menu actions, which
/// Readium sends up the responder chain.
final class NavigatorHostController: UIViewController {
    private let navigator: UIViewController
    var onHighlight: (() -> Void)?
    var onTranslate: (() -> Void)?

    init(navigator: UIViewController) {
        self.navigator = navigator
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        addChild(navigator)
        navigator.view.frame = view.bounds
        navigator.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(navigator.view)
        navigator.didMove(toParent: self)
    }

    /// Largest safe-area insets seen so far. Showing or hiding the status bar
    /// changes the safe area, and Readium would re-lay out the page around it,
    /// nudging the text up or down whenever the toolbars toggle. Padding the
    /// navigator back up to the largest insets keeps the page still.
    private var stableInsets = UIEdgeInsets.zero

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        let current = view.safeAreaInsets
        stableInsets.top = max(stableInsets.top, current.top)
        stableInsets.bottom = max(stableInsets.bottom, current.bottom)
        navigator.additionalSafeAreaInsets = UIEdgeInsets(
            top: stableInsets.top - current.top,
            left: 0,
            bottom: stableInsets.bottom - current.bottom,
            right: 0
        )
    }

    @objc func highlightSelection(_ sender: Any?) { onHighlight?() }
    @objc func translateSelection(_ sender: Any?) { onTranslate?() }
}

/// Toolbar icons with a full 44-point tap area.
private struct ToolbarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .foregroundStyle(.tint)
            .opacity(configuration.isPressed ? 0.4 : 1)
    }
}
