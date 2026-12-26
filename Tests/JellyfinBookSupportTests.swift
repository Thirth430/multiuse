import XCTest
@testable import UnifiedMedia

final class JellyfinBookSupportTests: XCTestCase {
    func testRecognizesEPUBAndCBZContainersForBooks() {
        XCTAssertEqual(entry(kind: .book, container: "EPUB").readableBookExtension, "epub")
        XCTAssertEqual(entry(kind: .book, container: "zip, CBZ").readableBookExtension, "cbz")
        XCTAssertEqual(entry(kind: .book, container: "zip", pathExtension: "CBZ").readableBookExtension, "cbz")
        XCTAssertEqual(entry(kind: .book, container: "RAR").readableBookExtension, "cbr")
        XCTAssertEqual(entry(kind: .book, container: "rar", pathExtension: "CBR").readableBookExtension, "cbr")
    }

    func testDoesNotOfferReadiumForAudioBooksOrUnknownContainers() {
        XCTAssertNil(entry(kind: .book, container: "m4b").readableBookExtension)
        XCTAssertNil(entry(kind: .book, container: "zip").readableBookExtension)
        XCTAssertNil(entry(kind: .music, container: "epub").readableBookExtension)
    }

    private func entry(kind: MediaKind, container: String, pathExtension: String? = nil) -> JellyfinLibraryEntry {
        JellyfinLibraryEntry(
            id: "server-item",
            title: "Example",
            creator: "Author",
            kind: kind,
            isAlbum: false,
            isArtist: false,
            isPlaylist: false,
            isCollection: false,
            gameSystem: nil,
            container: container,
            pathExtension: pathExtension,
            overview: "",
            durationSeconds: 0,
            resumeSeconds: 0,
            readingProgression: 0,
            lastReadAt: nil,
            lastPlayedAt: nil,
            dateAdded: nil,
            isFavorite: false,
            isPlayable: false,
            imageURL: nil
        )
    }
}
