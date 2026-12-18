import Foundation

struct AppSettings: Codable {
    var warningThreshold: Double = 80.0
    var criticalThreshold: Double = 90.0
    var notificationsEnabled: Bool = true
    // Notify when a 5h/7d window resets after you were near its limit.
    var resetNotificationsEnabled: Bool = true

    // Dual-ring usage gauge in the menu bar (outer = 5h, inner = 7d). Off by
    // default so the clean text display stays the out-of-box look.
    var showRingIcon: Bool = false

    // Granular menu-bar element toggles. Defaults preserve the previous
    // "compact" behavior: two percentages + the 5h reset countdown.
    var showFiveHour: Bool = true
    var showSevenDay: Bool = true
    var showSonnet: Bool = false
    var showFiveHourReset: Bool = true
    var showSevenDayReset: Bool = false

    // Colored Claude service-health dot in the menu bar (status.claude.com).
    var showHealth: Bool = true

    // "Today" activity section in the menu, from local Claude Code logs.
    var showActivity: Bool = true

    // "Usage credits" on/off status row in the menu (extra_usage from OAuth).
    var showUsageCredits: Bool = true

    // Per-session context-window fill in the menu (from local Claude Code logs).
    // Off by default — a power-user "second glance" that keeps the default clean.
    var showContextWindow: Bool = false

    // Today's composite session-health grade (A–F) in the menu. Opt-in.
    var showSessionGrade: Bool = false

    // [29] 30-day service-status uptime bar under the health row. Opt-in.
    var showUptimeHistory: Bool = false

    // [19] Show remaining headroom ("84% left") instead of used ("16%").
    var showRemaining: Bool = false
    // [21] Show the menu-bar icon/glyph. Off = text-only menu bar.
    var showMenuBarIcon: Bool = true
    // Opt-in menu-bar threshold tinting (amber at warning, red at critical).
    var tintMenuBarByThreshold: Bool = false
    // Opt-in global keyboard shortcuts (⌃⌥G open menu, ⌃⌥P cycle provider).
    var globalShortcutEnabled: Bool = false
    // [22] How often to poll the OAuth usage endpoint, in minutes (1–30).
    var usageRefreshMinutes: Int = 5

    // Fallback provider chain (Secondary + optional Third, e.g. Gemini / Codex / Custom).
    // Stored as non-optional `FallbackSlot` so explicit "None" persists across
    // launches instead of falling back to the legacy default.
    #if MAC_APP_STORE
    var secondaryFallbackSlot: FallbackSlot = .none
    #else
    var secondaryFallbackSlot: FallbackSlot = .gemini
    #endif
    var tertiaryFallbackSlot: FallbackSlot = .none
    var geminiFallbackEnabled: Bool = false
    // Automatically enable configured fallback in prep when upstream reaches
    // `geminiAutoEnableThreshold`% on 5h or weekly (only when its CLI is installed).
    var geminiAutoEnable: Bool = true
    var geminiAutoEnableThreshold: Int = 99
    // User-editable label for a second Claude account (e.g. "Work" or "Claude 2").
    var secondaryClaudeName: String = "Claude 2"
    // Custom script fallback configuration (used when a slot is set to `.custom`).
    var customFallbackScriptPath: String = ""
    var customFallbackName: String = "Custom"
    // Include local Antigravity & Codex transcripts in Today's activity, streak,
    // heatmap, cost, and Wrapped stats so streaks survive Claude cap periods.
    var includeFallbackActivity: Bool = true
    // Currently viewed provider in the menu bar and dropdown menu.
    var activeProvider: ProviderID = .claude

    var secondaryFallback: ProviderID? {
        get { secondaryFallbackSlot.provider }
        set { secondaryFallbackSlot = FallbackSlot(provider: newValue) }
    }
    var tertiaryFallback: ProviderID? {
        get { tertiaryFallbackSlot.provider }
        set { tertiaryFallbackSlot = FallbackSlot(provider: newValue) }
    }

    var isConfigured: Bool { true }

    init() {}

