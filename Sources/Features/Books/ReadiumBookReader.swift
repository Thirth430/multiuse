import Observation
import ReadiumNavigator
import ReadiumShared
import ReadiumStreamer
import SwiftUI
import UIKit
import ImageIO

private extension FontFamily {
    static let fastSerif: FontFamily = "Fast Serif"
}

private struct SavedReadingBookmark: Codable, Identifiable {
    var id: String
    var label: String
    var locatorJSON: String
}

@MainActor
@Observable
private final class ReadiumReaderSession {
    var publication: Publication?
    var cbrPages: [CBRArchivePage]?
    var tableOfContents: [ReadiumShared.Link] = []
    var errorMessage: String?
    var currentLocator: Locator?

    @ObservationIgnored fileprivate let item: MediaLibraryRecord
    @ObservationIgnored fileprivate let fileURL: URL
    @ObservationIgnored fileprivate let persistenceKey: String?

    init(item: MediaLibraryRecord, fileURL: URL? = nil, persistenceKey: String? = nil) {
        self.item = item
        self.fileURL = fileURL ?? item.localURL
        self.persistenceKey = persistenceKey
    }

    var bookmarks: [SavedReadingBookmark] {
        let data = persistenceKey.flatMap { UserDefaults.standard.data(forKey: "\($0).bookmarks") }
            ?? item.readingBookmarksData
        guard let data else { return [] }
        return (try? JSONDecoder().decode([SavedReadingBookmark].self, from: data)) ?? []
    }

