import XCTest
@testable import ClaudeGlance

// MARK: - Custom JSON script fallback tests

final class CustomScriptFallbackTests: XCTestCase {
    // Tue 2026-11-10 12:00 UTC
    private let now = Date(timeIntervalSince1970: 1_794_312_000)

    func testParsesUtilizationAndISOReset() throws {
        let json = """
        {
          "name": "Cursor",
          "plan": "Pro",
          "five_hour": { "utilization": 32.4, "resets_at": "2026-11-10T15:30:00Z" },
          "seven_day": { "utilization": 45, "resets_at": "2026-11-17T12:00:00Z", "label": "Month" }
        }
        """.data(using: .utf8)!

        let parsed = try parseCustomScriptJSON(json, now: now)
        XCTAssertEqual(parsed.customName, "Cursor")
        XCTAssertEqual(parsed.snapshot.provider, .custom)
        XCTAssertEqual(parsed.snapshot.planLabel, "Pro")
        XCTAssertEqual(parsed.snapshot.fiveHour?.utilization, 32)
        XCTAssertEqual(parsed.snapshot.fiveHour?.resetIn, "3h 30m")
        XCTAssertEqual(parsed.snapshot.sevenDay?.utilization, 45)
        XCTAssertEqual(parsed.snapshot.sevenDay?.label, "Month")
    }

    func testParsesRemainingFractionAndUnixEpochReset() throws {
        let resetEpoch = Int(now.addingTimeInterval(2 * 3600).timeIntervalSince1970)
        let json = """
        {
          "five_hour": { "remaining_fraction": 0.75, "resets_at": \(resetEpoch) },
          "seven_day": { "remaining_fraction": 0.60 }
        }
        """.data(using: .utf8)!

        let parsed = try parseCustomScriptJSON(json, now: now)
        XCTAssertNil(parsed.customName)
        XCTAssertEqual(parsed.snapshot.fiveHour?.utilization, 25)
        XCTAssertEqual(parsed.snapshot.fiveHour?.resetIn, "2h 0m")
        XCTAssertEqual(parsed.snapshot.sevenDay?.utilization, 40)
    }

    func testRejectsEmptyOrInvalidCustomScriptOutput() {
        XCTAssertThrowsError(try parseCustomScriptJSON(Data("not json".utf8), now: now)) { error in
            XCTAssertEqual(error as? CustomScriptUsageError, .invalidJSON)
        }
        XCTAssertThrowsError(try parseCustomScriptJSON(Data(#"{"name":"Cursor"}"#.utf8), now: now)) { error in
            XCTAssertEqual(error as? CustomScriptUsageError, .noQuotaBuckets)
        }
    }

    func testResolvedCustomScriptPathExpandsTilde() {
        XCTAssertNil(resolvedCustomScriptPath("   ", homeDir: "/Users/test"))
        XCTAssertEqual(resolvedCustomScriptPath("~/bin/cursor-usage.sh", homeDir: "/Users/test"),
                       "/Users/test/bin/cursor-usage.sh")
        XCTAssertEqual(resolvedCustomScriptPath("/usr/local/bin/usage.sh", homeDir: "/Users/test"),
                       "/usr/local/bin/usage.sh")
    }

    func testClipboardHonorsCustomDisplayNameAndMonthlyTag() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let en = Locale(identifier: "en_US")
        let snap = ProviderSnapshot(
            provider: .custom,
            fiveHour: nil,
            sevenDay: ProviderWindow(utilization: 45, resetAt: nil, resetIn: nil, label: "Month"),
            secondaryBucket: nil,
            lastUpdated: now
        )
        XCTAssertEqual(
            providerUsageClipboardText(snap, displayName: "Cursor", now: now, calendar: cal, locale: en),
            "Cursor usage: 30d 45%"
        )
    }
}

// MARK: - Fallback utilization history & tooltip tests

final class FallbackHistoryAndTooltipTests: XCTestCase {
    func testMergedFallbackHistoryUnionsPerProviderWithoutDuplicating() {
        let t1 = Date(timeIntervalSince1970: 1_794_312_000)
        let t2 = t1.addingTimeInterval(300)
        let a = FallbackHistoryArchive(byProvider: [
            "gemini": [HistorySample(t: t1, h5: 10, h7: 5)]
        ])
        let b = FallbackHistoryArchive(byProvider: [
            "gemini": [HistorySample(t: t1.addingTimeInterval(0.2), h5: 10, h7: 5),
                       HistorySample(t: t2, h5: 25, h7: 12)],
            "codex": [HistorySample(t: t2, h5: 0, h7: 8)]
        ])
        let merged = mergedFallbackHistory(a, b)
        XCTAssertEqual(merged.byProvider["gemini"]?.count, 2)
        XCTAssertEqual(merged.byProvider["gemini"]?.last?.h5, 25)
        XCTAssertEqual(merged.byProvider["codex"]?.count, 1)
    }

    func testCappedClaudeTooltipFormatsResetClockAndCountdown() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let en = Locale(identifier: "en_US")
        // Tue 2026-11-10 12:00 UTC
        let now = Date(timeIntervalSince1970: 1_794_312_000)

