import SwiftUI

struct JellyfinLibrarySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(JellyfinProvider.self) private var jellyfin
    let onPlaybackStarted: (MediaKind) -> Void
    @State private var filter = "all"
    @State private var favoritesOnly = false
    @State private var collectionsOnly = false
    @State private var selectedEntry: JellyfinLibraryEntry?

    private var visibleItems: [JellyfinLibraryEntry] {
        let typeFiltered = filter == "all" ? jellyfin.entries : jellyfin.entries.filter { $0.kind.rawValue == filter }
        let collectionFiltered = collectionsOnly ? typeFiltered.filter(\.isCollection) : typeFiltered
        return favoritesOnly ? collectionFiltered.filter(\.isFavorite) : collectionFiltered
    }

    private var collectionFilterAvailable: Bool {
        filter == "all" || filter == MediaKind.video.rawValue
    }

    private var collectionCount: Int {
        jellyfin.entries.filter { $0.isCollection && (filter == "all" || $0.kind.rawValue == filter) }.count
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("Media type", selection: $filter) {
                    Text("All").tag("all")
                    Text("Music").tag(MediaKind.music.rawValue)
                    Text("Video").tag(MediaKind.video.rawValue)
                    Text("Books").tag(MediaKind.book.rawValue)
                    Text("Games").tag(MediaKind.game.rawValue)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                HStack(spacing: 8) {
                    filterChip(
                        title: favoritesOnly ? "Showing favorites" : "Favorites only",
                        symbol: favoritesOnly ? "heart.fill" : "heart",
                        isSelected: favoritesOnly
                    ) { favoritesOnly.toggle() }

                    if collectionFilterAvailable {
                        filterChip(
                            title: "Collections · \(collectionCount)",
                            symbol: "rectangle.stack",
                            isSelected: collectionsOnly
                        ) { collectionsOnly.toggle() }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)

                if jellyfin.isLoading && jellyfin.entries.isEmpty {
                    ProgressView("Loading server library…").tint(MediaPalette.accent).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if visibleItems.isEmpty {
                    ContentUnavailableView(
                        emptyTitle,
                        systemImage: collectionsOnly ? "rectangle.stack" : (favoritesOnly ? "heart" : "server.rack"),
                        description: Text(emptyDescription)
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 9) {
                            ForEach(visibleItems) { item in
                                JellyfinEntryRow(item: item) { selectedEntry = item }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.top, 12)
            .background(MediaPalette.background)
            .navigationTitle(jellyfin.connectedServerName ?? "Jellyfin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { Task { await jellyfin.refreshLibrary() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(jellyfin.isLoading)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .overlay(alignment: .bottom) {
                if let error = jellyfin.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.white)
                        .padding(12).frame(maxWidth: .infinity).background(.red.opacity(0.85))
                }
            }
            .sheet(item: $selectedEntry) { item in
                JellyfinEntryDetailSheet(item: item) { onPlaybackStarted(item.kind) }
            }
            .onChange(of: filter) { _, value in
                if value != "all" && value != MediaKind.video.rawValue {
                    collectionsOnly = false
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var emptyTitle: String {
        if collectionsOnly { return "No matching collections" }
        return favoritesOnly ? "No server favorites" : "No matching server items"
    }

    private var emptyDescription: String {
        if collectionsOnly { return "Turn off Collections or Favorites, or refresh the Jellyfin library to see other server items." }
        return favoritesOnly ? "Favorite a Jellyfin item or choose another media filter." : "Try another media filter or refresh the Jellyfin library."
    }

    private func filterChip(title: String, symbol: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(isSelected ? MediaPalette.background : MediaPalette.accent)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(isSelected ? MediaPalette.accent : MediaPalette.surface, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
    }
}
