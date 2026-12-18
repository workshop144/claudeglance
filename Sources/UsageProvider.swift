import Foundation

// MARK: - Provider identity & capabilities

/// Usage providers ClaudeGlance can track. Claude is always the primary
/// subscription; secondary and optional third providers act as opt-in (or
/// auto-prepared) fallbacks when Claude hits its limit.
enum ProviderID: String, Codable, CaseIterable, Identifiable, Equatable, Hashable {
    case claude
    case claudeSecondary
    case gemini
    case codex
    case custom

    var id: String { rawValue }

    /// Providers eligible to fill the Secondary / Third fallback slots.
    /// Sandboxed Mac App Store builds expose only cloud-OAuth providers
    /// (second Claude account), omitting local CLI/script subprocesses.
    static var fallbackCandidates: [ProviderID] {
        #if MAC_APP_STORE
        return [.claudeSecondary]
        #else
        return [.claudeSecondary, .gemini, .codex, .custom]
        #endif
    }

    var displayName: String {
        switch self {
        case .claude:          return "Claude"
        case .claudeSecondary: return "Claude 2"
        case .gemini:          return "Gemini"
        case .codex:           return "Codex"
        case .custom:          return "Custom"
        }
    }

    var fullDisplayName: String {
        switch self {
        case .claude:          return "Claude"
        case .claudeSecondary: return "Second Claude account"
        case .gemini:          return "Gemini (Antigravity)"
        case .codex:           return "Codex (OpenAI)"
        case .custom:          return "Custom script"
        }
    }

    var menuSymbolName: String {
        switch self {
        case .claude:          return "chart.pie"
        case .claudeSecondary: return "person.2.fill"
        case .gemini:          return "sparkles"
        case .codex:           return "terminal"
        case .custom:          return "applescript"
        }
    }

    /// Subtle menu-bar tag shown only when viewing a non-primary provider, so you
    /// never mistake a fallback's percentages for Claude's. nil for Claude keeps
    /// the default menu bar completely unchanged.
    var menuBarBadge: String? {
        switch self {
        case .claude:          return nil
        case .claudeSecondary: return "Claude 2"
        case .gemini:          return "Gemini"
        case .codex:           return "Codex"
        case .custom:          return "Custom"
        }
    }

    var capabilities: ProviderCapabilities {
        switch self {
        case .claude:          return .all
        case .claudeSecondary: return [.usageCredits, .secondaryModelBucket]
        case .gemini:          return [.secondaryModelBucket]
        case .codex:           return []
        case .custom:          return []
        }
    }
}

/// Capabilities a provider supports. Secondary providers degrade gracefully to a
/// clean quota-only glance rather than showing empty stubs for Claude-only features.
struct ProviderCapabilities: OptionSet, Equatable {
    let rawValue: Int

    static let serviceHealth        = ProviderCapabilities(rawValue: 1 << 0)
    static let usageCredits         = ProviderCapabilities(rawValue: 1 << 1)
    static let localActivity        = ProviderCapabilities(rawValue: 1 << 2)
    static let contextWindow        = ProviderCapabilities(rawValue: 1 << 3)
    static let sessionGrade         = ProviderCapabilities(rawValue: 1 << 4)
    static let dashboard            = ProviderCapabilities(rawValue: 1 << 5)
    static let wrapped              = ProviderCapabilities(rawValue: 1 << 6)
    static let statusLine           = ProviderCapabilities(rawValue: 1 << 7)
    static let secondaryModelBucket = ProviderCapabilities(rawValue: 1 << 8)

    static let all: ProviderCapabilities = [
        .serviceHealth, .usageCredits, .localActivity, .contextWindow,
        .sessionGrade, .dashboard, .wrapped, .statusLine, .secondaryModelBucket
    ]
}

// MARK: - Normalized provider snapshot

/// One utilization window (e.g. 5-hour session, 7-day weekly, or 30-day monthly)
/// for any provider.
struct ProviderWindow: Equatable {
    /// Percentage used (0–100). Converted to remaining headroom at render time
    /// when `AppSettings.showRemaining` is enabled.
    let utilization: Int
    let resetAt: Date?
    let resetIn: String?
    /// Optional human label for non-standard window lengths (e.g. "Month" for
    /// Codex Free tier's 30-day rolling window). Defaults to nil -> "Week".
    let label: String?

    init(utilization: Int, resetAt: Date?, resetIn: String?, label: String? = nil) {
        self.utilization = utilization
        self.resetAt = resetAt
        self.resetIn = resetIn
        self.label = label
    }
}

