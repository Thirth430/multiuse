import Foundation
import XCTest
@testable import UnifiedMedia

final class JellyfinBookCacheProtectionTests: XCTestCase {
    func testAppliesProtectionToCacheDirectoryAndBookFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let bookFile = directory.appendingPathComponent("cached-book.epub")
        try Data([0x45, 0x50, 0x55, 0x42]).write(to: bookFile)

        try JellyfinBookCacheProtection.apply(to: directory)
        try JellyfinBookCacheProtection.apply(to: bookFile)

        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        let fileAttributes = try FileManager.default.attributesOfItem(atPath: bookFile.path)
        XCTAssertEqual(directoryAttributes[.protectionKey] as? FileProtectionType, .completeUntilFirstUserAuthentication)
        XCTAssertEqual(fileAttributes[.protectionKey] as? FileProtectionType, .completeUntilFirstUserAuthentication)
    }
}