        let weekReset = now.addingTimeInterval(3 * 86400 + 2 * 3600) // Fri 2:00 PM UTC
        let tip = cappedClaudeTooltip(
            claudeFiveHour: 0,
            claudeSevenDay: 100,
            fiveHourResetAt: nil,
            sevenDayResetAt: weekReset,
            fallbackLabel: "Gemini",
            now: now,
            calendar: cal,
            locale: en
        )
        XCTAssertEqual(tip, "Claude resets Fri 2:00 PM (74h 0m) · Gemini")

        let fiveReset = now.addingTimeInterval(2 * 3600 + 15 * 60) // 2:15 PM today
        let fiveTip = cappedClaudeTooltip(
            claudeFiveHour: 100,
            claudeSevenDay: 40,
            fiveHourResetAt: fiveReset,
            sevenDayResetAt: weekReset,
            fallbackLabel: "Codex",
            now: now,
            calendar: cal,
            locale: en
        )
        XCTAssertEqual(fiveTip, "Claude resets 2:15 PM (2h 15m) · Codex")

        let noReset = cappedClaudeTooltip(
            claudeFiveHour: 0,
            claudeSevenDay: 100,
            fiveHourResetAt: nil,
            sevenDayResetAt: nil,
            fallbackLabel: "Gemini",
            now: now,
            calendar: cal,
            locale: en
        )
        XCTAssertEqual(noReset, "Claude at 100% · Gemini")
    }
}

// MARK: - Antigravity & Codex local activity / streak tests

final class FallbackActivityTests: XCTestCase {
    func testParsesAntigravityTranscriptWithoutDoubleCountingCache() {
        let jsonl = """
        {"step_index":1,"type":"USER_INPUT","created_at":"2026-12-17T13:00:00Z","content":"hi"}
        {"step_index":2,"type":"PLANNER_RESPONSE","created_at":"2026-12-17T13:01:00Z","model":"gemini-4-neon-high","input_tokens":3663,"cache_read_tokens":13377,"output_tokens":163,"tool_calls":[{"id":"c1","name":"read_file"}]}
        {"step_index":3,"type":"PLANNER_RESPONSE","created_at":"2026-12-17T13:02:00Z","model":"gemini-4-hydrogen-tiered-high","input_tokens":1000,"cache_read_tokens":0,"output_tokens":200}
        """.data(using: .utf8)!

        let entries = parseAntigravityTranscript(jsonl, conversationId: "conv-1")
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].usage?.input_tokens, 3663)
        XCTAssertEqual(entries[0].usage?.cache_read_input_tokens, 13377)
        XCTAssertEqual(entries[0].usage?.output_tokens, 163)
        XCTAssertEqual(entries[0].toolUses.first?.name, "read_file")
        XCTAssertEqual(displayModelName(for: entries[0].model), "Gemini 4 Neon")
        XCTAssertEqual(displayModelName(for: entries[1].model), "Gemini 4 Hydrogen")
    }

    func testParsesCodexRolloutSubtractsCachedInputAndSkipsDuplicateTotals() {
        let jsonl = """
        {"timestamp":"2026-12-17T13:00:00Z","type":"turn_context","payload":{"model":"gpt-5-codex"}}
        {"timestamp":"2026-12-17T13:01:00Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":13038,"cached_input_tokens":9344,"cache_write_input_tokens":0,"output_tokens":6,"total_tokens":13044},"total_token_usage":{"total_tokens":13044}}}}
        {"timestamp":"2026-12-17T13:01:01Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":13038,"cached_input_tokens":9344,"cache_write_input_tokens":0,"output_tokens":6,"total_tokens":13044},"total_token_usage":{"total_tokens":13044}}}}
        """.data(using: .utf8)!

        let entries = parseCodexRollout(jsonl, sessionId: "rollout-1")
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].model, "gpt-5-codex")
        XCTAssertEqual(displayModelName(for: entries[0].model), "Codex")
        // Non-cached input = 13038 - 9344 = 3694; total = 3694 + 9344 + 6 = 13044 (no double-counting).
        XCTAssertEqual(entries[0].usage?.input_tokens, 3694)
        XCTAssertEqual(entries[0].usage?.cache_read_input_tokens, 9344)
        XCTAssertEqual(entries[0].usage?.output_tokens, 6)
    }

    func testFallbackActivityKeepsCodingStreakAliveWhenClaudeIsIdle() {
        let now = parseResetTimestamp("2026-12-17T15:00:00Z")!
        let agLine = """
        {"step_index":1,"created_at":"2026-12-17T14:00:00Z","model":"gemini-4-neon-high","input_tokens":5000,"cache_read_tokens":10000,"output_tokens":500}
        """.data(using: .utf8)!
        let entries = parseAntigravityTranscript(agLine, conversationId: "c-today")
        let metrics = aggregateMetrics(entries: entries, now: now)

        XCTAssertEqual(metrics.todayTokens, 15_500)
        XCTAssertEqual(metrics.todayMessages, 1)
        XCTAssertGreaterThan(metrics.todayCostUSD, 0)
        XCTAssertNotNil(metrics.costByModel["Gemini 4 Neon"])
        XCTAssertEqual(currentStreak(activeDays: metrics.activeDaySet, today: now), 1)
    }

    func testLegacySettingsDecodeNewV111FieldsWithDefaults() throws {
        let legacyJSON = #"{"secondaryFallbackSlot":"gemini","tertiaryFallbackSlot":"none"}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        XCTAssertEqual(decoded.customFallbackScriptPath, "")
        XCTAssertEqual(decoded.customFallbackName, "Custom")
        XCTAssertTrue(decoded.includeFallbackActivity)
    }
}