/// An optional model-group bucket surfaced below the primary 5h/7d windows
/// (Sonnet on Claude; Claude & GPT third-party quota on Antigravity).
struct SecondaryBucket: Equatable {
    let label: String
    let utilization: Int
    let resetAt: Date?
}

/// Provider-agnostic quota reading used by the menu bar, dropdown switcher, and
/// clipboard formatter.
struct ProviderSnapshot: Equatable {
    let provider: ProviderID
    let fiveHour: ProviderWindow?
    let sevenDay: ProviderWindow?
    let secondaryBucket: SecondaryBucket?
    /// Optional plan tag reported by the provider (e.g. "Free", "Plus", "Pro").
    let planLabel: String?
    let lastUpdated: Date

    init(
        provider: ProviderID,
        fiveHour: ProviderWindow?,
        sevenDay: ProviderWindow?,
        secondaryBucket: SecondaryBucket?,
        planLabel: String? = nil,
        lastUpdated: Date
    ) {
        self.provider = provider
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.secondaryBucket = secondaryBucket
        self.planLabel = planLabel
        self.lastUpdated = lastUpdated
    }

    /// Headline percentage for the compact switcher pill (prefers the long
    /// window since weekly/monthly caps drive multi-day switching; falls back to 5h).
    var pillUtilization: Int? {
        sevenDay?.utilization ?? fiveHour?.utilization
    }

    /// Highest utilization across reported windows (used for cascading fallback
    /// checks when a Secondary provider itself hits its limit).
    var peakUtilization: Int {
        max(fiveHour?.utilization ?? 0, sevenDay?.utilization ?? 0)
    }

    static func placeholder(for provider: ProviderID) -> ProviderSnapshot {
        ProviderSnapshot(
            provider: provider,
            fiveHour: nil,
            sevenDay: nil,
            secondaryBucket: nil,
            planLabel: nil,
            lastUpdated: Date()
        )
    }
}

extension UsageSnapshot {
    /// Adapts Claude's native snapshot into the shared provider model.
    func asProviderSnapshot() -> ProviderSnapshot {
        ProviderSnapshot(
            provider: .claude,
            fiveHour: ProviderWindow(
                utilization: fiveHourUtilization,
                resetAt: fiveHourResetAt,
                resetIn: fiveHourResetIn
            ),
            sevenDay: ProviderWindow(
                utilization: sevenDayUtilization,
                resetAt: sevenDayResetAt,
                resetIn: sevenDayResetIn
            ),
            secondaryBucket: sevenDaySonnetUtilization.map {
                SecondaryBucket(label: "Sonnet", utilization: $0, resetAt: nil)
            },
            lastUpdated: lastUpdated
        )
    }
}

// MARK: - Fallback slot normalization (pure, testable)

/// Non-optional Codable choice for a fallback slot so an explicit "None"
/// serializes as `"none"` (instead of an omitted key) and survives restarts.
enum FallbackSlot: String, Codable, CaseIterable, Identifiable, Equatable, Hashable {
    case none
    case claudeSecondary
    case gemini
    case codex
    case custom

    var id: String { rawValue }

    var provider: ProviderID? {
        switch self {
        case .none:            return nil
        case .claudeSecondary: return .claudeSecondary
        case .gemini:          return .gemini
        case .codex:           return .codex
        case .custom:          return .custom
        }
    }

    init(provider: ProviderID?) {
        switch provider {
        case .claudeSecondary: self = .claudeSecondary
        case .gemini:          self = .gemini
        case .codex:           self = .codex
        case .custom:          self = .custom
        case .claude, .none:   self = .none
        }
    }

    var displayName: String {
        provider?.fullDisplayName ?? "None"
    }

    /// Slots selectable in Settings for this build flavor.
    static var availableChoices: [FallbackSlot] {
        #if MAC_APP_STORE
        return [.none, .claudeSecondary]
        #else
        return allCases
        #endif
    }
}

/// Keep the Secondary / Third fallback slots clean and conflict-free:
/// - Claude can never be placed in a fallback slot (it is always primary).
/// - If Secondary is nil, Third is also nil (no dangling third slot).
/// - Secondary and Third cannot refer to the same provider.
func normalizedFallbackSlots(
    secondary: ProviderID?,
    tertiary: ProviderID?
) -> (secondary: ProviderID?, tertiary: ProviderID?) {
    let sec = secondary.flatMap { $0 == .claude ? nil : $0 }
    guard let sec else { return (nil, nil) }
    let tert = tertiary.flatMap { ($0 == .claude || $0 == sec) ? nil : $0 }
    return (sec, tert)
}