    // Custom decoding so older saved settings (which lacked these keys, or had
    // the removed `compactDisplay` key) migrate gracefully to the defaults
    // above instead of failing to decode and wiping all other settings.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        warningThreshold = try c.decodeIfPresent(Double.self, forKey: .warningThreshold) ?? 80.0
        criticalThreshold = try c.decodeIfPresent(Double.self, forKey: .criticalThreshold) ?? 90.0
        notificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? true
        resetNotificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .resetNotificationsEnabled) ?? true
        showRingIcon = try c.decodeIfPresent(Bool.self, forKey: .showRingIcon) ?? false
        showFiveHour = try c.decodeIfPresent(Bool.self, forKey: .showFiveHour) ?? true
        showSevenDay = try c.decodeIfPresent(Bool.self, forKey: .showSevenDay) ?? true
        showSonnet = try c.decodeIfPresent(Bool.self, forKey: .showSonnet) ?? false
        showFiveHourReset = try c.decodeIfPresent(Bool.self, forKey: .showFiveHourReset) ?? true
        showSevenDayReset = try c.decodeIfPresent(Bool.self, forKey: .showSevenDayReset) ?? false
        showHealth = try c.decodeIfPresent(Bool.self, forKey: .showHealth) ?? true
        showActivity = try c.decodeIfPresent(Bool.self, forKey: .showActivity) ?? true
        showUsageCredits = try c.decodeIfPresent(Bool.self, forKey: .showUsageCredits) ?? true
        showContextWindow = try c.decodeIfPresent(Bool.self, forKey: .showContextWindow) ?? false
        showSessionGrade = try c.decodeIfPresent(Bool.self, forKey: .showSessionGrade) ?? false
        showUptimeHistory = try c.decodeIfPresent(Bool.self, forKey: .showUptimeHistory) ?? false
        showRemaining = try c.decodeIfPresent(Bool.self, forKey: .showRemaining) ?? false
        showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? true
        tintMenuBarByThreshold = try c.decodeIfPresent(Bool.self, forKey: .tintMenuBarByThreshold) ?? false
        globalShortcutEnabled = try c.decodeIfPresent(Bool.self, forKey: .globalShortcutEnabled) ?? false
        usageRefreshMinutes = try c.decodeIfPresent(Int.self, forKey: .usageRefreshMinutes) ?? 5
        #if MAC_APP_STORE
        let defaultSec: FallbackSlot = .none
        #else
        let defaultSec: FallbackSlot = .gemini
        #endif
        let rawSec = try c.decodeIfPresent(FallbackSlot.self, forKey: .secondaryFallbackSlot) ?? defaultSec
        let rawTert = try c.decodeIfPresent(FallbackSlot.self, forKey: .tertiaryFallbackSlot) ?? .none
        let decodedSec = FallbackSlot.availableChoices.contains(rawSec) ? rawSec : .none
        let decodedTert = FallbackSlot.availableChoices.contains(rawTert) ? rawTert : .none
        let norm = normalizedFallbackSlots(secondary: decodedSec.provider, tertiary: decodedTert.provider)
        secondaryFallbackSlot = FallbackSlot(provider: norm.secondary)
        tertiaryFallbackSlot = FallbackSlot(provider: norm.tertiary)
        geminiFallbackEnabled = try c.decodeIfPresent(Bool.self, forKey: .geminiFallbackEnabled) ?? false
        geminiAutoEnable = try c.decodeIfPresent(Bool.self, forKey: .geminiAutoEnable) ?? true
        geminiAutoEnableThreshold = clampedFallbackThreshold(
            try c.decodeIfPresent(Int.self, forKey: .geminiAutoEnableThreshold) ?? 99
        )
        secondaryClaudeName = try c.decodeIfPresent(String.self, forKey: .secondaryClaudeName) ?? "Claude 2"
        customFallbackScriptPath = try c.decodeIfPresent(String.self, forKey: .customFallbackScriptPath) ?? ""
        customFallbackName = try c.decodeIfPresent(String.self, forKey: .customFallbackName) ?? "Custom"
        includeFallbackActivity = try c.decodeIfPresent(Bool.self, forKey: .includeFallbackActivity) ?? true
        activeProvider = try c.decodeIfPresent(ProviderID.self, forKey: .activeProvider) ?? .claude
    }
}

// MARK: - Display helpers

/// The percentage to display for a usage window, given the used-vs-remaining
/// preference [#19]. Used shows utilization; remaining shows headroom (100−used).
func displayedUsagePercent(utilization: Int, showRemaining: Bool) -> Int {
    showRemaining ? max(0, 100 - utilization) : utilization
}

/// Clamp a configured refresh interval to a sane 1–30 minute range [#22].
func clampedRefreshMinutes(_ minutes: Int) -> Int { min(30, max(1, minutes)) }

struct UsageSnapshot {
    let fiveHourUtilization: Int
    let sevenDayUtilization: Int
    let sevenDaySonnetUtilization: Int?
    let fiveHourResetIn: String?
    let sevenDayResetIn: String?
    let fiveHourResetAt: Date?
    let sevenDayResetAt: Date?
    let lastUpdated: Date
    let weeklySessions: Int
    let weeklyMessages: Int
    let weeklyTokens: Int

    // "Usage credits" (extra_usage) state from the OAuth usage endpoint.
    // nil = the response carried no extra_usage object (state unknown → hide row).
    let extraUsageEnabled: Bool?
    // Percent of the monthly credit limit used, when enabled and reported.
    let extraUsageUtilization: Int?
    // Overage spend so far, and the monthly cap, in cents (when enabled/reported).
    let extraUsageUsedCents: Int?
    let extraUsageLimitCents: Int?

    var displayText: String { "\(sevenDayUtilization)%" }
    var menuBarPrimaryText: String { "5hr: \(fiveHourUtilization)%" }
    var menuBarSecondaryText: String { "Week: \(sevenDayUtilization)%" }

    static var placeholder: UsageSnapshot {
        UsageSnapshot(
            fiveHourUtilization: 0,
            sevenDayUtilization: 0,
            sevenDaySonnetUtilization: nil,
            fiveHourResetIn: nil,
            sevenDayResetIn: nil,
            fiveHourResetAt: nil,
            sevenDayResetAt: nil,
            lastUpdated: Date(),
            weeklySessions: 0,
            weeklyMessages: 0,
            weeklyTokens: 0,
            extraUsageEnabled: nil,
            extraUsageUtilization: nil,
            extraUsageUsedCents: nil,
            extraUsageLimitCents: nil
        )
    }
}
