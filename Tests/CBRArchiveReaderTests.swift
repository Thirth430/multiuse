import Foundation
import XCTest
@testable import UnifiedMedia

final class CBRArchiveReaderTests: XCTestCase {
    func testPageBufferRejectsChunkBeyondConfiguredLimitWithoutRetainingIt() {
        var buffer = CBRPageBuffer(maximumByteCount: 5)

        XCTAssertTrue(buffer.append(Data([1, 2, 3])))
        XCTAssertFalse(buffer.append(Data([4, 5, 6])))
        XCTAssertEqual(buffer.data, Data([1, 2, 3]))
    }

    func testPageBufferAcceptsChunksUpToConfiguredLimit() {
        var buffer = CBRPageBuffer(maximumByteCount: 5)

        XCTAssertTrue(buffer.append(Data([1, 2])))
        XCTAssertTrue(buffer.append(Data([3, 4, 5])))
        XCTAssertEqual(buffer.data, Data([1, 2, 3, 4, 5]))
    }
}