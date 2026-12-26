import Foundation
import JellyfinAPI
import XCTest
@testable import UnifiedMedia

@MainActor
final class JellyfinCollectionMappingTests: XCTestCase {
    func testMapsBoxSetToNonPlayableVideoCollection() throws {
        let provider = JellyfinProvider()
        let serverURL = try XCTUnwrap(URL(string: "https://media.example"))
        let item = BaseItemDto(id: "boxset-1", name: "Space Collection", type: .boxSet)
        let entry = try XCTUnwrap(provider.mapEntry(item, serverURL: serverURL))

        XCTAssertEqual(entry.id, "boxset-1")
        XCTAssertEqual(entry.title, "Space Collection")
        XCTAssertEqual(entry.kind, .video)
        XCTAssertTrue(entry.isCollection)
        XCTAssertFalse(entry.isPlayable)
    }

    func testMapsMoviesAsPlayableNonCollections() throws {
        let provider = JellyfinProvider()
        let serverURL = try XCTUnwrap(URL(string: "https://media.example"))
        let item = BaseItemDto(id: "movie-1", name: "A Movie", type: .movie)
        let entry = try XCTUnwrap(provider.mapEntry(item, serverURL: serverURL))

        XCTAssertEqual(entry.kind, .video)
        XCTAssertFalse(entry.isCollection)
        XCTAssertTrue(entry.isPlayable)
    }
}