import XCTest
@testable import ClaudeGlance

final class HardeningTests: XCTestCase {

    private func makeCalendar(timeZoneID: String) throws -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: timeZoneID))
        return cal
    }

    private func isoDate(_ raw: String) throws -> Date {
        try XCTUnwrap(parseResetTimestamp(raw))
    }

    // MARK: - Multi-monitor window placement

    func testPreferredVisibleFramePicksSecondaryMonitorFromMenuBarClick() {
        // Primary display (0..1440 x 0..900), secondary display to the right (1440..4000 x 0..1440)
        // Menu bar occupies top 25pt of each screen (above visibleFrame.maxY).
        let primary = ScreenGeometry(
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 50, width: 1440, height: 825)
        )
        let secondary = ScreenGeometry(
            frame: CGRect(x: 1440, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 1440, y: 0, width: 2560, height: 1415)
        )

        // Click inside secondary monitor's menu-bar strip (y = 1430 > visibleFrame.maxY).
        let chosen = preferredVisibleFrame(
            statusItemFrame: CGRect(x: 1100, y: 878, width: 90, height: 22),
            mouseLocation: CGPoint(x: 3400, y: 1430),
            screens: [primary, secondary]
        )
        XCTAssertEqual(chosen, secondary.visibleFrame)
    }

    func testPreferredVisibleFrameHandlesNegativeLeftDisplayCoordinates() {
        let leftExternal = ScreenGeometry(
            frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
            visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055)
        )
        let builtIn = ScreenGeometry(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 60, width: 1512, height: 885)
        )

        let chosen = preferredVisibleFrame(
            statusItemFrame: nil,
            mouseLocation: CGPoint(x: -400, y: 1070),
            screens: [builtIn, leftExternal]
        )
        XCTAssertEqual(chosen, leftExternal.visibleFrame)
    }

    func testPreferredVisibleFrameFallsBackToStatusItemThenPrimary() {
        let primary = ScreenGeometry(
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 50, width: 1440, height: 825)
        )
        let secondary = ScreenGeometry(
            frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
            visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1055)
        )

        // Off-screen cursor falls back to statusItemFrame.
        let viaStatus = preferredVisibleFrame(
            statusItemFrame: CGRect(x: 2800, y: 1060, width: 80, height: 20),
            mouseLocation: CGPoint(x: 9999, y: 9999),
            screens: [primary, secondary]
        )
        XCTAssertEqual(viaStatus, secondary.visibleFrame)

        // Neither matched falls back to first screen.
        let fallback = preferredVisibleFrame(
            statusItemFrame: nil,
            mouseLocation: CGPoint(x: 9999, y: 9999),
            screens: [primary, secondary]
        )
        XCTAssertEqual(fallback, primary.visibleFrame)
    }

    func testCenteredWindowOriginClampsOnSmallDisplays() {
        let small = CGRect(x: 0, y: 40, width: 800, height: 600)
        let origin = centeredWindowOrigin(windowSize: CGSize(width: 900, height: 760), in: small)
        XCTAssertEqual(origin.x, 0)
        XCTAssertEqual(origin.y, 40)
    }

    func testResolvedWindowFramePreservesOnScreenAutosaveAndRescuesDisconnectedMonitor() {
        let builtIn = CGRect(x: 0, y: 50, width: 1440, height: 825)

        // Autosaved on-screen position is preserved when respectExisting is true.
        let onScreen = CGRect(x: 100, y: 200, width: 640, height: 520)
        let preserved = resolvedWindowFrame(
            currentFrame: onScreen,
            visibleFrames: [builtIn],
            preferredScreen: builtIn,
            respectExisting: true
        )
        XCTAssertEqual(preserved, onScreen)

        // Autosaved position on a now-disconnected external display is rescued onto builtIn.
        let disconnected = CGRect(x: 2100, y: 400, width: 640, height: 520)
        let rescued = resolvedWindowFrame(
            currentFrame: disconnected,
            visibleFrames: [builtIn],
            preferredScreen: builtIn,
            respectExisting: true
        )
        XCTAssertTrue(builtIn.contains(rescued))
        XCTAssertEqual(rescued.size, disconnected.size)

        // Title bar pushed above visibleFrame is rejected and rescued.
        let hiddenTitleBar = CGRect(x: 200, y: 500, width: 640, height: 520) // maxY=1020 > 875
        XCTAssertFalse(isWindowFrameOnScreen(hiddenTitleBar, visibleFrames: [builtIn]))
        let rescuedTitle = resolvedWindowFrame(
            currentFrame: hiddenTitleBar,
            visibleFrames: [builtIn],
            preferredScreen: builtIn,
            respectExisting: true
        )
        XCTAssertLessThanOrEqual(rescuedTitle.maxY, builtIn.maxY)
    }

    // MARK: - Timezone & DST correctness

    func testAggregateMetricsRespectsLocalDayBoundaryAcrossTimezones() throws {
        // 2026-03-08T01:30:00Z is:
        // - March 7, 8:30 PM EST in America/New_York (yesterday when now is March 8 12:00Z = 8:00 AM EDT)
        // - March 8, 10:30 AM JST in Asia/Tokyo     (today when now is March 8 12:00Z = 9:00 PM JST)
        let line = #"{"type":"assistant","timestamp":"2026-03-08T01:30:00Z","requestId":"r1","message":{"id":"m1","model":"claude-sonnet-4-6","usage":{"input_tokens":1000,"output_tokens":500,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}"#
        let now = try isoDate("2026-03-08T12:00:00Z")

        let nyCal = try makeCalendar(timeZoneID: "America/New_York")
        let tokyoCal = try makeCalendar(timeZoneID: "Asia/Tokyo")

        let nyMetrics = aggregateMetrics(jsonlContents: [line], now: now, calendar: nyCal)
        XCTAssertEqual(nyMetrics.todayTokens, 0)
        XCTAssertEqual(nyMetrics.yesterdayTokens, 1500)
        XCTAssertEqual(nyMetrics.dailyDetail["2026-03-07"]?.tokens, 1500)

        let tokyoMetrics = aggregateMetrics(jsonlContents: [line], now: now, calendar: tokyoCal)
        XCTAssertEqual(tokyoMetrics.todayTokens, 1500)
        XCTAssertEqual(tokyoMetrics.yesterdayTokens, 0)
        XCTAssertEqual(tokyoMetrics.dailyDetail["2026-03-08"]?.tokens, 1500)
    }

    func testAggregateToolUsageRespectsMonthBoundaryAcrossTimezones() throws {
        // 2026-04-01T02:00:00Z is March 31 10:00 PM EDT in New York, April 1 11:00 AM JST in Tokyo.
        let line = #"{"type":"assistant","timestamp":"2026-04-01T02:00:00Z","message":{"role":"assistant","content":[{"type":"tool_use","id":"tu1","name":"Bash"}]}}"#
        let now = try isoDate("2026-04-02T12:00:00Z")

        let nyCal = try makeCalendar(timeZoneID: "America/New_York")
        let tokyoCal = try makeCalendar(timeZoneID: "Asia/Tokyo")

        XCTAssertEqual(aggregateToolUsage(jsonlContents: [line], now: now, calendar: nyCal).totalCalls, 0)
        XCTAssertEqual(aggregateToolUsage(jsonlContents: [line], now: now, calendar: tokyoCal).totalCalls, 1)
    }

    func testStreaksAndHeatmapSurviveSpringForwardDST23HourDay() throws {
        // US spring-forward: 2026-03-08 in America/New_York has only 23 hours.
        let nyCal = try makeCalendar(timeZoneID: "America/New_York")
        let days: [Date] = [
            try isoDate("2026-03-06T18:00:00Z"),
            try isoDate("2026-03-07T18:00:00Z"),
            try isoDate("2026-03-08T18:00:00Z"), // DST spring-forward day
            try isoDate("2026-03-09T18:00:00Z")
        ]
        let now = try isoDate("2026-03-09T20:00:00Z")

        XCTAssertEqual(currentStreak(activeDays: Set(days), today: now, calendar: nyCal), 4)
        XCTAssertEqual(longestStreak(activeDays: Set(days), calendar: nyCal), 4)

        var daily: [Date: Int] = [:]
        for d in days { daily[nyCal.startOfDay(for: d)] = 1000 }
        let grid = heatmapGrid(dailyTokens: daily, weeks: 2, endingAt: now, calendar: nyCal)
        let activeCells = grid.flatMap { $0 }.filter { $0.tokens > 0 }
        XCTAssertEqual(activeCells.count, 4)
    }

    func testStreaksSurviveFallBackDST25HourDayWithDuplicateSameDayTimestamps() throws {
        // US fall-back: 2026-11-01 in America/New_York has 25 hours (1:30 AM happens twice:
        // 05:30Z = 1:30 AM EDT and 06:30Z = 1:30 AM EST). Both must normalize to the same
        // calendar day without splitting longestStreak or currentStreak.
        let nyCal = try makeCalendar(timeZoneID: "America/New_York")
        let timestamps: Set<Date> = [
            try isoDate("2026-10-31T16:00:00Z"),
            try isoDate("2026-11-01T05:30:00Z"), // 1:30 AM EDT
            try isoDate("2026-11-01T06:30:00Z"), // 1:30 AM EST (repeated hour!)
            try isoDate("2026-11-01T20:00:00Z"),
            try isoDate("2026-11-02T16:00:00Z")
        ]
        let now = try isoDate("2026-11-02T18:00:00Z")

        XCTAssertEqual(currentStreak(activeDays: timestamps, today: now, calendar: nyCal), 3)
        XCTAssertEqual(longestStreak(activeDays: timestamps, calendar: nyCal), 3)
    }

    func testDayKeysAndClockFormattingAcrossFractionalAndExtremeTimezones() throws {
        let kolkata = try makeCalendar(timeZoneID: "Asia/Kolkata") // UTC+5:30
        let honolulu = try makeCalendar(timeZoneID: "Pacific/Honolulu") // UTC-10
        let instant = try isoDate("2026-06-15T20:00:00Z")

        // 20:00Z is 01:30 next day in Kolkata (2026-06-16), 10:00 same day in Honolulu (2026-06-15).
        XCTAssertEqual(statusDayKey(instant, calendar: kolkata), "2026-06-16")
        XCTAssertEqual(statusDayKey(instant, calendar: honolulu), "2026-06-15")
        XCTAssertEqual(dayKeyDate("2026-06-16", calendar: kolkata), kolkata.startOfDay(for: instant))

        let usClock = formatClockTime(instant, timeZone: kolkata.timeZone, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(usClock, "1:30 AM")
        XCTAssertFalse(usClock.contains("\u{202F}"))

        let gbClock = formatClockTime(instant, timeZone: kolkata.timeZone, locale: Locale(identifier: "en_GB"))
        XCTAssertEqual(gbClock, "01:30")
    }

    func testCappedTooltipRespectsTargetTimezoneAndLocale() throws {
        let tokyo = try makeCalendar(timeZoneID: "Asia/Tokyo")
        let now = try isoDate("2026-12-17T06:00:00Z") // 15:00 JST
        let reset = try isoDate("2026-12-17T09:30:00Z") // 18:30 JST (same day in Tokyo)

        let tip = cappedClaudeTooltip(
            claudeFiveHour: 100,
            claudeSevenDay: 50,
            fiveHourResetAt: reset,
            sevenDayResetAt: nil,
            fallbackLabel: "Gemini",
            now: now,
            calendar: tokyo,
            locale: Locale(identifier: "en_GB")
        )
        XCTAssertEqual(tip, "Claude resets 18:30 (3h 30m) · Gemini")
    }

    // MARK: - Least-privilege OAuth scope description

    func testOAuthScopeDescriptionReflectsMinimalAndFallbackPosture() {
        let minimal = oauthScopeDescription(fallbackActive: false)
        XCTAssertTrue(minimal.contains("user:profile"))
        XCTAssertFalse(minimal.contains("user:inference"))
        XCTAssertTrue(minimal.contains("Never requests org:create_api_key"))

        let fallback = oauthScopeDescription(fallbackActive: true)
        XCTAssertTrue(fallback.contains("user:profile user:inference"))
        XCTAssertTrue(fallback.contains("30-day"))
        XCTAssertTrue(fallback.contains("Never requests org:create_api_key"))
    }
}