/// Ordered list of configured fallback providers (0, 1, or 2 elements).
func configuredFallbackChain(secondary: ProviderID?, tertiary: ProviderID?) -> [ProviderID] {
    let (sec, tert) = normalizedFallbackSlots(secondary: secondary, tertiary: tertiary)
    return [sec, tert].compactMap { $0 }
}

// MARK: - Fallback auto-activation policy (pure, testable)

/// State change produced when evaluating an upstream provider's reading against
/// a fallback tier's auto-enable rules.
enum FallbackTransition: Equatable {
    case none
    /// Upstream crossed the configured threshold; fallback was automatically
    /// turned on in prep so its quota is ready when the user switches over.
    case autoActivated(window: String, utilization: Int)
    /// Upstream's constrained window(s) dropped back below the re-arm margin;
    /// an auto-activated fallback can cleanly stand down.
    case autoDeactivated
}

/// Pure state machine governing automatic fallback preparation and stand-down
/// for one tier (Claude -> Secondary, or Secondary -> Third).
struct FallbackTracker: Equatable {
    private(set) var autoActivated: Bool = false
    private(set) var dismissedForCurrentCap: Bool = false
    /// Tracks which window(s) were at/above threshold while auto-activated so a
    /// 5h reset cleanly stands down even if weekly is e.g. 92% (uncapped), while
    /// keeping fallback active if weekly is still >= threshold.
    private var cappedFiveHour: Bool = false
    private var cappedSevenDay: Bool = false

    init(autoActivated: Bool = false, dismissedForCurrentCap: Bool = false) {
        self.autoActivated = autoActivated
        self.dismissedForCurrentCap = dismissedForCurrentCap
    }

    /// Whether this fallback tier should be active (polled and shown in the menu).
    func isFallbackActive(manualEnabled: Bool) -> Bool {
        manualEnabled || autoActivated
    }

    /// Record that the user manually toggled fallback ON in Settings.
    /// Promotes an auto-activated session to user-owned.
    mutating func markManuallyEnabled() {
        autoActivated = false
        dismissedForCurrentCap = false
        cappedFiveHour = false
        cappedSevenDay = false
    }

    /// Record that the user manually toggled fallback OFF. If it was
    /// auto-activated (or upstream is currently capped), suppress re-activation
    /// until upstream usage drops below the re-arm margin.
    mutating func markManuallyDisabled(claudeCurrentlyCapped: Bool) {
        let wasAuto = autoActivated
        autoActivated = false
        cappedFiveHour = false
        cappedSevenDay = false
        if wasAuto || claudeCurrentlyCapped {
            dismissedForCurrentCap = true
        }
    }

    /// Force-clear auto-activation when an upstream tier itself stood down or
    /// the slot configuration changed.
    mutating func reset() {
        autoActivated = false
        dismissedForCurrentCap = false
        cappedFiveHour = false
        cappedSevenDay = false
    }

    /// Evaluate a fresh upstream usage reading.
    mutating func evaluate(
        claudeFiveHour: Int,
        claudeSevenDay: Int,
        threshold: Int,
        autoEnableConfigured: Bool,
        manualEnabled: Bool,
        cliAvailable: Bool,
        rearmMargin: Int = 10
    ) -> FallbackTransition {
        let clampedThreshold = clampedFallbackThreshold(threshold)
        let peak = max(claudeFiveHour, claudeSevenDay)
        let rearmCeiling = max(1, clampedThreshold - rearmMargin)

        let fiveNowCapped = claudeFiveHour >= clampedThreshold
        let weekNowCapped = claudeSevenDay >= clampedThreshold

        // Re-arm manual dismissal once both windows are clear of the cap.
        if peak < rearmCeiling {
            dismissedForCurrentCap = false
        }

        if autoActivated {
            // Remember if the other window also hit cap while we were active.
            if fiveNowCapped { cappedFiveHour = true }
            if weekNowCapped { cappedSevenDay = true }

            // Stay active as long as either window is still capped, or any
            // previously-capped window hasn't dropped past the re-arm margin.
            let fiveStillBlocking = fiveNowCapped || (cappedFiveHour && claudeFiveHour >= rearmCeiling)
            let weekStillBlocking = weekNowCapped || (cappedSevenDay && claudeSevenDay >= rearmCeiling)

            if !fiveStillBlocking && !weekStillBlocking {
                autoActivated = false
                cappedFiveHour = false
                cappedSevenDay = false
                return .autoDeactivated
            }
            return .none
        }

        // Not yet auto-activated: check if we should auto-activate in prep.
        guard autoEnableConfigured,
              cliAvailable,
              !manualEnabled,
              !dismissedForCurrentCap,
              peak >= clampedThreshold else {
            return .none
        }

        autoActivated = true
        cappedFiveHour = fiveNowCapped
        cappedSevenDay = weekNowCapped
        // Prefer reporting "weekly" when both are at/above threshold, since
        // weekly limits are the multi-day wall (and Ultra has no 5h cap).
        let window = weekNowCapped ? "weekly" : "5-hour"
        let util = weekNowCapped ? claudeSevenDay : claudeFiveHour
        return .autoActivated(window: window, utilization: util)
    }
}

