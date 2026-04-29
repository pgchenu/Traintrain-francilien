import XCTest
@testable import Traintrain_francilien

final class IDConversionTests: XCTestCase {

    // MARK: - NavitiaService: navitiaStopAreaId(from:)

    func testNavitiaStopAreaFromMonomodal() {
        let result = NavitiaService.shared.navitiaStopAreaId(from: "monomodalStopPlace:43047")
        XCTAssertEqual(result, "stop_area:IDFM:43047")
    }

    func testNavitiaStopAreaFromStopPointSP() {
        let result = NavitiaService.shared.navitiaStopAreaId(from: "StopPoint:IDFM:SP:474145")
        XCTAssertEqual(result, "stop_area:IDFM:474145")
    }

    func testNavitiaStopAreaFromStopPointMonomodal() {
        let result = NavitiaService.shared.navitiaStopAreaId(from: "StopPoint:IDFM:monomodalStopPlace:43047")
        XCTAssertEqual(result, "stop_area:IDFM:43047")
    }

    func testNavitiaStopAreaFromStopPointPlain() {
        let result = NavitiaService.shared.navitiaStopAreaId(from: "StopPoint:IDFM:72881")
        XCTAssertEqual(result, "stop_area:IDFM:72881")
    }

    func testNavitiaStopAreaFromIDFMPrefix() {
        let result = NavitiaService.shared.navitiaStopAreaId(from: "IDFM:72881")
        XCTAssertEqual(result, "stop_area:IDFM:72881")
    }

    func testNavitiaStopAreaAlreadyFormatted() {
        let result = NavitiaService.shared.navitiaStopAreaId(from: "stop_area:IDFM:43047")
        XCTAssertEqual(result, "stop_area:IDFM:43047")
    }

    func testNavitiaStopAreaUnknownFormat() {
        let result = NavitiaService.shared.navitiaStopAreaId(from: "unknown_format_12345")
        XCTAssertEqual(result, "unknown_format_12345", "Unknown formats should be returned as-is")
    }

    // MARK: - NavitiaService: navitiaLineId(from:)

    func testNavitiaLineIdFromIDFM() {
        let result = NavitiaService.shared.navitiaLineId(from: "IDFM:C01742")
        XCTAssertEqual(result, "line:IDFM:C01742")
    }

    func testNavitiaLineIdAlreadyPrefixed() {
        let result = NavitiaService.shared.navitiaLineId(from: "line:IDFM:C01742")
        XCTAssertEqual(result, "line:IDFM:C01742")
    }

    func testNavitiaLineIdUnknownFormat() {
        let result = NavitiaService.shared.navitiaLineId(from: "C01742")
        XCTAssertEqual(result, "C01742", "Bare codes without prefix should be returned as-is")
    }

    // MARK: - PRIMService: siriMonitoringRef(from:)

    func testSiriMonitoringRefFromMonomodal() {
        let result = PRIMService.shared.siriMonitoringRef(from: "monomodalStopPlace:43047")
        XCTAssertEqual(result, "STIF:StopArea:SP:43047:")
    }

    func testSiriMonitoringRefFromStopPointSP() {
        let result = PRIMService.shared.siriMonitoringRef(from: "StopPoint:IDFM:SP:474145")
        XCTAssertEqual(result, "STIF:StopPoint:Q:474145:")
    }

    func testSiriMonitoringRefFromStopPointMonomodal() {
        let result = PRIMService.shared.siriMonitoringRef(from: "StopPoint:IDFM:monomodalStopPlace:43047")
        XCTAssertEqual(result, "STIF:StopArea:SP:43047:")
    }

    func testSiriMonitoringRefFromStopPointPlain() {
        let result = PRIMService.shared.siriMonitoringRef(from: "StopPoint:IDFM:43047")
        XCTAssertEqual(result, "STIF:StopArea:SP:43047:")
    }

    func testSiriMonitoringRefFromIDFMPrefix() {
        let result = PRIMService.shared.siriMonitoringRef(from: "IDFM:72881")
        XCTAssertEqual(result, "STIF:StopArea:SP:72881:")
    }

    func testSiriMonitoringRefFromNavitiaFormat() {
        let result = PRIMService.shared.siriMonitoringRef(from: "stop_area:IDFM:43047")
        XCTAssertEqual(result, "STIF:StopArea:SP:43047:")
    }

    func testSiriMonitoringRefUnknownFormat() {
        let result = PRIMService.shared.siriMonitoringRef(from: "unknown_format")
        XCTAssertEqual(result, "unknown_format", "Unknown formats should be returned as-is")
    }

    // MARK: - PRIMService: siriLineRef(from:)

    func testSiriLineRefFromIDFM() {
        let result = PRIMService.shared.siriLineRef(from: "IDFM:C01742")
        XCTAssertEqual(result, "STIF:Line::C01742:")
    }

    func testSiriLineRefAlreadySTIF() {
        let result = PRIMService.shared.siriLineRef(from: "STIF:Line::C01742:")
        XCTAssertEqual(result, "STIF:Line::C01742:")
    }

    func testSiriLineRefBareCode() {
        let result = PRIMService.shared.siriLineRef(from: "C01742")
        XCTAssertEqual(result, "STIF:Line::C01742:")
    }

    func testSiriLineRefUnknownFormat() {
        let result = PRIMService.shared.siriLineRef(from: "other:format:value")
        XCTAssertEqual(result, "other:format:value", "Unknown formats with colons should be returned as-is")
    }
}
