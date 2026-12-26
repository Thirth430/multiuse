import Foundation
import UniformTypeIdentifiers

struct ExternalSubtitleCue: Identifiable, Sendable {
    let id: Int
    let startSeconds: Double
    let endSeconds: Double
    let text: String
}

enum ExternalSubtitleTrackError: LocalizedError, Equatable {
    case unreadableText
    case malformedTrack
    case fileTooLarge

    var errorDescription: String? {
        switch self {
        case .unreadableText: "This subtitle file is not valid UTF-8 or UTF-16 text."
        case .malformedTrack: "No valid SRT or WebVTT subtitle cues were found."
        case .fileTooLarge: "Subtitle files must be 20 MB or smaller."
        }
    }
}

enum ExternalSubtitleTrack {
    static let allowedContentTypes: [UTType] = [
        UTType(filenameExtension: "srt") ?? .plainText,
        UTType(filenameExtension: "vtt") ?? .plainText
    ]
    private static let maximumFileSize = 20 * 1024 * 1024

    static func load(from url: URL) throws -> [ExternalSubtitleCue] {
        let startedAccess = url.startAccessingSecurityScopedResource()
        defer {
            if startedAccess { url.stopAccessingSecurityScopedResource() }
        }
        if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
           let fileSize = values.fileSize,
           fileSize > maximumFileSize {
            throw ExternalSubtitleTrackError.fileTooLarge
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximumFileSize + 1) ?? Data()
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> [ExternalSubtitleCue] {
        guard data.count <= maximumFileSize else { throw ExternalSubtitleTrackError.fileTooLarge }
        guard let source = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
            throw ExternalSubtitleTrackError.unreadableText
        }

        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{feff}", with: "")
        var blocks: [[String]] = []
        var block: [String] = []
        for line in normalized.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if !block.isEmpty {
                    blocks.append(block)
                    block = []
                }
            } else {
                block.append(line)
            }
        }
        if !block.isEmpty { blocks.append(block) }

        var parsed: [(start: Double, end: Double, text: String)] = []
        for block in blocks {
            guard let timingIndex = block.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timingParts = block[timingIndex].components(separatedBy: "-->")
            guard timingParts.count == 2,
                  let start = parseTimestamp(timingParts[0]),
                  let endToken = timingParts[1].split(whereSeparator: \.isWhitespace).first,
                  let end = parseTimestamp(String(endToken)),
                  end > start else { continue }

            let cueText = block.dropFirst(timingIndex + 1)
                .joined(separator: "\n")
                .replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cueText.isEmpty else { continue }
            parsed.append((start, end, cueText))
        }

        guard !parsed.isEmpty else { throw ExternalSubtitleTrackError.malformedTrack }
        return parsed.sorted { $0.start < $1.start }.enumerated().map { index, cue in
            ExternalSubtitleCue(id: index, startSeconds: cue.start, endSeconds: cue.end, text: cue.text)
        }
    }

    static func text(at playbackSeconds: Double, delaySeconds: Double = 0, in cues: [ExternalSubtitleCue]) -> String? {
        guard playbackSeconds.isFinite, delaySeconds.isFinite else { return nil }
        let subtitleTime = playbackSeconds - delaySeconds
        return cues.last { $0.startSeconds <= subtitleTime && subtitleTime < $0.endSeconds }?.text
    }

    private static func parseTimestamp(_ value: String) -> Double? {
        let timestamp = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard let separator = timestamp.lastIndex(of: ".") else { return nil }
        let clock = timestamp[..<separator]
        let fraction = timestamp[timestamp.index(after: separator)...]
        guard !fraction.isEmpty, fraction.count <= 3,
              fraction.allSatisfy(\.isNumber),
              let milliseconds = Int(String(fraction).padding(toLength: 3, withPad: "0", startingAt: 0)) else { return nil }

        let parts = clock.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0.count <= 5 }) else { return nil }
        let values = parts.compactMap { Int($0) }
        guard values.count == parts.count else { return nil }

        let wholeSeconds: Int
        switch values.count {
        case 2:
            guard values[0] >= 0, (0..<60).contains(values[1]) else { return nil }
            wholeSeconds = values[0] * 60 + values[1]
        case 3:
            guard (0...99_999).contains(values[0]), (0..<60).contains(values[1]), (0..<60).contains(values[2]) else { return nil }
            wholeSeconds = values[0] * 3600 + values[1] * 60 + values[2]
        default:
            return nil
        }
        return Double(wholeSeconds) + Double(milliseconds) / 1000
    }
}