/// Clamp the auto-fallback trigger threshold to a sensible 80–100% range.
func clampedFallbackThreshold(_ threshold: Int) -> Int {
    min(100, max(80, threshold))
}

/// Formats the compact menu-bar fallback readout shown alongside Claude or in
/// fallback view:
/// - Active 5h (> 0%) + long window: "57%/21% · 3h12m" (omitting the reset
///   suffix if no future reset timestamp is reported)
/// - 5h absent or 0% (e.g. weekly/monthly-only / future Ultra tier): "21%"
/// - Loading / error: "–%" or "!"
func inlineFallbackValueText(
    snapshot: ProviderSnapshot,
    hasLoaded: Bool,
    hasError: Bool,
    showRemaining: Bool,
    now: Date = Date()
) -> String {
    guard hasLoaded else {
        return hasError ? "!" : "–%"
    }
    func fmt(_ util: Int) -> String {
        "\(displayedUsagePercent(utilization: util, showRemaining: showRemaining))%"
    }

    let activeFiveHour = snapshot.fiveHour.flatMap { $0.utilization > 0 ? $0 : nil }
    let sevenDay = snapshot.sevenDay

    if let five = activeFiveHour {
        let base = sevenDay.map { "\(fmt(five.utilization))/\(fmt($0.utilization))" } ?? fmt(five.utilization)
        if let resetAt = five.resetAt, resetAt > now {
            return "\(base) · \(formatTimeRemainingCompact(until: resetAt, from: now))"
        }
        return base
    }
    if let week = sevenDay {
        return fmt(week.utilization)
    }
    if let five = snapshot.fiveHour {
        return fmt(five.utilization)
    }
    return "–%"
}

/// Hide Claude's menu-bar health dot when Claude is already capped at 100%
/// (you can't use Claude right now anyway, and it keeps the fallback readout
/// `Ø →Gemini 57%/21% · 3h12m` clean). The health row stays available in the menu.
func shouldShowClaudeHealthDot(
    showHealth: Bool,
    claudeFiveHour: Int,
    claudeSevenDay: Int,
    claudeLoaded: Bool
) -> Bool {
    guard showHealth else { return false }
    if claudeLoaded && max(claudeFiveHour, claudeSevenDay) >= 100 {
        return false
    }
    return true
}

/// Whether Claude is completely capped (100% on an active window) while a
/// fallback provider is active — in that state the menu bar collapses Claude's
/// "100%" into a muted "Ø" leading into "→Gemini ..." or "→Codex ...".
func shouldCollapseCappedClaudeInMenuBar(
    claudeFiveHour: Int,
    claudeSevenDay: Int,
    claudeLoaded: Bool,
    fallbackActive: Bool
) -> Bool {
    claudeLoaded && fallbackActive && max(claudeFiveHour, claudeSevenDay) >= 100
}

/// Hover tooltip for the menu bar when Claude is capped and a fallback is
/// visible (e.g. "Claude resets Fri 2:00 PM (1d 16h) · Gemini"). Pure/testable.
func cappedClaudeTooltip(
    claudeFiveHour: Int,
    claudeSevenDay: Int,
    fiveHourResetAt: Date?,
    sevenDayResetAt: Date?,
    fallbackLabel: String,
    now: Date = Date(),
    calendar: Calendar = .current,
    locale: Locale = .current
) -> String {
    let resetAt = claudeSevenDay >= claudeFiveHour ? sevenDayResetAt : fiveHourResetAt
    guard let resetAt, resetAt > now else {
        return "Claude at 100% · \(fallbackLabel)"
    }
    let f = DateFormatter()
    f.locale = locale
    f.timeZone = calendar.timeZone
    f.setLocalizedDateFormatFromTemplate(calendar.isDate(resetAt, inSameDayAs: now) ? "jmm" : "EEEjmm")
    let clock = f.string(from: resetAt)
        .replacingOccurrences(of: "\u{202F}", with: " ")
        .replacingOccurrences(of: "\u{00A0}", with: " ")
    let remaining = formatTimeRemaining(until: resetAt, from: now)
    return "Claude resets \(clock) (\(remaining)) · \(fallbackLabel)"
}

