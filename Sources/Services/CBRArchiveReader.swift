import Foundation
import ReadiumShared
import UnrarKit

struct CBRArchivePage: Identifiable, Sendable {
    let index: Int
    let filename: String
    let mediaType: MediaType
    let expandedSize: Int64

    var id: Int { index }
}

struct CBRPageBuffer {
    private(set) var data = Data()
    let maximumByteCount: Int

    mutating func append(_ chunk: Data) -> Bool {
        guard chunk.count <= maximumByteCount - data.count else { return false }
        data.append(chunk)
        return true
    }
}

enum CBRArchiveReader {
    static let maximumPageBytes: Int64 = 128 * 1_024 * 1_024
    private static let maximumPageCount = 5_000

    static func pages(at archiveURL: URL) async throws -> [CBRArchivePage] {
        try await Task.detached(priority: .userInitiated) {
            let archive = try URKArchive(url: archiveURL)
            guard !archive.isPasswordProtected else { throw CBRArchiveError.passwordProtected }

            var seenFilenames = Set<String>()
            let entries = try archive.listFileInfo()
                .compactMap { file -> (String, MediaType, Int64)? in
                    guard !file.isDirectory,
                          file.uncompressedSize >= 0,
                          seenFilenames.insert(file.filename).inserted,
                          let mediaType = imageMediaType(for: file.filename) else { return nil }
                    return (file.filename, mediaType, file.uncompressedSize)
                }
                .sorted { lhs, rhs in
                    lhs.0.localizedStandardCompare(rhs.0) == .orderedAscending
                }

            guard entries.count <= maximumPageCount else { throw CBRArchiveError.tooManyPages }
            return entries.enumerated().map { index, entry in
                CBRArchivePage(index: index, filename: entry.0, mediaType: entry.1, expandedSize: entry.2)
            }
        }.value
    }

    static func page(at archiveURL: URL, entry: CBRArchivePage) async throws -> Data {
        guard entry.expandedSize <= maximumPageBytes else { throw CBRArchiveError.pageTooLarge }
        return try await Task.detached(priority: .userInitiated) {
            let archive = try URKArchive(url: archiveURL)
            guard !archive.isPasswordProtected else { throw CBRArchiveError.passwordProtected }

            var pageBuffer = CBRPageBuffer(maximumByteCount: Int(maximumPageBytes))
            var exceededLimit = false
            let extractionProgress = Progress(totalUnitCount: 0)
            archive.progress = extractionProgress

            let extractionSucceeded: Bool
            do {
                extractionSucceeded = try archive.extractBufferedData(fromFile: entry.filename) { chunk, _ in
                    guard !exceededLimit else { return }
                    let chunkData = chunk as Data
                    guard pageBuffer.append(chunkData) else {
                        exceededLimit = true
                        extractionProgress.cancel()
                        return
                    }
                }
            } catch {
                if exceededLimit { throw CBRArchiveError.pageTooLarge }
                throw error
            }

            guard !exceededLimit else { throw CBRArchiveError.pageTooLarge }
            guard extractionSucceeded else { throw CBRArchiveError.extractionFailed }
            return pageBuffer.data
        }.value
    }

    private static func imageMediaType(for filename: String) -> MediaType? {
        switch URL(fileURLWithPath: filename).pathExtension.lowercased() {
        case "jpg", "jpeg": .jpeg
        case "png": .png
        case "gif": .gif
        case "webp": .webp
        case "bmp": .bmp
        case "tif", "tiff": .tiff
        case "avif": .avif
        default: nil
        }
    }
}

private enum CBRArchiveError: LocalizedError {
    case passwordProtected
    case pageTooLarge
    case tooManyPages
    case extractionFailed

    var errorDescription: String? {
        switch self {
        case .passwordProtected:
            "This CBR archive is password-protected. Password entry is not supported yet."
        case .pageTooLarge:
            "This comic page is too large to decode safely. Try a lower-resolution copy of the archive."
        case .tooManyPages:
            "This comic archive has too many pages to open safely."
        case .extractionFailed:
            "This comic page could not be extracted from the archive."
        }
    }
}

// UnRAR source code may be used in any software to handle RAR archives without
// limitations free of charge, but cannot be used to develop RAR (WinRAR)
// compatible archiver and to re-create RAR compression algorithm, which is
// proprietary. Distribution of modified UnRAR source code in separate form or
// as a part of other software is permitted, provided that full text of this
// paragraph, starting from "UnRAR source code" words, is included in license,
// or in documentation if license is not available, and in source code comments
// of resulting package. This app uses UnRAR only to extract CBR pages for
// reading; it does not create RAR archives.
