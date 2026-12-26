import Foundation
import XCTest
@testable import UnifiedMedia

@MainActor
final class ExternalSubtitleTrackTests: XCTestCase {
    func testParsesSubRipTimingAndStripsInlineMarkup() throws {
        let source = """
        1
        00:00:01,250 --> 00:00:02,500
        <i>Hello</i>, world!

        2
        00:00:03,000 --> 00:00:04,000
        Second cue
        """

        let cues = try ExternalSubtitleTrack.parse(Data(source.utf8))

        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].startSeconds, 1.25, accuracy: 0.001)
        XCTAssertEqual(cues[0].endSeconds, 2.5, accuracy: 0.001)
        XCTAssertEqual(cues[0].text, "Hello, world!")
        XCTAssertEqual(cues[1].text, "Second cue")
    }

    func testParsesWebVTTIdentifiersSettingsAndMultilineCues() throws {
        let source = """
        WEBVTT

        opening
        00:01.200 --> 00:03.000 align:start position:0%
        <c.yellow>Welcome</c>
        to the film.
        """

        let cues = try ExternalSubtitleTrack.parse(Data(source.utf8))

        XCTAssertEqual(cues.count, 1)
        XCTAssertEqual(cues[0].startSeconds, 1.2, accuracy: 0.001)
        XCTAssertEqual(cues[0].endSeconds, 3.0, accuracy: 0.001)
        XCTAssertEqual(cues[0].text, "Welcome\nto the film.")
    }

    func testRejectsTextWithoutValidSubtitleCues() {
        XCTAssertThrowsError(try ExternalSubtitleTrack.parse(Data("not a subtitle track".utf8)))
    }

    func testRejectsSubtitleDataOverMaximumSize() {
        let oversizedData = Data(repeating: 0x20, count: 20 * 1024 * 1024 + 1)

        XCTAssertThrowsError(try ExternalSubtitleTrack.parse(oversizedData)) { error in
            XCTAssertEqual(error as? ExternalSubtitleTrackError, .fileTooLarge)
        }
    }

    func testRejectsTimestampComponentsThatWouldOverflow() {
        let source = """
        1
        999999999999999999999:00:00.000 --> 999999999999999999999:00:01.000
        Invalid timestamp
        """

        XCTAssertThrowsError(try ExternalSubtitleTrack.parse(Data(source.utf8)))
    }

    func testPositiveDelayMakesCueAppearLater() {
        let cues = [ExternalSubtitleCue(id: 0, startSeconds: 1, endSeconds: 2, text: "Delayed cue")]

        XCTAssertNil(ExternalSubtitleTrack.text(at: 1.4, delaySeconds: 0.5, in: cues))
        XCTAssertEqual(ExternalSubtitleTrack.text(at: 1.6, delaySeconds: 0.5, in: cues), "Delayed cue")
    }

    func testNegativeDelayMakesCueAppearEarlier() {
        let cues = [ExternalSubtitleCue(id: 0, startSeconds: 1, endSeconds: 2, text: "Early cue")]

        XCTAssertEqual(ExternalSubtitleTrack.text(at: 0.6, delaySeconds: -0.5, in: cues), "Early cue")
    }
}