/// Active provider resolution: never leaves the user stranded on a disabled
/// provider. Pure helper so menu/bar rendering always agrees.
func effectiveActiveProvider(selected: ProviderID, activeFallbacks: [ProviderID]) -> ProviderID {
    if selected == .claude { return .claude }
    return activeFallbacks.contains(selected) ? selected : .claude
}

/// Backward-compatible convenience overload for single-fallback callers/tests.
func effectiveActiveProvider(selected: ProviderID, fallbackActive: Bool) -> ProviderID {
    effectiveActiveProvider(selected: selected, activeFallbacks: fallbackActive ? [.gemini] : [])
}

/// Chooses which active fallback to show inline in the menu bar next to Claude.
/// Normally shows Secondary; cascades to Third when Third is active and Secondary
/// is itself at/above the cap threshold (or capped at 100%).
func preferredInlineFallback(
    activeFallbacks: [ProviderID],
    secondaryCapped: Bool
) -> ProviderID? {
    guard let first = activeFallbacks.first else { return nil }
    if activeFallbacks.count >= 2 && secondaryCapped {
        return activeFallbacks[1]
    }
    return first
}

// MARK: - Headroom comparison (pure, testable)

/// Available capacity headroom (0–100) for an account or provider:
/// `100 - max(fiveHour ?? 0, sevenDay ?? 0)`, clamped to 0...100.
/// Higher means more room left before hitting any limit window.
func headroomScore(fiveHour: Int?, sevenDay: Int?) -> Int {
    let peak = max(fiveHour ?? 0, sevenDay ?? 0)
    return min(100, max(0, 100 - peak))
}

/// One row in the Dashboard › Usage headroom comparison table.
struct AccountHeadroomRow: Equatable, Identifiable {
    let provider: ProviderID
    let label: String
    let fiveHour: Int?
    let sevenDay: Int?
    let headroom: Int
    let isPrimary: Bool

    var id: ProviderID { provider }

    init(provider: ProviderID, label: String, fiveHour: Int?, sevenDay: Int?, isPrimary: Bool = false) {
        self.provider = provider
        self.label = label
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.headroom = headroomScore(fiveHour: fiveHour, sevenDay: sevenDay)
        self.isPrimary = isPrimary
    }
}

/// Rank accounts/providers by highest headroom first, breaking ties by
/// preferring primary Claude, then lower weekly usage, then label.
func rankedAccountHeadroom(_ rows: [AccountHeadroomRow]) -> [AccountHeadroomRow] {
    rows.sorted { lhs, rhs in
        if lhs.headroom != rhs.headroom { return lhs.headroom > rhs.headroom }
        if lhs.isPrimary != rhs.isPrimary { return lhs.isPrimary }
        let lhsWeek = lhs.sevenDay ?? 0
        let rhsWeek = rhs.sevenDay ?? 0
        if lhsWeek != rhsWeek { return lhsWeek < rhsWeek }
        return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
    }
}

/// Resolved display label for a second Claude account: uses the user's trimmed
/// custom label when non-empty, falling back to `"Claude 2"`.
func resolvedSecondaryClaudeLabel(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? ProviderID.claudeSecondary.displayName : trimmed
}

// MARK: - Notification copy (pure, testable)

struct NotificationCopy: Equatable {
    let title: String
    let body: String
    let isCritical: Bool
}

/// Notification shown when an upstream provider crosses the fallback threshold
/// and ClaudeGlance starts surfacing the configured Secondary or Third provider.
/// Deliberately factual: reports what is now shown in the menu bar without
/// claiming automatic failover happened or telling the user to switch tools.
func fallbackActivatedNotification(
    upstream: ProviderID,
    fallback: ProviderID,
    window: String,
    utilization: Int,
    upstreamName: String? = nil,
    fallbackName: String? = nil
) -> NotificationCopy {
    let upLabel = upstreamName ?? upstream.displayName
    let fbLabel = fallbackName ?? fallback.displayName
    let title = utilization >= 100
        ? "\(upLabel) \(window) limit reached (100%)"
        : "\(upLabel) \(window) usage at \(utilization)%"
    let body = upstream == .claude
        ? "Showing \(fbLabel) quota alongside Claude in your menu bar."
        : "Showing \(fbLabel) quota in your menu bar."
    return NotificationCopy(title: title, body: body, isCritical: false)
}

