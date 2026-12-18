import XCTest
import AppKit
@testable import ClaudeGlance

final class V114FeaturesTests: XCTestCase {

    // MARK: - Opt-in menu-bar threshold tinting

    func testMenuBarUsageColorRespectsOptInAndThresholds() {
        // Off by default: always neutral label color.
        XCTAssertEqual(
            menuBarUsageColor(peakUtilization: 99, warningThreshold: 80, criticalThreshold: 90, enabled: false),
            .labelColor
        )
        // Enabled: neutral below warning, amber at warning, red at critical.
        XCTAssertEqual(
            menuBarUsageColor(peakUtilization: 79, warningThreshold: 80, criticalThreshold: 90, enabled: true),
            .labelColor
        )
        XCTAssertEqual(
            menuBarUsageColor(peakUtilization: 80, warningThreshold: 80, criticalThreshold: 90, enabled: true),
            .systemOrange
        )
        XCTAssertEqual(
            menuBarUsageColor(peakUtilization: 90, warningThreshold: 80, criticalThreshold: 90, enabled: true),
            .systemRed
        )
    }

    // MARK: - Global shortcut provider cycling

    func testNextCycledProviderRotatesAcrossActiveFallbacks() {
        XCTAssertEqual(nextCycledProvider(current: .claude, activeFallbacks: []), .claude)
        XCTAssertEqual(nextCycledProvider(current: .claude, activeFallbacks: [.gemini]), .gemini)
        XCTAssertEqual(nextCycledProvider(current: .gemini, activeFallbacks: [.gemini]), .claude)

        let three: [ProviderID] = [.claudeSecondary, .gemini]
        XCTAssertEqual(nextCycledProvider(current: .claude, activeFallbacks: three), .claudeSecondary)
        XCTAssertEqual(nextCycledProvider(current: .claudeSecondary, activeFallbacks: three), .gemini)
        XCTAssertEqual(nextCycledProvider(current: .gemini, activeFallbacks: three), .claude)

        // Unknown/removed active provider snaps back to Claude.
        XCTAssertEqual(nextCycledProvider(current: .codex, activeFallbacks: [.gemini]), .claude)
    }

    // MARK: - Multi-provider statusline sidecar & standalone script

    func testStatusLineTextIncludesActiveFallbackAndCollapsesWhenCapped() {
        // Claude-only unchanged.
        XCTAssertEqual(
            statusLineText(fiveHourPct: 35, sevenDayPct: 71, sonnetPct: nil),
            "5h 35% · 7d 71%"
        )
        // Claude under cap with active fallback appends fallback readout.
        XCTAssertEqual(
            statusLineText(fiveHourPct: 35, sevenDayPct: 99, sonnetPct: nil,
                           fallbackLabel: "Gemini", fallbackLine: "28%/14% · 3h12m"),
            "5h 35% · 7d 99% →Gemini 28%/14% · 3h12m"
        )
        // Claude at 100% collapses to Ø →Provider mirroring the menu bar.
        XCTAssertEqual(
            statusLineText(fiveHourPct: 100, sevenDayPct: 60, sonnetPct: nil,
                           fallbackLabel: "Work", fallbackLine: "15%/22%"),
            "Ø →Work 15%/22%"
        )
        // Strips double quotes from custom labels so jq-less sed extraction stays safe.
        let sanitized = statusLineText(fiveHourPct: 100, sevenDayPct: 100, sonnetPct: nil,
                                       fallbackLabel: #"My "Tool""#, fallbackLine: "12%")
        XCTAssertFalse(sanitized.contains("\""))
        XCTAssertEqual(sanitized, "Ø →My Tool 12%")
    }

    func testBuildStatusExportPopulatesFallbackFields() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let usage = UsageSnapshot(
            fiveHourUtilization: 100, sevenDayUtilization: 100,
            sevenDaySonnetUtilization: nil, fiveHourResetIn: nil, sevenDayResetIn: nil,
            fiveHourResetAt: nil, sevenDayResetAt: nil, lastUpdated: now,
            weeklySessions: 0, weeklyMessages: 0, weeklyTokens: 0,
            extraUsageEnabled: nil, extraUsageUtilization: nil,
            extraUsageUsedCents: nil, extraUsageLimitCents: nil
        )
        let export = buildStatusExport(
            usage: usage,
            burn: nil,
            metrics: .empty,
            hasLoaded: true,
            signedIn: true,
            activeProvider: .gemini,
            fallbackLabel: "Gemini",
            fallbackLine: "28%/14%",
            now: now
        )
        XCTAssertEqual(export.activeProvider, "gemini")
        XCTAssertEqual(export.fallbackLabel, "Gemini")
        XCTAssertEqual(export.fallbackLine, "28%/14%")
        XCTAssertEqual(export.line, "Ø →Gemini 28%/14%")
    }

