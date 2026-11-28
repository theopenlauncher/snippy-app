// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import SnippyCore

final class FilenameTemplateTests: XCTestCase {

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    private let posix = Locale(identifier: "en_US_POSIX")

    /// Saturday 28 November 2026, 17:08:04 UTC.
    private var date: Date {
        DateComponents(calendar: utc, year: 2026, month: 11, day: 28, hour: 17, minute: 8, second: 4).date!
    }

    private func render(_ pattern: String, app: String? = "Safari") -> String {
        FilenameTemplate(pattern).render(date: date, appName: app, calendar: utc, locale: posix)
    }

    func testDefaultPattern() {
        XCTAssertEqual(FilenameTemplate().render(date: date, calendar: utc, locale: posix),
                       "Snippy 2026-11-28 at 17.08.04")
    }

    func testAllDateTokens() {
        XCTAssertEqual(render("%Y|%y|%m|%b|%B|%d|%j"), "2026|26|11|Nov|November|28|332")
        XCTAssertEqual(render("%A|%a|%W|%Q"), "Saturday|Sat|48|4")
        XCTAssertEqual(render("%H|%I|%p|%M|%S"), "17|05|PM|08|04")
    }

    func testTwelveHourClockMidnightAndNoon() {
        let midnight = DateComponents(calendar: utc, year: 2026, month: 1, day: 1, hour: 0).date!
        let noon = DateComponents(calendar: utc, year: 2026, month: 1, day: 1, hour: 12).date!
        XCTAssertEqual(FilenameTemplate("%I %p").render(date: midnight, calendar: utc, locale: posix), "12 AM")
        XCTAssertEqual(FilenameTemplate("%I %p").render(date: noon, calendar: utc, locale: posix), "12 PM")
    }

    func testAppNameToken() {
        XCTAssertEqual(render("%n shot"), "Safari shot")
        XCTAssertEqual(render("%n shot", app: nil), "Screen shot")
        XCTAssertEqual(render("%n shot", app: ""), "Screen shot")
    }

    func testEscapesAndUnknownTokens() {
        XCTAssertEqual(render("100%% %z"), "100% %z")
        XCTAssertEqual(render("trailing %"), "trailing %")
    }

    func testSanitizesPathCharacters() {
        XCTAssertEqual(render("a/b:c"), "a-b-c")
        XCTAssertEqual(render("..hidden"), "hidden")
        XCTAssertEqual(render("   "), "Snippy")
        XCTAssertEqual(render("%n", app: "My/App"), "My-App")
    }

    func testSanitizeLimitsLength() {
        XCTAssertLessThanOrEqual(FilenameTemplate.sanitize(String(repeating: "é", count: 400)).utf8.count, 230)
    }

    func testTimecodeTokenIsEmbedded() {
        XCTAssertEqual(render("SCR-%t"), "SCR-\(Timecode.encode(date))")
    }

    func testEveryDocumentedTokenIsHandled() {
        for token in FilenameTemplate.tokens {
            XCTAssertFalse(render(token.placeholder).contains("%"), "Token \(token.placeholder) not rendered")
        }
    }
}

final class TimecodeTests: XCTestCase {

    func testEpochIsAllA() {
        XCTAssertEqual(Timecode.encode(Timecode.epoch), "aaaaaaa")
        XCTAssertEqual(Timecode.encode(Timecode.epoch.addingTimeInterval(-100)), "aaaaaaa")
    }

    func testFixedWidthAndRoundTrip() {
        let date = Timecode.epoch.addingTimeInterval(91_234_567)
        let code = Timecode.encode(date)
        XCTAssertEqual(code.count, Timecode.width)
        XCTAssertEqual(Timecode.decode(code), date)
    }

    func testAlphabeticalOrderIsChronological() {
        var previous = ""
        for seconds in stride(from: 0.0, to: 400_000_000, by: 7_777_777) {
            let code = Timecode.encode(Timecode.epoch.addingTimeInterval(seconds))
            XCTAssertGreaterThan(code, previous)
            previous = code
        }
    }

    func testDecodeRejectsNonLetters() {
        XCTAssertNil(Timecode.decode("abc1"))
    }
}
