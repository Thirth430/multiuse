import XCTest
@testable import UnifiedMedia

final class SizeLimitedDownloadDelegateTests: XCTestCase {
    func testAllowsResponsesAtOrBelowLimit() {
        let delegate = SizeLimitedDownloadDelegate(maximumBytes: 500)

        XCTAssertFalse(delegate.shouldCancel(totalBytesWritten: 200, totalBytesExpected: 500))
        XCTAssertFalse(delegate.shouldCancel(totalBytesWritten: 500, totalBytesExpected: -1))
        XCTAssertFalse(delegate.didExceedLimit)
    }

    func testCancelsWhenAdvertisedResponseExceedsLimit() {
        let delegate = SizeLimitedDownloadDelegate(maximumBytes: 500)

        XCTAssertTrue(delegate.shouldCancel(totalBytesWritten: 0, totalBytesExpected: 501))
        XCTAssertTrue(delegate.didExceedLimit)
    }

    func testCancelsWhenUnknownLengthTransferCrossesLimit() {
        let delegate = SizeLimitedDownloadDelegate(maximumBytes: 500)

        XCTAssertTrue(delegate.shouldCancel(totalBytesWritten: 501, totalBytesExpected: -1))
        XCTAssertTrue(delegate.didExceedLimit)
    }
}