/// Notification for Claude's weekly warning/critical usage thresholds. Mentions
/// the configured Secondary fallback calmly on critical alerts when available.
func claudeUsageAlertNotification(
    alert: UsageAlert,
    usage: Int,
    secondaryFallback: ProviderID?,
    secondaryName: String? = nil
) -> NotificationCopy {
    switch alert {
    case .critical:
        let suffix: String
        if let secondaryFallback {
            let label = secondaryName ?? secondaryFallback.displayName
            suffix = " \(label) is configured as your fallback."
        } else {
            suffix = " Consider pausing non-essential tasks."
        }
        return NotificationCopy(
            title: "Critical: Claude Usage",
            body: "You've used \(usage)% of your Claude weekly quota.\(suffix)",
            isCritical: true
        )
    case .warning:
        return NotificationCopy(
            title: "Warning: Claude Usage",
            body: "You've used \(usage)% of your Claude weekly quota.",
            isCritical: false
        )
    }
}

/// Notification when Claude's 5-hour or weekly window resets after being
/// constrained. Notes returning to Claude if an auto-activated fallback stood down.
func claudeResetNotification(window: String, fallbackStoodDown: Bool) -> NotificationCopy {
    let title = window == "weekly" ? "Claude weekly limit reset" : "Claude 5-hour session reset"
    let label = window == "weekly" ? "weekly" : "session"
    let suffix = fallbackStoodDown
        ? "back to Claude in the menu bar."
        : "full quota available again."
    return NotificationCopy(
        title: title,
        body: "Your Claude \(label) limit just reset — \(suffix)",
        isCritical: false
    )
}

// MARK: - ProviderManager

/// Coordinates the primary Claude provider, ordered Secondary/Third fallbacks
/// (Gemini via `agy`, Codex via `codex`), and whichever provider is currently
/// displayed in the menu bar.
final class ProviderManager: ObservableObject {
    static let shared = ProviderManager()

    @Published private(set) var secondaryAutoActivated: Bool = false
    @Published private(set) var tertiaryAutoActivated: Bool = false
    @Published private(set) var activeProvider: ProviderID = .claude

    private var secondaryTracker = FallbackTracker()
    private var tertiaryTracker = FallbackTracker()
    private let settingsManager = SettingsManager.shared
    private let secondaryClaudeService = SecondaryClaudeUsageService.shared
    private let geminiService = GeminiUsageService.shared
    private let codexService = CodexUsageService.shared
    private let customService = CustomScriptUsageService.shared

    private init() {
        syncWithSettings()
    }

    var secondaryProvider: ProviderID? {
        normalizedFallbackSlots(
            secondary: settingsManager.settings.secondaryFallback,
            tertiary: settingsManager.settings.tertiaryFallback
        ).secondary
    }

    var tertiaryProvider: ProviderID? {
        normalizedFallbackSlots(
            secondary: settingsManager.settings.secondaryFallback,
            tertiary: settingsManager.settings.tertiaryFallback
        ).tertiary
    }

    var configuredFallbacks: [ProviderID] {
        configuredFallbackChain(
            secondary: settingsManager.settings.secondaryFallback,
            tertiary: settingsManager.settings.tertiaryFallback
        )
    }

    /// Ordered list of fallback providers currently active (polled and shown in
    /// the dropdown pill switcher).
    var activeFallbacks: [ProviderID] {
        let manual = settingsManager.settings.geminiFallbackEnabled
        var list: [ProviderID] = []
        if let sec = secondaryProvider, secondaryTracker.isFallbackActive(manualEnabled: manual) {
            list.append(sec)
        }
        if let tert = tertiaryProvider, tertiaryTracker.isFallbackActive(manualEnabled: manual) {
            list.append(tert)
        }
        return list
    }

    var isFallbackActive: Bool { !activeFallbacks.isEmpty }

    var isAnyAutoActivated: Bool {
        secondaryAutoActivated || tertiaryAutoActivated
    }

    func isAutoActivated(_ provider: ProviderID) -> Bool {
        if provider == secondaryProvider { return secondaryAutoActivated }
        if provider == tertiaryProvider { return tertiaryAutoActivated }
        return false
    }

    /// The fallback provider to show inline in the menu bar alongside Claude.
    var inlineMenuBarFallback: ProviderID? {
        let secCapped: Bool
        if let sec = secondaryProvider, hasLoaded(sec) {
            secCapped = snapshot(for: sec).peakUtilization >= settingsManager.settings.geminiAutoEnableThreshold
        } else {
            secCapped = false
        }
        return preferredInlineFallback(activeFallbacks: activeFallbacks, secondaryCapped: secCapped)
    }

    // MARK: - Unified provider data access

    func displayName(for provider: ProviderID) -> String {
        switch provider {
        case .claudeSecondary:
            return resolvedSecondaryClaudeLabel(settingsManager.settings.secondaryClaudeName)
        case .custom:
            return customService.effectiveName
        case .claude, .gemini, .codex:
            return provider.displayName
        }
    }

