import XCTest
@testable import ClaudeGlance

// MARK: - Antigravity (`agy usage --json`) parsing

final class AgyUsageParsingTests: XCTestCase {
    // 2026-12-17T01:00:00Z
    private let now = Date(timeIntervalSince1970: 1_797_469_200)

    func testParsesFullLiveAgyUsagePayload() throws {
        let json = """
        {
          "conversation_id": "",
          "status": "SUCCESS",
          "response": "Gemini Models\\tWeekly Limit Remaining\\t88%\\t2026-12-22T02:00:43Z",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": "gemini-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.8774635791778564,
                      "reset_time": "2026-12-22T02:00:43Z"
                    },
                    {
                      "id": "gemini-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 0.8742624521255493,
                      "reset_time": "2026-12-17T05:18:46Z"
                    }
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "buckets": [
                    {
                      "id": "3p-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 1
                    },
                    {
                      "id": "3p-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 1
                    }
                  ]
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let snapshot = try parseAgyUsageJSON(json, now: now)
        XCTAssertEqual(snapshot.provider, .gemini)
        XCTAssertEqual(snapshot.fiveHour?.utilization, 13)
        XCTAssertEqual(snapshot.sevenDay?.utilization, 12)
        XCTAssertNotNil(snapshot.fiveHour?.resetAt)
        XCTAssertNotNil(snapshot.sevenDay?.resetAt)
        XCTAssertEqual(snapshot.fiveHour?.resetIn, "4h 18m")
        // Unused 3P bucket (remaining_fraction == 1.0 -> 0% used) stays hidden.
        XCTAssertNil(snapshot.secondaryBucket)
    }

    func testSurfacesThirdPartyBucketWhenUsed() throws {
        let json = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    { "id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.80, "reset_time": "" },
                    { "id": "gemini-5h", "window": "5h", "remaining_fraction": 0.50, "reset_time": "" }
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "buckets": [
                    { "id": "3p-weekly", "window": "weekly", "remaining_fraction": 0.72 }
                  ]
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let snapshot = try parseAgyUsageJSON(json, now: now)
        XCTAssertEqual(snapshot.fiveHour?.utilization, 50)
        XCTAssertNil(snapshot.fiveHour?.resetAt)
        XCTAssertEqual(snapshot.sevenDay?.utilization, 20)
        XCTAssertEqual(snapshot.secondaryBucket?.label, "3P models")
        XCTAssertEqual(snapshot.secondaryBucket?.utilization, 28)
    }

    func testHandlesWeeklyOnlyPlanWithoutFiveHourBucket() throws {
        let json = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    { "id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.35 }
                  ]
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!

        let snapshot = try parseAgyUsageJSON(json, now: now)
        XCTAssertNil(snapshot.fiveHour)
        XCTAssertEqual(snapshot.sevenDay?.utilization, 65)
        XCTAssertEqual(snapshot.pillUtilization, 65)
    }

    func testUtilizationClampsOutOfRangeFractions() {
        XCTAssertEqual(utilizationFromRemainingFraction(1.0), 0)
        XCTAssertEqual(utilizationFromRemainingFraction(0.0), 100)
        XCTAssertEqual(utilizationFromRemainingFraction(1.5), 0)
        XCTAssertEqual(utilizationFromRemainingFraction(-0.3), 100)
        XCTAssertEqual(utilizationFromRemainingFraction(0.004), 100)
        XCTAssertEqual(utilizationFromRemainingFraction(0.996), 0)
    }

    func testEmptyGroupsThrowsNoQuotaBuckets() {
        let json = #"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[]}}}"#.data(using: .utf8)!
        XCTAssertThrowsError(try parseAgyUsageJSON(json, now: now)) { error in
            XCTAssertEqual(error as? GeminiUsageError, .noQuotaBuckets)
        }
    }

    func testInvalidJSONThrowsInvalidJSON() {
        XCTAssertThrowsError(try parseAgyUsageJSON(Data("not json".utf8), now: now)) { error in
            XCTAssertEqual(error as? GeminiUsageError, .invalidJSON)
        }
    }

    func testNonSuccessAuthStatusThrowsNotSignedIn() {
        let json = #"{"status":"ERROR","response":"Please sign in with agy login first"}"#.data(using: .utf8)!
        XCTAssertThrowsError(try parseAgyUsageJSON(json, now: now)) { error in
            XCTAssertEqual(error as? GeminiUsageError, .notSignedIn)
        }
    }
}

// MARK: - CLI discovery & error classification

final class AgyBinaryDiscoveryTests: XCTestCase {
    func testFindsAgyInPathFirst() {
        let found = findAgyBinary(
            pathEnv: "/custom/bin:/usr/bin",
            homeDir: "/Users/test",
            isExecutable: { $0 == "/custom/bin/agy" || $0 == "/opt/homebrew/bin/agy" }
        )
        XCTAssertEqual(found, "/custom/bin/agy")
    }

    func testFallsBackToHomebrewWhenLaunchServicesPathIsMinimal() {
        let found = findAgyBinary(
            pathEnv: "/usr/bin:/bin",
            homeDir: "/Users/test",
            isExecutable: { $0 == "/opt/homebrew/bin/agy" }
        )
        XCTAssertEqual(found, "/opt/homebrew/bin/agy")
    }

    func testFallsBackToUserLocalPaths() {
        let found = findAgyBinary(
            pathEnv: nil,
            homeDir: "/Users/test",
            isExecutable: { $0 == "/Users/test/.local/bin/agy" }
        )
        XCTAssertEqual(found, "/Users/test/.local/bin/agy")
    }

    func testReturnsNilWhenNotInstalled() {
        let found = findAgyBinary(
            pathEnv: "/usr/bin:/bin",
            homeDir: "/Users/test",
            isExecutable: { _ in false }
        )
        XCTAssertNil(found)
    }

    func testClassifiesLoginFailureSeparatelyFromGenericExit() {
        let authErr = classifyAgyFailure(
            exitCode: 1,
            stdout: Data(),
            stderr: Data("Error: user not logged in. Run agy login.".utf8)
        )
        XCTAssertEqual(authErr, .notSignedIn)

        let genericErr = classifyAgyFailure(
            exitCode: 2,
            stdout: Data(),
            stderr: Data("network unreachable".utf8)
        )
        XCTAssertEqual(genericErr, .commandFailed(exitCode: 2, detail: nil))
    }
}

// MARK: - Fallback auto-enable & reset state machine

final class FallbackTrackerTests: XCTestCase {
    func testStaysIdleBelowThreshold() {
        var tracker = FallbackTracker()
        let t = tracker.evaluate(
            claudeFiveHour: 40,
            claudeSevenDay: 98,
            threshold: 99,
            autoEnableConfigured: true,
            manualEnabled: false,
            cliAvailable: true
        )
        XCTAssertEqual(t, .none)
        XCTAssertFalse(tracker.autoActivated)
        XCTAssertFalse(tracker.isFallbackActive(manualEnabled: false))
    }

    func testAutoActivatesOnWeeklyCapEvenWithZeroFiveHour() {
        // Ultra plans have no 5h cap (fiveHour == 0); weekly 99/100% must still trigger.
        var tracker = FallbackTracker()
        let t = tracker.evaluate(
            claudeFiveHour: 0,
            claudeSevenDay: 99,
            threshold: 99,
            autoEnableConfigured: true,
            manualEnabled: false,
            cliAvailable: true
        )
        XCTAssertEqual(t, .autoActivated(window: "weekly", utilization: 99))
        XCTAssertTrue(tracker.autoActivated)
        XCTAssertTrue(tracker.isFallbackActive(manualEnabled: false))

        // Next poll at 100% does not fire a second activation.
        let t2 = tracker.evaluate(
            claudeFiveHour: 0,
            claudeSevenDay: 100,
            threshold: 99,
            autoEnableConfigured: true,
            manualEnabled: false,
            cliAvailable: true
        )
        XCTAssertEqual(t2, .none)
        XCTAssertTrue(tracker.autoActivated)
    }

    func testAutoActivatesOnFiveHourCap() {
        var tracker = FallbackTracker()
        let t = tracker.evaluate(
            claudeFiveHour: 100,
            claudeSevenDay: 35,
            threshold: 99,
            autoEnableConfigured: true,
            manualEnabled: false,
            cliAvailable: true
        )
        XCTAssertEqual(t, .autoActivated(window: "5-hour", utilization: 100))
        XCTAssertTrue(tracker.autoActivated)
    }

    func testDoesNotAutoActivateWithoutCLIOrWhenDisabled() {
        var tracker = FallbackTracker()
        XCTAssertEqual(
            tracker.evaluate(
                claudeFiveHour: 0,
                claudeSevenDay: 100,
                threshold: 99,
                autoEnableConfigured: true,
                manualEnabled: false,
                cliAvailable: false
            ),
            .none
        )
        XCTAssertEqual(
            tracker.evaluate(
                claudeFiveHour: 0,
                claudeSevenDay: 100,
                threshold: 99,
                autoEnableConfigured: false,
                manualEnabled: false,
                cliAvailable: true
            ),
            .none
        )
        XCTAssertFalse(tracker.autoActivated)
    }

    func testAutoDeactivatesWhenClaudeResets() {
        var tracker = FallbackTracker()
        _ = tracker.evaluate(
            claudeFiveHour: 0,
            claudeSevenDay: 100,
            threshold: 99,
            autoEnableConfigured: true,
            manualEnabled: false,
            cliAvailable: true
        )
        XCTAssertTrue(tracker.autoActivated)

        // Friday 2pm: weekly usage drops back to 0%.
        let reset = tracker.evaluate(
            claudeFiveHour: 0,
            claudeSevenDay: 0,
            threshold: 99,
            autoEnableConfigured: true,
            manualEnabled: false,
            cliAvailable: true
        )
        XCTAssertEqual(reset, .autoDeactivated)
        XCTAssertFalse(tracker.autoActivated)
        XCTAssertFalse(tracker.isFallbackActive(manualEnabled: false))
    }

    func testFiveHourResetDeactivatesEvenWhenWeeklyIsHighButUncapped() {
        // Pro/Max user hits 5h = 100% while weekly is 92% (still below 99% cap).
        var tracker = FallbackTracker()
        XCTAssertEqual(
            tracker.evaluate(
                claudeFiveHour: 100,
                claudeSevenDay: 92,
                threshold: 99,
                autoEnableConfigured: true,
                manualEnabled: false,
                cliAvailable: true
            ),
            .autoActivated(window: "5-hour", utilization: 100)
        )
        // 5h resets to 0%; weekly is still 92% (< 99%), so Claude is usable again -> stand down.
        XCTAssertEqual(
            tracker.evaluate(
                claudeFiveHour: 0,
                claudeSevenDay: 92,
                threshold: 99,
                autoEnableConfigured: true,
                manualEnabled: false,
                cliAvailable: true
            ),
            .autoDeactivated
        )
        XCTAssertFalse(tracker.autoActivated)
    }

    func testFiveHourResetStaysActiveWhileWeeklyIsStillCapped() {
        var tracker = FallbackTracker()
        _ = tracker.evaluate(
            claudeFiveHour: 100,
            claudeSevenDay: 100,
            threshold: 99,
            autoEnableConfigured: true,
            manualEnabled: false,
            cliAvailable: true
        )
        // 5h resets, but weekly is still 100% -> must stay on Gemini.
        XCTAssertEqual(
            tracker.evaluate(
                claudeFiveHour: 0,
                claudeSevenDay: 100,
                threshold: 99,
                autoEnableConfigured: true,
                manualEnabled: false,
                cliAvailable: true
            ),
            .none
        )
        XCTAssertTrue(tracker.autoActivated)

        // Weekly finally resets -> stand down.
        XCTAssertEqual(
            tracker.evaluate(
                claudeFiveHour: 0,
                claudeSevenDay: 0,
                threshold: 99,
                autoEnableConfigured: true,
                manualEnabled: false,
                cliAvailable: true
            ),
            .autoDeactivated
        )
        XCTAssertFalse(tracker.autoActivated)
    }

    func testManualDismissDoesNotFightUserUntilNextReset() {
        var tracker = FallbackTracker()
        _ = tracker.evaluate(
            claudeFiveHour: 0,
            claudeSevenDay: 100,
            threshold: 99,
            autoEnableConfigured: true,
            manualEnabled: false,
            cliAvailable: true
        )
        tracker.markManuallyDisabled(claudeCurrentlyCapped: true)
        XCTAssertFalse(tracker.autoActivated)
        XCTAssertTrue(tracker.dismissedForCurrentCap)

        // Next poll still at 100% must stay off.
        XCTAssertEqual(
            tracker.evaluate(
                claudeFiveHour: 0,
                claudeSevenDay: 100,
                threshold: 99,
                autoEnableConfigured: true,
                manualEnabled: false,
                cliAvailable: true
            ),
            .none
        )
        XCTAssertFalse(tracker.autoActivated)

        // After Claude resets, the latch re-arms for a future week.
        XCTAssertEqual(
            tracker.evaluate(
                claudeFiveHour: 0,
                claudeSevenDay: 5,
                threshold: 99,
                autoEnableConfigured: true,
                manualEnabled: false,
                cliAvailable: true
            ),
            .none
        )
        XCTAssertFalse(tracker.dismissedForCurrentCap)

        XCTAssertEqual(
            tracker.evaluate(
                claudeFiveHour: 0,
                claudeSevenDay: 99,
                threshold: 99,
                autoEnableConfigured: true,
                manualEnabled: false,
                cliAvailable: true
            ),
            .autoActivated(window: "weekly", utilization: 99)
        )
    }

    func testManualEnableSurvivesClaudeReset() {
        var tracker = FallbackTracker()
        tracker.markManuallyEnabled()
        let t = tracker.evaluate(
            claudeFiveHour: 0,
            claudeSevenDay: 0,
            threshold: 99,
            autoEnableConfigured: true,
            manualEnabled: true,
            cliAvailable: true
        )
        XCTAssertEqual(t, .none)
        XCTAssertTrue(tracker.isFallbackActive(manualEnabled: true))
    }

    func testEffectiveActiveProviderSnapsBackWhenFallbackInactive() {
        XCTAssertEqual(effectiveActiveProvider(selected: .gemini, fallbackActive: false), .claude)
        XCTAssertEqual(effectiveActiveProvider(selected: .gemini, fallbackActive: true), .gemini)
        XCTAssertEqual(effectiveActiveProvider(selected: .claude, fallbackActive: false), .claude)
    }
}

// MARK: - Settings migration & provider clipboard formatting

final class ProviderSettingsAndClipboardTests: XCTestCase {
    func testLegacySettingsDecodeWithGeminiDefaultsOff() throws {
        // Simulated pre-fallback JSON lacking the new Gemini keys.
        let legacyJSON = #"{"warningThreshold":75,"showRingIcon":true}"#.data(using: .utf8)!
        let settings = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        XCTAssertEqual(settings.warningThreshold, 75)
        XCTAssertTrue(settings.showRingIcon)
        XCTAssertFalse(settings.geminiFallbackEnabled)
        XCTAssertTrue(settings.geminiAutoEnable)
        XCTAssertEqual(settings.geminiAutoEnableThreshold, 99)
        XCTAssertEqual(settings.activeProvider, .claude)
    }

    func testSettingsRoundTripAndClampsThreshold() throws {
        var s = AppSettings()
        s.geminiFallbackEnabled = true
        s.geminiAutoEnable = false
        s.geminiAutoEnableThreshold = 150
        s.activeProvider = .gemini

        let data = try JSONEncoder().encode(s)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertTrue(decoded.geminiFallbackEnabled)
        XCTAssertFalse(decoded.geminiAutoEnable)
        XCTAssertEqual(decoded.geminiAutoEnableThreshold, 100)
        XCTAssertEqual(decoded.activeProvider, .gemini)
    }

    func testProviderClipboardFormatsGeminiSnapshot() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let en = Locale(identifier: "en_US")
        let now = Date(timeIntervalSince1970: 1_794_312_000) // Tue 2026-11-10 12:00 UTC

        let snapshot = ProviderSnapshot(
            provider: .gemini,
            fiveHour: ProviderWindow(utilization: 13, resetAt: now.addingTimeInterval(3 * 3600), resetIn: "3h 0m"),
            sevenDay: ProviderWindow(utilization: 12, resetAt: now.addingTimeInterval(2 * 86400), resetIn: "48h 0m"),
            secondaryBucket: SecondaryBucket(label: "3P models", utilization: 8, resetAt: nil),
            lastUpdated: now
        )
        let text = providerUsageClipboardText(snapshot, now: now, calendar: cal, locale: en)
        XCTAssertEqual(text, "Gemini usage: 5h 13% (resets 3:00 PM) · 7d 12% (resets Thu 12:00 PM) · 3P models 8%")
    }

    func testInlineFallbackMenuBarTextFormatsFiveHourSlashWeeklyAndReset() {
        let now = Date(timeIntervalSince1970: 1_794_312_000)
        let resetIn3h12m = now.addingTimeInterval(3 * 3600 + 12 * 60)

        // Active 5h (> 0%) with reset + weekly -> "57%/21% · 3h12m".
        let both = ProviderSnapshot(
            provider: .gemini,
            fiveHour: ProviderWindow(utilization: 57, resetAt: resetIn3h12m, resetIn: "3h 12m"),
            sevenDay: ProviderWindow(utilization: 21, resetAt: nil, resetIn: nil),
            secondaryBucket: nil,
            lastUpdated: now
        )
        XCTAssertEqual(
            inlineFallbackValueText(snapshot: both, hasLoaded: true, hasError: false, showRemaining: false, now: now),
            "57%/21% · 3h12m"
        )
        // Remaining mode flips both windows to headroom while keeping the 5h reset countdown.
        XCTAssertEqual(
            inlineFallbackValueText(snapshot: both, hasLoaded: true, hasError: false, showRemaining: true, now: now),
            "43%/79% · 3h12m"
        )
        // 5h == 0% hides 5h and its reset countdown, showing only weekly ("21%").
        let zeroFiveHour = ProviderSnapshot(
            provider: .gemini,
            fiveHour: ProviderWindow(utilization: 0, resetAt: resetIn3h12m, resetIn: "3h 12m"),
            sevenDay: ProviderWindow(utilization: 21, resetAt: nil, resetIn: nil),
            secondaryBucket: nil,
            lastUpdated: now
        )
        XCTAssertEqual(
            inlineFallbackValueText(snapshot: zeroFiveHour, hasLoaded: true, hasError: false, showRemaining: false, now: now),
            "21%"
        )
        // Weekly-only plan (5h nil, e.g. future Ultra tier) omits the slash cleanly.
        let weeklyOnly = ProviderSnapshot(
            provider: .gemini,
            fiveHour: nil,
            sevenDay: ProviderWindow(utilization: 21, resetAt: nil, resetIn: nil),
            secondaryBucket: nil,
            lastUpdated: now
        )
        XCTAssertEqual(
            inlineFallbackValueText(snapshot: weeklyOnly, hasLoaded: true, hasError: false, showRemaining: false, now: now),
            "21%"
        )
        // Loading and error states stay explicit instead of showing 0%.
        XCTAssertEqual(
            inlineFallbackValueText(snapshot: .placeholder(for: .gemini), hasLoaded: false, hasError: false, showRemaining: false, now: now),
            "–%"
        )
        XCTAssertEqual(
            inlineFallbackValueText(snapshot: .placeholder(for: .gemini), hasLoaded: false, hasError: true, showRemaining: false, now: now),
            "!"
        )
    }

    func testClaudeHealthDotHiddenAt100PercentCap() {
        XCTAssertTrue(shouldShowClaudeHealthDot(showHealth: true, claudeFiveHour: 20, claudeSevenDay: 99, claudeLoaded: true))
        XCTAssertFalse(shouldShowClaudeHealthDot(showHealth: true, claudeFiveHour: 0, claudeSevenDay: 100, claudeLoaded: true))
        XCTAssertFalse(shouldShowClaudeHealthDot(showHealth: true, claudeFiveHour: 100, claudeSevenDay: 40, claudeLoaded: true))
        XCTAssertFalse(shouldShowClaudeHealthDot(showHealth: false, claudeFiveHour: 10, claudeSevenDay: 10, claudeLoaded: true))
        XCTAssertTrue(shouldShowClaudeHealthDot(showHealth: true, claudeFiveHour: 0, claudeSevenDay: 0, claudeLoaded: false))
    }

    func testCollapsedCappedClaudeRequires100AndActiveFallback() {
        XCTAssertTrue(shouldCollapseCappedClaudeInMenuBar(claudeFiveHour: 0, claudeSevenDay: 100, claudeLoaded: true, fallbackActive: true))
        XCTAssertTrue(shouldCollapseCappedClaudeInMenuBar(claudeFiveHour: 100, claudeSevenDay: 20, claudeLoaded: true, fallbackActive: true))
        XCTAssertFalse(shouldCollapseCappedClaudeInMenuBar(claudeFiveHour: 0, claudeSevenDay: 99, claudeLoaded: true, fallbackActive: true))
        XCTAssertFalse(shouldCollapseCappedClaudeInMenuBar(claudeFiveHour: 0, claudeSevenDay: 100, claudeLoaded: true, fallbackActive: false))
        XCTAssertFalse(shouldCollapseCappedClaudeInMenuBar(claudeFiveHour: 0, claudeSevenDay: 100, claudeLoaded: false, fallbackActive: true))
    }

    func testExplicitNoneSecondaryFallbackPersistsAcrossRoundTrip() throws {
        var s = AppSettings()
        s.secondaryFallbackSlot = .none
        s.tertiaryFallbackSlot = .codex

        let data = try JSONEncoder().encode(s)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(decoded.secondaryFallbackSlot, .none)
        XCTAssertNil(decoded.secondaryFallback)
        XCTAssertEqual(decoded.tertiaryFallbackSlot, .none)
        XCTAssertNil(decoded.tertiaryFallback)
    }

    func testFallbackSlotNormalizationAndInlineSelection() {
        let dedup = normalizedFallbackSlots(secondary: .codex, tertiary: .codex)
        XCTAssertEqual(dedup.secondary, .codex)
        XCTAssertNil(dedup.tertiary)

        let noSec = normalizedFallbackSlots(secondary: nil, tertiary: .codex)
        XCTAssertNil(noSec.secondary)
        XCTAssertNil(noSec.tertiary)

        let noClaude = normalizedFallbackSlots(secondary: .claude, tertiary: .gemini)
        XCTAssertNil(noClaude.secondary)
        XCTAssertNil(noClaude.tertiary)

        let chain = configuredFallbackChain(secondary: .gemini, tertiary: .codex)
        XCTAssertEqual(chain, [.gemini, .codex])

        XCTAssertNil(preferredInlineFallback(activeFallbacks: [], secondaryCapped: false))
        XCTAssertEqual(preferredInlineFallback(activeFallbacks: [.gemini], secondaryCapped: true), .gemini)
        XCTAssertEqual(preferredInlineFallback(activeFallbacks: [.gemini, .codex], secondaryCapped: false), .gemini)
        XCTAssertEqual(preferredInlineFallback(activeFallbacks: [.gemini, .codex], secondaryCapped: true), .codex)

        XCTAssertEqual(effectiveActiveProvider(selected: .codex, activeFallbacks: [.gemini]), .claude)
        XCTAssertEqual(effectiveActiveProvider(selected: .codex, activeFallbacks: [.gemini, .codex]), .codex)
    }
}

// MARK: - Codex CLI (`codex app-server --stdio`) parsing & discovery

final class CodexUsageParsingTests: XCTestCase {
    // 2026-12-17T02:00:00Z
    private let now = Date(timeIntervalSince1970: 1_797_472_800)

    func testParsesLiveFreeTierMonthlyPayload() throws {
        let json = """
        {
          "id": 2,
          "result": {
            "ordinaryUsageAllowed": true,
            "rateLimits": {
              "limitId": "codex",
              "primary": {
                "usedPercent": 0,
                "windowDurationMins": 43200,
                "resetsAt": 1800067199
              },
              "secondary": null,
              "planType": "free"
            }
          }
        }
        """.data(using: .utf8)!

        let snapshot = try parseCodexRateLimitsJSON(json, now: now)
        XCTAssertEqual(snapshot.provider, .codex)
        XCTAssertNil(snapshot.fiveHour)
        XCTAssertEqual(snapshot.sevenDay?.utilization, 0)
        XCTAssertEqual(snapshot.sevenDay?.label, "Month")
        XCTAssertNotNil(snapshot.sevenDay?.resetAt)
        XCTAssertEqual(snapshot.planLabel, "Free")
        XCTAssertEqual(
            inlineFallbackValueText(snapshot: snapshot, hasLoaded: true, hasError: false, showRemaining: false, now: now),
            "0%"
        )
    }

    func testParsesPaidFiveHourAndWeeklyPayload() throws {
        let fiveReset = Int(now.addingTimeInterval(2 * 3600 + 30 * 60).timeIntervalSince1970)
        let weekReset = Int(now.addingTimeInterval(5 * 86400).timeIntervalSince1970)
        let json = """
        {
          "id": 2,
          "result": {
            "rateLimits": {
              "limitId": "codex",
              "primary": {
                "usedPercent": 41.6,
                "windowDurationMins": 300,
                "resetsAt": \(fiveReset)
              },
              "secondary": {
                "usedPercent": 18.2,
                "windowDurationMins": 10080,
                "resetsAt": \(weekReset)
              },
              "planType": "plus"
            }
          }
        }
        """.data(using: .utf8)!

        let snapshot = try parseCodexRateLimitsJSON(json, now: now)
        XCTAssertEqual(snapshot.provider, .codex)
        XCTAssertEqual(snapshot.fiveHour?.utilization, 42)
        XCTAssertEqual(snapshot.sevenDay?.utilization, 18)
        XCTAssertEqual(snapshot.sevenDay?.label, "Week")
        XCTAssertEqual(snapshot.planLabel, "Plus")
        XCTAssertEqual(
            inlineFallbackValueText(snapshot: snapshot, hasLoaded: true, hasError: false, showRemaining: false, now: now),
            "42%/18% · 2h30m"
        )
    }

    func testFallsBackToRateLimitsByLimitId() throws {
        let json = """
        {
          "id": 2,
          "result": {
            "rateLimits": null,
            "rateLimitsByLimitId": {
              "codex": {
                "limitId": "codex",
                "primary": { "usedPercent": 15, "windowDurationMins": 10080, "resetsAt": 0 },
                "secondary": null,
                "planType": "pro"
              }
            }
          }
        }
        """.data(using: .utf8)!

        let snapshot = try parseCodexRateLimitsJSON(json, now: now)
        XCTAssertEqual(snapshot.sevenDay?.utilization, 15)
        XCTAssertNil(snapshot.sevenDay?.resetAt)
        XCTAssertEqual(snapshot.planLabel, "Pro")
    }

    func testRPCAuthErrorThrowsNotSignedIn() {
        let json = #"{"id":2,"error":{"code":-32000,"message":"Unauthorized: please run codex login"}}"#.data(using: .utf8)!
        XCTAssertThrowsError(try parseCodexRateLimitsJSON(json, now: now)) { error in
            XCTAssertEqual(error as? CodexUsageError, .notSignedIn)
        }
    }

    func testInvalidJSONAndMissingBucketsThrow() {
        XCTAssertThrowsError(try parseCodexRateLimitsJSON(Data("nope".utf8), now: now)) { error in
            XCTAssertEqual(error as? CodexUsageError, .invalidJSON)
        }
        let empty = #"{"id":2,"result":{"rateLimits":{"limitId":"codex","primary":null,"secondary":null}}}"#.data(using: .utf8)!
        XCTAssertThrowsError(try parseCodexRateLimitsJSON(empty, now: now)) { error in
            XCTAssertEqual(error as? CodexUsageError, .noQuotaBuckets)
        }
    }

    func testCodexBinaryDiscoveryFallsBackToHomebrew() {
        let found = findCodexBinary(
            pathEnv: "/usr/bin:/bin",
            homeDir: "/Users/test",
            isExecutable: { $0 == "/opt/homebrew/bin/codex" }
        )
        XCTAssertEqual(found, "/opt/homebrew/bin/codex")

        let missing = findCodexBinary(
            pathEnv: "/usr/bin:/bin",
            homeDir: "/Users/test",
            isExecutable: { _ in false }
        )
        XCTAssertNil(missing)
    }
}

// MARK: - Notification copy tests

final class ProviderNotificationCopyTests: XCTestCase {
    func testFallbackActivatedNotificationIsFactualForClaudeAndSecondaryCascade() {
        let claudeCap = fallbackActivatedNotification(
            upstream: .claude,
            fallback: .gemini,
            window: "weekly",
            utilization: 100
        )
        XCTAssertEqual(claudeCap.title, "Claude weekly limit reached (100%)")
        XCTAssertEqual(claudeCap.body, "Showing Gemini quota alongside Claude in your menu bar.")
        XCTAssertFalse(claudeCap.isCritical)

        let claudePrep = fallbackActivatedNotification(
            upstream: .claude,
            fallback: .codex,
            window: "5-hour",
            utilization: 99
        )
        XCTAssertEqual(claudePrep.title, "Claude 5-hour usage at 99%")
        XCTAssertEqual(claudePrep.body, "Showing Codex quota alongside Claude in your menu bar.")

        let cascade = fallbackActivatedNotification(
            upstream: .gemini,
            fallback: .codex,
            window: "weekly",
            utilization: 100
        )
        XCTAssertEqual(cascade.title, "Gemini weekly limit reached (100%)")
        XCTAssertEqual(cascade.body, "Showing Codex quota in your menu bar.")
    }

    func testClaudeUsageAlertPopulatesConfiguredSecondaryWithoutBeingPushy() {
        let withGemini = claudeUsageAlertNotification(alert: .critical, usage: 92, secondaryFallback: .gemini)
        XCTAssertTrue(withGemini.isCritical)
        XCTAssertEqual(withGemini.body, "You've used 92% of your Claude weekly quota. Gemini is configured as your fallback.")

        let withCodex = claudeUsageAlertNotification(alert: .critical, usage: 95, secondaryFallback: .codex)
        XCTAssertEqual(withCodex.body, "You've used 95% of your Claude weekly quota. Codex is configured as your fallback.")

        let noFallback = claudeUsageAlertNotification(alert: .critical, usage: 90, secondaryFallback: nil)
        XCTAssertEqual(noFallback.body, "You've used 90% of your Claude weekly quota. Consider pausing non-essential tasks.")

        let warning = claudeUsageAlertNotification(alert: .warning, usage: 80, secondaryFallback: .gemini)
        XCTAssertFalse(warning.isCritical)
        XCTAssertEqual(warning.body, "You've used 80% of your Claude weekly quota.")
    }

    func testClaudeResetNotificationsIdentifyClaudeAndStandDown() {
        let plain = claudeResetNotification(window: "weekly", fallbackStoodDown: false)
        XCTAssertEqual(plain.title, "Claude weekly limit reset")
        XCTAssertTrue(plain.body.contains("full quota available again"))

        let stoodDown = claudeResetNotification(window: "5-hour", fallbackStoodDown: true)
        XCTAssertEqual(stoodDown.title, "Claude 5-hour session reset")
        XCTAssertTrue(stoodDown.body.contains("back to Claude in the menu bar"))
    }
}
