import SwiftData
import XCTest
@testable import UnifiedMedia

@MainActor
final class LocalMediaImporterTests: XCTestCase {
    func testImportsAudioFileIntoPersistentCatalog() async throws {
        let container = try ModelContainer(
            for: MediaLibraryRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let sourceDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sourceDirectory) }

        let source = sourceDirectory.appendingPathComponent("Late Night.mp3")
        try Data([0x49, 0x44, 0x33]).write(to: source)

        let summary = await LocalMediaImporter.importFiles([source], into: container.mainContext)
        let items = try container.mainContext.fetch(FetchDescriptor<MediaLibraryRecord>())

        XCTAssertEqual(summary.importedCount, 1, "Import summary: \(summary.failures.joined(separator: "; "))")
        XCTAssertTrue(summary.failures.isEmpty, "Import reported failures: \(summary.failures.joined(separator: "; "))")
        XCTAssertEqual(items.count, 1, "Expected one saved catalog record; import summary: \(summary.importedCount), failures: \(summary.failures)")
        guard let item = items.first else { return }
        XCTAssertEqual(item.title, "Late Night", "Imported title should fall back to the source filename")
        XCTAssertEqual(item.kind, MediaKind.music, "An MP3 extension should classify as music")
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.localURL.path), "Imported file is missing at \(item.localURL.path)")
        try? FileManager.default.removeItem(at: item.localURL)
    }

    func testUnsupportedFileIsReportedWithoutCatalogEntry() async throws {
        let container = try ModelContainer(
            for: MediaLibraryRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let sourceDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sourceDirectory) }

        let source = sourceDirectory.appendingPathComponent("notes.txt")
        try Data("not media".utf8).write(to: source)

        let summary = await LocalMediaImporter.importFiles([source], into: container.mainContext)
        let items = try container.mainContext.fetch(FetchDescriptor<MediaLibraryRecord>())

        XCTAssertEqual(summary.importedCount, 0)
        XCTAssertEqual(summary.failures.count, 1)
        XCTAssertTrue(items.isEmpty)
    }

    func testImportsGameFileAndIdentifiesItsSystem() async throws {
        let container = try ModelContainer(
            for: MediaLibraryRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let sourceDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sourceDirectory) }

        let source = sourceDirectory.appendingPathComponent("Metroid.gba")
        try Data(repeating: 0, count: 512).write(to: source)

        let summary = await LocalMediaImporter.importFiles([source], into: container.mainContext)
        let items = try container.mainContext.fetch(FetchDescriptor<MediaLibraryRecord>())

        XCTAssertEqual(summary.importedCount, 1, "Import failures: \(summary.failures)")
        XCTAssertEqual(items.count, 1)
        guard let game = items.first else { return }
        XCTAssertEqual(game.title, "Metroid")
        XCTAssertEqual(game.kind, MediaKind.game)
        XCTAssertEqual(game.creator, "Game Boy Advance")
        XCTAssertEqual(game.collection, "Game Boy Advance")
        XCTAssertTrue(FileManager.default.fileExists(atPath: game.localURL.path))
        try? FileManager.default.removeItem(at: game.localURL)
    }

    func testImportsCBRFileAsAComicBook() async throws {
        let container = try ModelContainer(
            for: MediaLibraryRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let sourceDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sourceDirectory) }

        let source = sourceDirectory.appendingPathComponent("Example Comic.cbr")
        try Data("fixture archive bytes".utf8).write(to: source)

        let summary = await LocalMediaImporter.importFiles([source], into: container.mainContext)
        let items = try container.mainContext.fetch(FetchDescriptor<MediaLibraryRecord>())

        XCTAssertEqual(summary.importedCount, 1, "Import failures: \(summary.failures)")
        XCTAssertEqual(items.count, 1)
        guard let comic = items.first else { return }
        XCTAssertEqual(comic.kind, MediaKind.book)
        XCTAssertEqual(comic.fileExtension, "cbr")
        XCTAssertTrue(FileManager.default.fileExists(atPath: comic.localURL.path))
        try? FileManager.default.removeItem(at: comic.localURL)
    }
}