    func fullDisplayName(for provider: ProviderID) -> String {
        switch provider {
        case .claudeSecondary:
            let label = displayName(for: .claudeSecondary)
            return label.localizedCaseInsensitiveContains("claude") ? label : "\(label) (Claude)"
        case .custom:
            return customService.effectiveName
        case .claude, .gemini, .codex:
            return provider.fullDisplayName
        }
    }

    func isCLIAvailable(_ provider: ProviderID) -> Bool {
        switch provider {
        case .claude:          return true
        case .claudeSecondary: return OAuthLoginService.secondary.isSignedIn
        case .gemini:          return geminiService.isCLIAvailable
        case .codex:           return codexService.isCLIAvailable
        case .custom:          return customService.isScriptAvailable
        }
    }

    func detectedCLIPath(_ provider: ProviderID) -> String? {
        switch provider {
        case .claude, .claudeSecondary: return nil
        case .gemini: return geminiService.detectedCLIPath
        case .codex:  return codexService.detectedCLIPath
        case .custom: return customService.resolvedPath
        }
    }

    func snapshot(for provider: ProviderID) -> ProviderSnapshot {
        switch provider {
        case .claude:          return UsageService.shared.currentUsage.asProviderSnapshot()
        case .claudeSecondary: return secondaryClaudeService.currentSnapshot
        case .gemini:          return geminiService.currentSnapshot
        case .codex:           return codexService.currentSnapshot
        case .custom:          return customService.currentSnapshot
        }
    }

    func hasLoaded(_ provider: ProviderID) -> Bool {
        switch provider {
        case .claude:          return UsageService.shared.hasLoaded
        case .claudeSecondary: return secondaryClaudeService.hasLoaded
        case .gemini:          return geminiService.hasLoaded
        case .codex:           return codexService.hasLoaded
        case .custom:          return customService.hasLoaded
        }
    }

    func isLoading(_ provider: ProviderID) -> Bool {
        switch provider {
        case .claude:          return UsageService.shared.isLoading
        case .claudeSecondary: return secondaryClaudeService.isLoading
        case .gemini:          return geminiService.isLoading
        case .codex:           return codexService.isLoading
        case .custom:          return customService.isLoading
        }
    }

    func error(for provider: ProviderID) -> String? {
        switch provider {
        case .claude:          return UsageService.shared.error
        case .claudeSecondary: return secondaryClaudeService.error
        case .gemini:          return geminiService.error
        case .codex:           return codexService.error
        case .custom:          return customService.error
        }
    }

    func fiveHourBurn(for provider: ProviderID) -> BurnEstimate? {
        switch provider {
        case .claude:          return UsageService.shared.fiveHourBurn
        case .claudeSecondary: return secondaryClaudeService.fiveHourBurn
        case .gemini:          return geminiService.fiveHourBurn
        case .codex:           return codexService.fiveHourBurn
        case .custom:          return customService.fiveHourBurn
        }
    }

    func refresh(_ provider: ProviderID, manual: Bool = true) {
        switch provider {
        case .claude:          UsageService.shared.fetchUsage(manual: manual)
        case .claudeSecondary: secondaryClaudeService.fetchUsage(manual: manual)
        case .gemini:          geminiService.fetchUsage(manual: manual)
        case .codex:           codexService.fetchUsage(manual: manual)
        case .custom:          customService.fetchUsage(manual: manual)
        }
    }

    // MARK: - Mutations & slot configuration

    func setActiveProvider(_ provider: ProviderID) {
        let resolved = effectiveActiveProvider(selected: provider, activeFallbacks: activeFallbacks)
        activeProvider = resolved
        settingsManager.setActiveProvider(resolved)
    }

    func setFallbackSlots(secondary: ProviderID?, tertiary: ProviderID?) {
        let oldSec = secondaryProvider
        let oldTert = tertiaryProvider
        let (normSec, normTert) = normalizedFallbackSlots(secondary: secondary, tertiary: tertiary)

        if normSec != oldSec {
            secondaryTracker.reset()
            tertiaryTracker.reset()
        } else if normTert != oldTert {
            tertiaryTracker.reset()
        }

        settingsManager.setFallbackSlots(secondary: normSec, tertiary: normTert)
        secondaryAutoActivated = secondaryTracker.autoActivated
        tertiaryAutoActivated = tertiaryTracker.autoActivated
        syncWithSettings()
    }

