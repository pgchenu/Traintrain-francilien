import XCTest
@testable import Traintrain_francilien

/// Tests for time parsing and formatting utilities in TrainTrackingViewModel.
/// These are static methods, so they can be tested directly without instantiation.
final class TimeParsingTests: XCTestCase {

    // MARK: - parseNavitiaDatetimeToMinutes

    func testParseNavitiaFullDatetime() {
        // "20260228T121000" -> 12*60 + 10 = 730
        let result = TrainTrackingViewModel.parseNavitiaDatetimeToMinutes("20260228T121000")
        XCTAssertEqual(result, 730)
    }

    func testParseNavitiaFullDatetimeMidnight() {
        // "20260301T000000" -> 0
        let result = TrainTrackingViewModel.parseNavitiaDatetimeToMinutes("20260301T000000")
        XCTAssertEqual(result, 0)
    }

    func testParseNavitiaFullDatetime2359() {
        // "20260301T235900" -> 23*60 + 59 = 1439
        let result = TrainTrackingViewModel.parseNavitiaDatetimeToMinutes("20260301T235900")
        XCTAssertEqual(result, 1439)
    }

    func testParseNavitiaColonFormat() {
        // "12:10:00" -> 730
        let result = TrainTrackingViewModel.parseNavitiaDatetimeToMinutes("12:10:00")
        XCTAssertEqual(result, 730)
    }

    func testParseNavitiaColonFormatShort() {
        // "07:42" -> 7*60 + 42 = 462
        let result = TrainTrackingViewModel.parseNavitiaDatetimeToMinutes("07:42")
        XCTAssertEqual(result, 462)
    }

    func testParseNavitiaRawHHMMSS() {
        // "121000" -> 12*60 + 10 = 730
        let result = TrainTrackingViewModel.parseNavitiaDatetimeToMinutes("121000")
        XCTAssertEqual(result, 730)
    }

    func testParseNavitiaRawHHMM() {
        // "0742" -> 7*60 + 42 = 462
        let result = TrainTrackingViewModel.parseNavitiaDatetimeToMinutes("0742")
        XCTAssertEqual(result, 462)
    }

    func testParseNavitiaEmptyString() {
        let result = TrainTrackingViewModel.parseNavitiaDatetimeToMinutes("")
        XCTAssertEqual(result, 0)
    }

    func testParseNavitiaShortInvalid() {
        // Less than 4 chars, no "T", no ":"
        let result = TrainTrackingViewModel.parseNavitiaDatetimeToMinutes("12")
        XCTAssertEqual(result, 0)
    }

    // MARK: - parseGTFSTimeToMinutes

    func testParseGTFSTimeNormal() {
        // "07:42:00" -> 7*60 + 42 = 462
        let result = TrainTrackingViewModel.parseGTFSTimeToMinutes("07:42:00")
        XCTAssertEqual(result, 462)
    }

    func testParseGTFSTimeNightTrain() {
        // GTFS allows hours > 23 for overnight services
        // "25:30:00" -> 25*60 + 30 = 1530
        let result = TrainTrackingViewModel.parseGTFSTimeToMinutes("25:30:00")
        XCTAssertEqual(result, 1530)
    }

    func testParseGTFSTimeMidnight() {
        let result = TrainTrackingViewModel.parseGTFSTimeToMinutes("00:00:00")
        XCTAssertEqual(result, 0)
    }

    func testParseGTFSTimeShort() {
        // Without seconds
        let result = TrainTrackingViewModel.parseGTFSTimeToMinutes("12:30")
        XCTAssertEqual(result, 750)
    }

    func testParseGTFSTimeInvalid() {
        let result = TrainTrackingViewModel.parseGTFSTimeToMinutes("invalid")
        XCTAssertEqual(result, 0)
    }

    // MARK: - formatMinutesToDisplay

    func testFormatMinutesNormal() {
        let result = TrainTrackingViewModel.formatMinutesToDisplay(462)
        XCTAssertEqual(result, "07:42")
    }

    func testFormatMinutesMidnight() {
        let result = TrainTrackingViewModel.formatMinutesToDisplay(0)
        XCTAssertEqual(result, "00:00")
    }

    func testFormatMinutes2359() {
        let result = TrainTrackingViewModel.formatMinutesToDisplay(1439)
        XCTAssertEqual(result, "23:59")
    }

    func testFormatMinutesNightTrainWraps() {
        // 1530 minutes = 25h30 -> modulo 24 -> 01:30
        let result = TrainTrackingViewModel.formatMinutesToDisplay(1530)
        XCTAssertEqual(result, "01:30")
    }

    func testFormatMinutesExactHour() {
        let result = TrainTrackingViewModel.formatMinutesToDisplay(720)
        XCTAssertEqual(result, "12:00")
    }

    // MARK: - Roundtrip: parse then format

    func testRoundtripNavitiaDatetime() {
        let minutes = TrainTrackingViewModel.parseNavitiaDatetimeToMinutes("20260301T074200")
        let display = TrainTrackingViewModel.formatMinutesToDisplay(minutes)
        XCTAssertEqual(display, "07:42")
    }

    func testRoundtripGTFSTime() {
        let minutes = TrainTrackingViewModel.parseGTFSTimeToMinutes("18:05:00")
        let display = TrainTrackingViewModel.formatMinutesToDisplay(minutes)
        XCTAssertEqual(display, "18:05")
    }
}
