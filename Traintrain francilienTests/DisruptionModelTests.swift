import XCTest
@testable import Traintrain_francilien

final class DisruptionModelTests: XCTestCase {

    // MARK: - Disruption.isOngoing

    func testIsOngoingWhenActiveNow() {
        let disruption = makeDisruption(
            startDate: Date().addingTimeInterval(-3600),  // started 1h ago
            endDate: Date().addingTimeInterval(3600)       // ends in 1h
        )
        XCTAssertTrue(disruption.isOngoing)
    }

    func testIsOngoingWithNoEndDate() {
        let disruption = makeDisruption(
            startDate: Date().addingTimeInterval(-3600),  // started 1h ago
            endDate: nil                                   // indefinite
        )
        XCTAssertTrue(disruption.isOngoing)
    }

    func testIsNotOngoingWhenNotStarted() {
        let disruption = makeDisruption(
            startDate: Date().addingTimeInterval(3600),   // starts in 1h
            endDate: Date().addingTimeInterval(7200)
        )
        XCTAssertFalse(disruption.isOngoing)
    }

    func testIsNotOngoingWhenEnded() {
        let disruption = makeDisruption(
            startDate: Date().addingTimeInterval(-7200),  // started 2h ago
            endDate: Date().addingTimeInterval(-3600)      // ended 1h ago
        )
        XCTAssertFalse(disruption.isOngoing)
    }

    // MARK: - Disruption.isUpcoming

    func testIsUpcomingWhenInFuture() {
        let disruption = makeDisruption(
            startDate: Date().addingTimeInterval(3600),   // starts in 1h
            endDate: Date().addingTimeInterval(7200)
        )
        XCTAssertTrue(disruption.isUpcoming)
    }

    func testIsNotUpcomingWhenAlreadyStarted() {
        let disruption = makeDisruption(
            startDate: Date().addingTimeInterval(-3600),  // started 1h ago
            endDate: Date().addingTimeInterval(3600)
        )
        XCTAssertFalse(disruption.isUpcoming)
    }

    func testIsNotUpcomingWhenEnded() {
        let disruption = makeDisruption(
            startDate: Date().addingTimeInterval(-7200),
            endDate: Date().addingTimeInterval(-3600)
        )
        XCTAssertFalse(disruption.isUpcoming)
    }

    // MARK: - Mutual exclusivity

    func testOngoingAndUpcomingAreMutuallyExclusive() {
        // An ongoing disruption cannot be upcoming
        let ongoing = makeDisruption(
            startDate: Date().addingTimeInterval(-3600),
            endDate: Date().addingTimeInterval(3600)
        )
        XCTAssertTrue(ongoing.isOngoing)
        XCTAssertFalse(ongoing.isUpcoming)

        // An upcoming disruption cannot be ongoing
        let upcoming = makeDisruption(
            startDate: Date().addingTimeInterval(3600),
            endDate: Date().addingTimeInterval(7200)
        )
        XCTAssertFalse(upcoming.isOngoing)
        XCTAssertTrue(upcoming.isUpcoming)
    }

    // MARK: - DisruptionSeverity

    func testSeverityRawValues() {
        XCTAssertEqual(DisruptionSeverity.normal.rawValue, "normal")
        XCTAssertEqual(DisruptionSeverity.disrupted.rawValue, "disrupted")
        XCTAssertEqual(DisruptionSeverity.interrupted.rawValue, "interrupted")
    }

    func testSeverityDecoding() throws {
        let json = "\"disrupted\""
        let data = json.data(using: .utf8)!
        let severity = try JSONDecoder().decode(DisruptionSeverity.self, from: data)
        XCTAssertEqual(severity, .disrupted)
    }

    func testSeverityEncoding() throws {
        let data = try JSONEncoder().encode(DisruptionSeverity.interrupted)
        let string = String(data: data, encoding: .utf8)
        XCTAssertEqual(string, "\"interrupted\"")
    }

    // MARK: - RealTimeDeparture.delayMinutes

    func testDelayMinutesPositive() {
        let aimed = Date()
        let expected = aimed.addingTimeInterval(5 * 60) // 5 min late
        let departure = RealTimeDeparture(
            lineRef: "STIF:Line::C01742:",
            headsign: "Test",
            aimedDeparture: aimed,
            expectedDeparture: expected,
            status: .delayed
        )
        XCTAssertEqual(departure.delayMinutes, 5)
    }

    func testDelayMinutesNilWhenOnTime() {
        let aimed = Date()
        let departure = RealTimeDeparture(
            lineRef: "STIF:Line::C01742:",
            headsign: "Test",
            aimedDeparture: aimed,
            expectedDeparture: aimed, // same time = no delay
            status: .onTime
        )
        XCTAssertNil(departure.delayMinutes, "Zero delay should return nil")
    }

    func testDelayMinutesNilWhenNoExpected() {
        let departure = RealTimeDeparture(
            lineRef: "STIF:Line::C01742:",
            headsign: "Test",
            aimedDeparture: Date(),
            expectedDeparture: nil,
            status: .unknown
        )
        XCTAssertNil(departure.delayMinutes)
    }

    func testIsRealTimeTrue() {
        let departure = RealTimeDeparture(
            lineRef: "STIF:Line::C01742:",
            headsign: "Test",
            aimedDeparture: Date(),
            expectedDeparture: Date(),
            status: .onTime
        )
        XCTAssertTrue(departure.isRealTime)
    }

    func testIsRealTimeFalse() {
        let departure = RealTimeDeparture(
            lineRef: "STIF:Line::C01742:",
            headsign: "Test",
            aimedDeparture: Date(),
            expectedDeparture: nil,
            status: .unknown
        )
        XCTAssertFalse(departure.isRealTime)
    }

    // MARK: - Helpers

    private func makeDisruption(
        startDate: Date,
        endDate: Date?,
        severity: DisruptionSeverity = .disrupted
    ) -> Disruption {
        Disruption(
            disruptionId: "test-\(UUID().uuidString)",
            lineId: "IDFM:C01742",
            title: "Test disruption",
            summary: "Test summary",
            cause: nil,
            effect: nil,
            severity: severity,
            startDate: startDate,
            endDate: endDate
        )
    }
}