    func setFallbackManualEnabled(_ enabled: Bool, claudeUsage: UsageSnapshot, claudeLoaded: Bool) {
        let threshold = settingsManager.settings.geminiAutoEnableThreshold
        let capped = claudeLoaded && max(claudeUsage.fiveHourUtilization, claudeUsage.sevenDayUtilization) >= threshold

        if enabled {
            secondaryTracker.markManuallyEnabled()
            tertiaryTracker.markManuallyEnabled()
        } else {
            secondaryTracker.markManuallyDisabled(claudeCurrentlyCapped: capped)
            tertiaryTracker.markManuallyDisabled(claudeCurrentlyCapped: false)
        }
        settingsManager.setGeminiFallbackEnabled(enabled)
        secondaryAutoActivated = secondaryTracker.autoActivated
        tertiaryAutoActivated = tertiaryTracker.autoActivated
        syncWithSettings()
    }

    /// Re-evaluate Secondary (and cascade-stand-down Third) whenever a fresh
    /// Claude snapshot lands.
    @discardableResult
    func evaluateClaudeUsage(fiveHour: Int, sevenDay: Int, hasLoaded: Bool) -> (upstream: ProviderID, provider: ProviderID, transition: FallbackTransition)? {
        guard hasLoaded, let sec = secondaryProvider else { return nil }
        let settings = settingsManager.settings
        let transition = secondaryTracker.evaluate(
            claudeFiveHour: fiveHour,
            claudeSevenDay: sevenDay,
            threshold: settings.geminiAutoEnableThreshold,
            autoEnableConfigured: settings.geminiAutoEnable,
            manualEnabled: settings.geminiFallbackEnabled,
            cliAvailable: isCLIAvailable(sec)
        )
        secondaryAutoActivated = secondaryTracker.autoActivated

        switch transition {
        case .autoActivated:
            syncWithSettings()
            return (.claude, sec, transition)
        case .autoDeactivated:
            // Claude reset — stand down both Secondary and any cascaded Third.
            tertiaryTracker.reset()
            tertiaryAutoActivated = false
            settingsManager.setActiveProvider(.claude)
            syncWithSettings()
            return (.claude, sec, transition)
        case .none:
            return nil
        }
    }

    /// Re-evaluate the optional Third fallback whenever the Secondary provider
    /// delivers a fresh snapshot. Only cascades when Secondary is active and a
    /// Third slot is explicitly configured.
    @discardableResult
    func evaluateSecondaryUsage(_ provider: ProviderID) -> (upstream: ProviderID, provider: ProviderID, transition: FallbackTransition)? {
        guard provider == secondaryProvider,
              let tert = tertiaryProvider,
              activeFallbacks.contains(provider),
              hasLoaded(provider) else { return nil }

        let settings = settingsManager.settings
        let snap = snapshot(for: provider)
        let transition = tertiaryTracker.evaluate(
            claudeFiveHour: snap.fiveHour?.utilization ?? 0,
            claudeSevenDay: snap.sevenDay?.utilization ?? 0,
            threshold: settings.geminiAutoEnableThreshold,
            autoEnableConfigured: settings.geminiAutoEnable,
            manualEnabled: settings.geminiFallbackEnabled,
            cliAvailable: isCLIAvailable(tert)
        )
        tertiaryAutoActivated = tertiaryTracker.autoActivated

        switch transition {
        case .autoActivated:
            syncWithSettings()
            return (provider, tert, transition)
        case .autoDeactivated:
            if activeProvider == tert {
                settingsManager.setActiveProvider(provider)
            }
            syncWithSettings()
            return (provider, tert, transition)
        case .none:
            return nil
        }
    }

    /// Clear any auto-activation / dismissal latch (e.g. "Reset to Defaults").
    func resetAutoState() {
        secondaryTracker.reset()
        tertiaryTracker.reset()
        secondaryAutoActivated = false
        tertiaryAutoActivated = false
        syncWithSettings()
    }

    /// Keep background polling and activeProvider strictly in sync: a provider
    /// never polls unless it is currently in `activeFallbacks`.
    func syncWithSettings() {
        let active = activeFallbacks
        if active.contains(.claudeSecondary) && OAuthLoginService.secondary.isSignedIn {
            secondaryClaudeService.startPolling()
        } else {
            secondaryClaudeService.stopPolling()
        }
        #if !MAC_APP_STORE
        if active.contains(.gemini) {
            geminiService.startPolling()
        } else {
            geminiService.stopPolling()
        }
        if active.contains(.codex) {
            codexService.startPolling()
        } else {
            codexService.stopPolling()
        }
        if active.contains(.custom) {
            customService.startPolling()
        } else {
            customService.stopPolling()
        }
        #endif

        let resolved = effectiveActiveProvider(
            selected: settingsManager.settings.activeProvider,
            activeFallbacks: active
        )
        if activeProvider != resolved {
            activeProvider = resolved
        }
        if settingsManager.settings.activeProvider != resolved {
            settingsManager.setActiveProvider(resolved)
        }
    }
}