    func testTerminalSnippetsForTmuxStarshipAndCodex() {
        let path = "/Users/dev/My Home/.claude/claudeglance-statusline.sh"
        XCTAssertEqual(
            StatusLineSetup.standaloneCommand(forPath: path),
            "'/Users/dev/My Home/.claude/claudeglance-statusline.sh' --plain"
        )
        XCTAssertTrue(StatusLineSetup.tmuxSnippet(forPath: path).contains("--plain"))
        XCTAssertTrue(StatusLineSetup.starshipSnippet(forPath: path).contains("[custom.claudeglance]"))
        XCTAssertTrue(StatusLineSetup.starshipSnippet(forPath: path).contains("--plain"))
        XCTAssertTrue(StatusLineSetup.codexTuiSnippet.contains("five-hour-limit"))
        XCTAssertTrue(StatusLineSetup.codexTuiSnippet.contains("weekly-limit"))
    }

    func testBundledStatusLineScriptRunsInPlainModeWithoutReadingStdin() throws {
        let script = try XCTUnwrap(Bundle.main.url(forResource: StatusLineSetup.scriptResource, withExtension: "sh"))
        let tempHome = FileManager.default.temporaryDirectory.appendingPathComponent("cg-plain-\(UUID().uuidString)")
        let appSupport = tempHome.appendingPathComponent("Library/Application Support/ClaudeGlance", isDirectory: true)
        try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempHome) }

        let now = Date()
        let usage = UsageSnapshot(
            fiveHourUtilization: 100, sevenDayUtilization: 100,
            sevenDaySonnetUtilization: nil, fiveHourResetIn: nil, sevenDayResetIn: nil,
            fiveHourResetAt: nil, sevenDayResetAt: nil, lastUpdated: now,
            weeklySessions: 0, weeklyMessages: 0, weeklyTokens: 0,
            extraUsageEnabled: nil, extraUsageUtilization: nil,
            extraUsageUsedCents: nil, extraUsageLimitCents: nil
        )
        let export = buildStatusExport(
            usage: usage, burn: nil, metrics: .empty,
            hasLoaded: true, signedIn: true,
            activeProvider: .gemini, fallbackLabel: "Gemini", fallbackLine: "28%/14%",
            now: now
        )
        StatusLineExporter.write(export, to: appSupport.appendingPathComponent("status.json"))

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/bash")
        proc.arguments = [script.path, "--plain"]
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = tempHome.path
        proc.environment = env
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        // Deliberately leave stdin open (pipe with no writer closed) to prove --plain never blocks on stdin.
        let inPipe = Pipe()
        proc.standardInput = inPipe
        try proc.run()
        proc.waitUntilExit()
        inPipe.fileHandleForWriting.closeFile()

        let output = String(decoding: outPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(proc.terminationStatus, 0)
        XCTAssertEqual(output, "Ø →Gemini 28%/14%")
    }

    // MARK: - AppSettings migration

    func testLegacySettingsDecodeDefaultsNewV114TogglesOff() throws {
        let legacy = #"{"showMenuBarIcon":true}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacy)
        XCTAssertFalse(decoded.tintMenuBarByThreshold)
        XCTAssertFalse(decoded.globalShortcutEnabled)
    }
}
