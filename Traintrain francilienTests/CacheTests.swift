import XCTest
@testable import Traintrain_francilien

final class CacheTests: XCTestCase {

    // MARK: - DepartureCache.adaptiveTTL(for:)

    func testAdaptiveTTLForToday() {
        let today = Self.dateKeyForOffset(0)
        let ttl = DepartureCache.adaptiveTTL(for: today)
        // J-2 to J+0 -> 7 days (fixed schedules)
        XCTAssertEqual(ttl, 7 * 86_400, accuracy: 1)
    }

    func testAdaptiveTTLForYesterday() {
        let yesterday = Self.dateKeyForOffset(-1)
        let ttl = DepartureCache.adaptiveTTL(for: yesterday)
        // J-1 is within -2...0 range -> 7 days
        XCTAssertEqual(ttl, 7 * 86_400, accuracy: 1)
    }

    func testAdaptiveTTLForTwoDaysAgo() {
        let twoDaysAgo = Self.dateKeyForOffset(-2)
        let ttl = DepartureCache.adaptiveTTL(for: twoDaysAgo)
        // J-2 is within -2...0 range -> 7 days
        XCTAssertEqual(ttl, 7 * 86_400, accuracy: 1)
    }

    func testAdaptiveTTLForThreeDaysAgo() {
        let threeDaysAgo = Self.dateKeyForOffset(-3)
        let ttl = DepartureCache.adaptiveTTL(for: threeDaysAgo)
        // J-3 is outside -2...0, outside 1...3 -> 24 hours (default)
        XCTAssertEqual(ttl, 86_400, accuracy: 1)
    }

    func testAdaptiveTTLForTomorrow() {
        let tomorrow = Self.dateKeyForOffset(1)
        let ttl = DepartureCache.adaptiveTTL(for: tomorrow)
        // J+1 is within 1...3 -> 4 hours (evolving schedules)
        XCTAssertEqual(ttl, 4 * 3_600, accuracy: 1)
    }

    func testAdaptiveTTLForThreeDaysAhead() {
        let threeDays = Self.dateKeyForOffset(3)
        let ttl = DepartureCache.adaptiveTTL(for: threeDays)
        // J+3 is within 1...3 -> 4 hours
        XCTAssertEqual(ttl, 4 * 3_600, accuracy: 1)
    }

    func testAdaptiveTTLForFourDaysAhead() {
        let fourDays = Self.dateKeyForOffset(4)
        let ttl = DepartureCache.adaptiveTTL(for: fourDays)
        // J+4 is outside 1...3 -> 24 hours (distant forecasts)
        XCTAssertEqual(ttl, 86_400, accuracy: 1)
    }

    func testAdaptiveTTLForNextWeek() {
        let nextWeek = Self.dateKeyForOffset(7)
        let ttl = DepartureCache.adaptiveTTL(for: nextWeek)
        // J+7 -> 24 hours
        XCTAssertEqual(ttl, 86_400, accuracy: 1)
    }

    func testAdaptiveTTLForInvalidDateKey() {
        let ttl = DepartureCache.adaptiveTTL(for: "invalid")
        // Fallback -> 24 hours
        XCTAssertEqual(ttl, 86_400, accuracy: 1)
    }

    // MARK: - DepartureCache.isExpired

    func testCacheIsExpiredWhenPastExpiresAt() {
        let cache = DepartureCache(
            cacheKey: "test_key",
            stopAreaId: "stop_area:IDFM:43047",
            dateKey: "20260301",
            departuresData: Data(),
            fetchedAt: Date().addingTimeInterval(-3600),
            expiresAt: Date().addingTimeInterval(-60) // expired 1 minute ago
        )
        XCTAssertTrue(cache.isExpired)
    }

    func testCacheIsNotExpiredWhenBeforeExpiresAt() {
        let cache = DepartureCache(
            cacheKey: "test_key",
            stopAreaId: "stop_area:IDFM:43047",
            dateKey: "20260301",
            departuresData: Data(),
            fetchedAt: Date(),
            expiresAt: Date().addingTimeInterval(3600) // expires in 1 hour
        )
        XCTAssertFalse(cache.isExpired)
    }

    // MARK: - Helpers

    private static func dateKeyForOffset(_ days: Int) -> String {
        let date = Calendar.current.date(byAdding: .day, value: days, to: Date())!
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: date)
    }
}