    func open() async {
        guard publication == nil, cbrPages == nil else { return }
        errorMessage = nil
        do {
            if fileURL.pathExtension.lowercased() == "cbr" {
                cbrPages = try await CBRArchiveReader.pages(at: fileURL)
                currentLocator = savedLocator
                return
            }
            guard let fileURL = FileURL(url: self.fileURL) else {
                throw ReaderError.invalidFileURL
            }
            let httpClient = DefaultHTTPClient()
            let assetRetriever = AssetRetriever(httpClient: httpClient)
            let opener = PublicationOpener(
                parser: DefaultPublicationParser(
                    httpClient: httpClient,
                    assetRetriever: assetRetriever,
                    pdfFactory: DefaultPDFDocumentFactory()
                )
            )
            let asset = try await assetRetriever.retrieve(url: fileURL).get()
            let publication = try await opener.open(asset: asset, allowUserInteraction: false).get()
            guard !publication.isRestricted else { throw ReaderError.protectedPublication }

            self.publication = publication
            self.currentLocator = savedLocator
            self.tableOfContents = (try? await publication.tableOfContents().get()) ?? []
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func update(location: Locator) {
        currentLocator = location
        let locatorJSON = try? location.jsonString()
        if let persistenceKey {
            UserDefaults.standard.set(locatorJSON, forKey: "\(persistenceKey).locator")
        } else {
            item.readingLocatorJSON = locatorJSON
        }
        if let progression = location.locations.totalProgression {
            let boundedProgress = min(max(progression, 0), 1)
            if let persistenceKey {
                UserDefaults.standard.set(boundedProgress, forKey: "\(persistenceKey).progression")
            } else {
                item.readingProgression = boundedProgress
            }
        }
        if persistenceKey == nil { item.lastOpenedAt = .now }
        else if let persistenceKey { UserDefaults.standard.set(Date.now, forKey: "\(persistenceKey).lastOpenedAt") }
    }

    func addBookmark() {
        guard let currentLocator, let locatorJSON = try? currentLocator.jsonString() else { return }
        var saved = bookmarks
        guard !saved.contains(where: { $0.locatorJSON == locatorJSON }) else { return }
        saved.insert(
            SavedReadingBookmark(
                id: UUID().uuidString,
                label: currentLocator.title ?? "Page \(saved.count + 1)",
                locatorJSON: locatorJSON
            ),
            at: 0
        )
        saveBookmarks(saved)
    }

    func removeBookmarks(at offsets: IndexSet) {
        var saved = bookmarks
        for index in offsets.sorted(by: >) where saved.indices.contains(index) {
            saved.remove(at: index)
        }
        saveBookmarks(saved)
    }

    func locator(for bookmark: SavedReadingBookmark) -> Locator? {
        try? Locator(jsonString: bookmark.locatorJSON)
    }

    private var savedLocator: Locator? {
        let json = persistenceKey.flatMap { UserDefaults.standard.string(forKey: "\($0).locator") }
            ?? item.readingLocatorJSON
        guard let json else { return nil }
        return try? Locator(jsonString: json)
    }

    private func saveBookmarks(_ saved: [SavedReadingBookmark]) {
        let data = saved.isEmpty ? nil : try? JSONEncoder().encode(saved)
        if let persistenceKey {
            UserDefaults.standard.set(data, forKey: "\(persistenceKey).bookmarks")
        } else {
            item.readingBookmarksData = data
        }
    }

    private enum ReaderError: LocalizedError {
        case invalidFileURL
        case protectedPublication

        var errorDescription: String? {
            switch self {
            case .invalidFileURL: "This book file could not be opened. Download or import it again and retry."
            case .protectedPublication: "This publication is protected, and no compatible license is configured."
            }
        }
    }
}

struct ReadiumBookReader: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var session: ReadiumReaderSession
    @State private var navigator: EPUBNavigatorViewController?
    @AppStorage("reader.fontChoice") private var fontChoice = "system"
    @AppStorage("reader.fontSize") private var fontSize = 100.0
    @AppStorage("reader.colorTheme") private var readingThemeRawValue = "light"
    @State private var showingContents = false
    @State private var showingBookmarks = false
    @State private var showingSearch = false
    @State private var comicNavigationRequest: Locator?
    @State private var navigationError: String?
    private let onReadingProgressChange: ((Double) -> Void)?

    init(
        item: MediaLibraryRecord,
        fileURL: URL? = nil,
        persistenceKey: String? = nil,
        onReadingProgressChange: ((Double) -> Void)? = nil
    ) {
        _session = State(initialValue: ReadiumReaderSession(item: item, fileURL: fileURL, persistenceKey: persistenceKey))
        self.onReadingProgressChange = onReadingProgressChange
    }

    var body: some View {
        NavigationStack {
            Group {
                if let cbrPages = session.cbrPages {
                    ComicPageReader(
                        publication: nil,
                        cbrFileURL: session.fileURL,
                        cbrPages: cbrPages,
                        item: session.item,
                        initialLocation: session.currentLocator,
                        navigationRequest: comicNavigationRequest,
                        theme: readingTheme
                    ) { updateReadingLocation($0) }
                } else if let publication = session.publication {
                    if publication.conforms(to: .divina) {
                        ComicPageReader(
                            publication: publication,
                            cbrFileURL: nil,
                            cbrPages: [],
                            item: session.item,
                            initialLocation: session.currentLocator,
                            navigationRequest: comicNavigationRequest,
                            theme: readingTheme
                        ) { updateReadingLocation($0) }
                    } else {
                        ReadiumNavigatorContainer(
                            publication: publication,
                            initialLocation: session.currentLocator,
                            fontFamily: selectedFontFamily,
                            fontSize: fontSize,
                            theme: readingTheme,
                            onLocationChange: updateReadingLocation,
                            onError: { navigationError = $0.localizedDescription },
                            onReady: { navigator = $0 }
                        )
                        .ignoresSafeArea(edges: .bottom)
                    }
                } else if let error = session.errorMessage {
                    ContentUnavailableView {
                        Label("Unable to open this book", systemImage: "book.closed")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Try again") { Task { await session.open() } }
                        Button("Done") { dismiss() }
                    }
                } else {
                    ProgressView("Opening book…")
                        .tint(.blue)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(readingTheme.backgroundColor.color)
            .navigationTitle("Reader")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if session.publication?.conforms(to: .epub) == true {
                        Button { showingContents = true } label: {
                            Image(systemName: "list.bullet")
                        }
                        .accessibilityLabel("Table of contents")
                    }
                    if let publication = session.publication, publication.isSearchable, navigator != nil {
                        Button { showingSearch = true } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .accessibilityLabel("Search book")
                    }
                    Menu {
                        Button("Add bookmark", systemImage: "bookmark") {
                            session.addBookmark()
                            persistReadingState()
                        }
                        Button("Bookmarks", systemImage: "bookmark.fill") { showingBookmarks = true }
                        Divider()
                        if session.publication?.conforms(to: .epub) == true {
                            Picker("Font", selection: $fontChoice) {
                                Text("System serif").tag("system")
                                Text("Fast Serif").tag("fast")
                            }
                        }
                        Picker("Page theme", selection: $readingThemeRawValue) {
                            Text("Light").tag("light")
                            Text("Sepia").tag("sepia")
                            Text("Dark").tag("dark")
                        }
                        if session.publication?.conforms(to: .epub) == true {
                            Divider()
                            Button("Smaller text", systemImage: "textformat.size.smaller") { fontSize = max(80, fontSize - 10) }
                            Button("Larger text", systemImage: "textformat.size.larger") { fontSize = min(180, fontSize + 10) }
                        }
                    } label: {
                        Image(systemName: "textformat.size")
                    }
                    .accessibilityLabel("Reading settings and bookmarks")
                }
            }
            .sheet(isPresented: $showingContents) { contentsSheet }
            .sheet(isPresented: $showingBookmarks) { bookmarksSheet }
            .sheet(isPresented: $showingSearch) {
                if let publication = session.publication, publication.isSearchable, let navigator {
                    ReadiumSearchSheet(publication: publication) { locator in
                        await navigator.go(to: locator)
                    }
                }
            }
            .alert("Reader error", isPresented: Binding(
                get: { navigationError != nil },
                set: { if !$0 { navigationError = nil } }
            )) {
                Button("OK", role: .cancel) { navigationError = nil }
            } message: {
                Text(navigationError ?? "The reader encountered a problem.")
            }
        }
        .task { await session.open() }
        .preferredColorScheme(readingTheme == .dark ? .dark : .light)
    }

    private var readingTheme: Theme {
        Theme(rawValue: readingThemeRawValue) ?? .light
    }

    private var selectedFontFamily: FontFamily {
        fontChoice == "fast" ? .fastSerif : .serif
    }

    private func updateReadingLocation(_ location: Locator) {
        session.update(location: location)
        persistReadingState()
        if let progression = location.locations.totalProgression {
            onReadingProgressChange?(min(max(progression, 0), 1))
        }
    }

    private func persistReadingState() {
        guard session.persistenceKey == nil else { return }
        do { try modelContext.save() }
        catch { navigationError = "Your reading position or bookmarks could not be saved: \(error.localizedDescription)" }
    }

    private var contentsSheet: some View {
        NavigationStack {
            List(Array(session.tableOfContents.enumerated()), id: \.offset) { _, link in
                Button(link.title ?? link.href) {
                    Task { _ = await navigator?.go(to: link); showingContents = false }
                }
                .foregroundStyle(.primary)
            }
            .overlay {
                if session.tableOfContents.isEmpty {
                    ContentUnavailableView("No table of contents", systemImage: "list.bullet")
                }
            }
            .navigationTitle("Contents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { showingContents = false } } }
        }
        .presentationDetents([.medium, .large])
    }

    private var bookmarksSheet: some View {
        NavigationStack {
            List {
                ForEach(session.bookmarks) { bookmark in
                    Button(bookmark.label) {
                        if let locator = session.locator(for: bookmark) {
                            if let navigator {
                                Task { _ = await navigator.go(to: locator); showingBookmarks = false }
                            } else {
                                comicNavigationRequest = locator
                                showingBookmarks = false
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                }
                .onDelete { offsets in
                    session.removeBookmarks(at: offsets)
                    persistReadingState()
                }
            }
            .overlay {
                if session.bookmarks.isEmpty {
                    ContentUnavailableView("No bookmarks yet", systemImage: "bookmark")
                }
            }
            .navigationTitle("Bookmarks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { showingBookmarks = false } }
            }
            .listStyle(.insetGrouped)
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ReadiumSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    let publication: Publication
    let onSelect: (Locator) async -> Bool

    @State private var query = ""
    @State private var searchRequestID = 0
    @State private var results: [Locator] = []
    @State private var hasSearched = false
    @State private var isSearching = false
    @State private var isNavigating = false
    @State private var searchError: String?

    init(publication: Publication, onSelect: @escaping (Locator) async -> Bool) {
        self.publication = publication
        self.onSelect = onSelect
    }

    var body: some View {
        NavigationStack {
            List {
                if isSearching {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Searching book…").font(.system(size: 13, design: .rounded)).foregroundStyle(.secondary)
                    }
                }
                ForEach(Array(results.enumerated()), id: \.offset) { _, locator in
                    Button {
                        Task {
                            isNavigating = true
                            let didNavigate = await onSelect(locator)
                            isNavigating = false
                            if didNavigate { dismiss() }
                            else { searchError = "The reader could not open this match. Try another result." }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(locator.title ?? "Search match")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(.primary).lineLimit(1)
                            Text(snippet(for: locator))
                                .font(.system(size: 12, design: .rounded))
                                .foregroundStyle(.secondary).lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open match in \(locator.title ?? "book")")
                    .disabled(isNavigating)
                }
                if hasSearched && !isSearching && results.isEmpty && searchError == nil {
                    ContentUnavailableView("No matches", systemImage: "magnifyingglass", description: Text("Try a different word or phrase."))
                }
                if let searchError {
                    ContentUnavailableView("Search failed", systemImage: "exclamationmark.magnifyingglass", description: Text(searchError))
                }
                if !hasSearched && !isSearching {
                    ContentUnavailableView("Search this book", systemImage: "text.magnifyingglass", description: Text("Enter a word or phrase to find it in this publication."))
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, prompt: "Search this book")
            .onSubmit(of: .search) { searchRequestID += 1 }
            .navigationTitle("Search Book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Search", systemImage: "magnifyingglass") { searchRequestID += 1 }
                        .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task(id: searchRequestID) {
            guard searchRequestID > 0 else { return }
            await search(requestID: searchRequestID)
        }
    }

    private func search(requestID: Int) async {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedQuery.isEmpty else {
            if searchRequestID == requestID {
                results = []
                hasSearched = false
                isSearching = false
                searchError = nil
            }
            return
        }
        results = []
        searchError = nil
        hasSearched = true
        isSearching = true
        defer {
            if searchRequestID == requestID { isSearching = false }
        }

        switch await publication.search(query: normalizedQuery) {
        case .failure(let error):
            guard !Task.isCancelled, searchRequestID == requestID else { return }
            searchError = error.localizedDescription
        case .success(let iterator):
            var matches: [Locator] = []
            while !Task.isCancelled, searchRequestID == requestID {
                switch await iterator.next() {
                case .failure(let error):
                    guard !Task.isCancelled, searchRequestID == requestID else { return }
                    searchError = "Search stopped after \(matches.count) results: \(error.localizedDescription)"
                    results = matches
                    return
                case .success(let page):
                    guard !Task.isCancelled, searchRequestID == requestID else { return }
                    guard let page else {
                        results = matches
                        return
                    }
                    matches.append(contentsOf: page.locators)
                    results = matches
                }
            }
        }
    }

    private func snippet(for locator: Locator) -> AttributedString {
        let text = locator.text
        var snippet = AttributedString()
        if let before = text.before { snippet += AttributedString(before) }
        if let highlight = text.highlight {
            var emphasized = AttributedString(highlight)
            emphasized.font = .body.bold()
            snippet += emphasized
        }
        if let after = text.after { snippet += AttributedString(after) }
        return snippet.characters.isEmpty ? AttributedString("No text preview available.") : snippet
    }
}

private struct ComicPageReader: View {
    private static let maximumPageSourceBytes: UInt64 = 128 * 1_024 * 1_024

    let publication: Publication?
    let cbrFileURL: URL?
    let cbrPages: [CBRArchivePage]
    let item: MediaLibraryRecord
    let initialLocation: Locator?
    let navigationRequest: Locator?
    let theme: Theme
    let onLocationChange: (Locator) -> Void

    @State private var pageIndex = 0
    @State private var pageImage: UIImage?
    @State private var errorMessage: String?
    @State private var canRetryPage = true
    @State private var didRestoreLocation = false
    @State private var retryToken = 0

    private var pages: [ReadiumShared.Link] { publication?.readingOrder ?? [] }
    private var pageCount: Int { cbrFileURL == nil ? pages.count : cbrPages.count }

    var body: some View {
        ZStack {
            theme.backgroundColor.color.ignoresSafeArea()
            if let pageImage {
                Image(uiImage: pageImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("Could not open comic page", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                } actions: {
                    if canRetryPage {
                        Button("Try again") { retryToken += 1 }
                    }
                }
                .foregroundStyle(theme == .dark ? Color.white : Color.primary)
            } else {
                ProgressView("Loading page…")
                    .tint(theme == .dark ? Color.white : Color.black)
                    .foregroundStyle(theme == .dark ? Color.white : Color.black)
            }
            VStack {
                Spacer()
                HStack {
                    Button { pageIndex = max(0, pageIndex - 1) } label: {
                        Image(systemName: "chevron.left").frame(width: 46, height: 46)
                    }
                    .accessibilityLabel("Previous page")
                    .disabled(pageIndex == 0)
                    Spacer()
                    Text(pageCount == 0 ? "0 / 0" : "\(pageIndex + 1) / \(pageCount)")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                    Spacer()
                    Button { pageIndex = min(pageCount - 1, pageIndex + 1) } label: {
                        Image(systemName: "chevron.right").frame(width: 46, height: 46)
                    }
                    .accessibilityLabel("Next page")
                    .disabled(pageIndex >= pageCount - 1)
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme == .dark ? Color.white : Color.black)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.bottom, 14)
            }
        }
        .task {
            guard !didRestoreLocation else { return }
            didRestoreLocation = true
            if let initialLocation { restore(initialLocation) }
        }
        .onChange(of: navigationRequest?.href.url.absoluteString) { _, _ in
            if let navigationRequest { restore(navigationRequest) }
        }
        .task(id: "\(pageIndex)-\(retryToken)") { await loadCurrentPage() }
        .gesture(DragGesture(minimumDistance: 30).onEnded { value in
            let horizontal = value.translation.width
            guard pageIndex >= 0, pageIndex < pageCount,
                  abs(horizontal) > abs(value.translation.height), abs(horizontal) > 40 else { return }
            if horizontal < 0 {
                pageIndex = min(pageCount - 1, pageIndex + 1)
            } else {
                pageIndex = max(0, pageIndex - 1)
            }
        })
    }

    @MainActor
    private func loadCurrentPage() async {
        let requestedPageIndex = pageIndex
        guard requestedPageIndex >= 0, requestedPageIndex < pageCount else {
            errorMessage = "This comic archive contains no readable image pages."
            return
        }
        pageImage = nil
        errorMessage = nil
        canRetryPage = true
        do {
            let data: Data
            let href: AnyURL
            let mediaType: MediaType
            let title: String?
            if let cbrFileURL {
                let entry = cbrPages[requestedPageIndex]
                data = try await CBRArchiveReader.page(at: cbrFileURL, entry: entry)
                href = AnyURL(url: URL(string: "unifiedmedia-cbr://page/\(entry.index)")!)
                mediaType = entry.mediaType
                title = entry.filename
            } else {
                guard let publication, pages.indices.contains(requestedPageIndex),
                      let resource = publication.get(pages[requestedPageIndex]) else {
                    throw ComicReaderError.missingPage
                }
                let estimatedLength = await (try? resource.estimatedLength().get()).flatMap { $0 }
                if let estimatedLength, estimatedLength > Self.maximumPageSourceBytes {
                    throw ComicReaderError.pageTooLarge
                }
                data = try await resource.read().get()
                guard let pageMediaType = pages[requestedPageIndex].mediaType else { throw ComicReaderError.unsupportedPage }
                href = pages[requestedPageIndex].url()
                mediaType = pageMediaType
                title = pages[requestedPageIndex].title
            }
            guard !Task.isCancelled, pageIndex == requestedPageIndex else { return }
            guard UInt64(data.count) <= Self.maximumPageSourceBytes else {
                throw ComicReaderError.pageTooLarge
            }
            guard let imageSource = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(
                    imageSource,
                    0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: 2800,
                        kCGImageSourceShouldCacheImmediately: true,
                    ] as CFDictionary
                  ) else {
                throw ComicReaderError.unsupportedPage
            }
            pageImage = UIImage(cgImage: image)
            let progression = Double(requestedPageIndex + 1) / Double(max(1, pageCount))
            let locator = Locator(
                href: href,
                mediaType: mediaType,
                title: title,
                locations: .init(totalProgression: progression, position: requestedPageIndex + 1)
            )
            item.readingLocatorJSON = try? locator.jsonString()
            item.readingProgression = progression
            item.lastOpenedAt = .now
            onLocationChange(locator)
        } catch {
            guard !Task.isCancelled, pageIndex == requestedPageIndex else { return }
            errorMessage = error.localizedDescription
            if cbrFileURL != nil || ((error as? ComicReaderError).map { $0 == .pageTooLarge } ?? false) {
                canRetryPage = false
            }
        }
    }

    private func restore(_ locator: Locator) {
        if cbrFileURL != nil {
            guard let index = cbrPages.firstIndex(where: { "unifiedmedia-cbr://page/\($0.index)" == locator.href.string }) else { return }
            pageIndex = index
        } else if let index = pages.firstIndex(where: { $0.url().url.absoluteString == locator.href.url.absoluteString }) {
            pageIndex = index
        }
    }

    private enum ComicReaderError: LocalizedError, Equatable {
        case missingPage
        case pageTooLarge
        case unsupportedPage

        var errorDescription: String? {
            switch self {
            case .missingPage: "Readium could not find this page in the archive."
            case .pageTooLarge: "This comic page is too large to decode safely. Try a lower-resolution copy of the archive."
            case .unsupportedPage: "This comic page has no supported image type."
            }
        }
    }
}

private struct ReadiumNavigatorContainer: UIViewControllerRepresentable {
    let publication: Publication
    let initialLocation: Locator?
    let fontFamily: FontFamily
    let fontSize: Double
    let theme: Theme
    let onLocationChange: (Locator) -> Void
    let onError: (NavigatorError) -> Void
    let onReady: (EPUBNavigatorViewController) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onLocationChange: onLocationChange, onError: onError, onReady: onReady)
    }

    func makeUIViewController(context: Context) -> UIViewController {
        var preferences = EPUBPreferences()
        preferences.fontFamily = fontFamily
        preferences.fontSize = fontSize
        preferences.theme = theme
        preferences.publisherStyles = false

        let config = EPUBNavigatorViewController.Configuration(
            preferences: preferences,
            fontFamilyDeclarations: Self.fastFontDeclarations
        )

        do {
            let controller = try EPUBNavigatorViewController(
                publication: publication,
                initialLocation: initialLocation,
                config: config
            )
            controller.delegate = context.coordinator
            context.coordinator.navigator = controller
            context.coordinator.appliedFontFamily = fontFamily
            context.coordinator.appliedFontSize = fontSize
            context.coordinator.appliedTheme = theme
            Task { @MainActor in onReady(controller) }
            return controller
        } catch {
            let controller = UIViewController()
            controller.view.backgroundColor = .systemBackground
            let label = UILabel()
            label.text = "This publication could not be displayed: \(error.localizedDescription)"
            label.numberOfLines = 0
            label.textAlignment = .center
            label.translatesAutoresizingMaskIntoConstraints = false
            controller.view.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor, constant: 24),
                label.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor, constant: -24),
                label.centerYAnchor.constraint(equalTo: controller.view.centerYAnchor),
            ])
            return controller
        }
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        context.coordinator.onLocationChange = onLocationChange
        context.coordinator.onError = onError
        context.coordinator.onReady = onReady
        guard let navigator = uiViewController as? EPUBNavigatorViewController else { return }
        guard context.coordinator.appliedFontFamily != fontFamily
                || context.coordinator.appliedFontSize != fontSize
                || context.coordinator.appliedTheme != theme else { return }

        var preferences = EPUBPreferences()
        preferences.fontFamily = fontFamily
        preferences.fontSize = fontSize
        preferences.theme = theme
        preferences.publisherStyles = false
        navigator.submitPreferences(preferences)
        context.coordinator.appliedFontFamily = fontFamily
        context.coordinator.appliedFontSize = fontSize
        context.coordinator.appliedTheme = theme
    }

    private static var fastFontDeclarations: [AnyHTMLFontFamilyDeclaration] {
        guard
            let url = Bundle.main.url(forResource: "Fast_Serif", withExtension: "ttf"),
            let file = FileURL(url: url)
        else { return [] }

        return [
            CSSFontFamilyDeclaration(
                fontFamily: .fastSerif,
                fontFaces: [CSSFontFace(file: file)]
            ).eraseToAnyHTMLFontFamilyDeclaration(),
        ]
    }

    @MainActor
    final class Coordinator: NSObject, EPUBNavigatorDelegate {
        weak var navigator: EPUBNavigatorViewController?
        var onLocationChange: (Locator) -> Void
        var onError: (NavigatorError) -> Void
        var onReady: (EPUBNavigatorViewController) -> Void
        var appliedFontFamily: FontFamily?
        var appliedFontSize: Double?
        var appliedTheme: Theme?

        init(
            onLocationChange: @escaping (Locator) -> Void,
            onError: @escaping (NavigatorError) -> Void,
            onReady: @escaping (EPUBNavigatorViewController) -> Void
        ) {
            self.onLocationChange = onLocationChange
            self.onError = onError
            self.onReady = onReady
        }

        func navigator(_ navigator: ReadiumNavigator.Navigator, locationDidChange locator: Locator) {
            onLocationChange(locator)
        }

        func navigator(_ navigator: ReadiumNavigator.Navigator, presentError error: NavigatorError) {
            onError(error)
        }
    }
}
