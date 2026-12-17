import Foundation

// MARK: - Provider identity & capabilities

/// Usage providers ClaudeGlance can track. Claude is always the primary
/// subscription; secondary providers act as opt-in (or auto-prepared) fallbacks
/// when Claude hits its limit.
enum ProviderID: String, Codable, CaseIterable, Identifiable, Equatable, Hashable {
    case claude
    case gemini

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .gemini: return "Gemini"
        }
    }

    var fullDisplayName: String {
        switch self {
        case .claude: return "Claude"
        case .gemini: return "Gemini (Antigravity)"
        }
    }

    /// Subtle menu-bar tag shown only when viewing a non-primary provider, so you
    /// never mistake a fallback's percentages for Claude's. nil for Claude keeps
    /// the default menu bar completely unchanged.
    var menuBarBadge: String? {
        switch self {
        case .claude: return nil
        case .gemini: return "Gemini"
        }
    }

    var capabilities: ProviderCapabilities {
        switch self {
        case .claude: return .all
        case .gemini: return [.secondaryModelBucket]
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

/// One utilization window (e.g. 5-hour session or 7-day weekly) for any provider.
struct ProviderWindow: Equatable {
    /// Percentage used (0–100). Converted to remaining headroom at render time
    /// when `AppSettings.showRemaining` is enabled.
    let utilization: Int
    let resetAt: Date?
    let resetIn: String?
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
    let lastUpdated: Date

    /// Headline percentage for the compact switcher pill (prefers weekly since
    /// weekly caps are what drive multi-day fallback switching; falls back to 5h).
    var pillUtilization: Int? {
        sevenDay?.utilization ?? fiveHour?.utilization
    }

    static func placeholder(for provider: ProviderID) -> ProviderSnapshot {
        ProviderSnapshot(
            provider: provider,
            fiveHour: nil,
            sevenDay: nil,
            secondaryBucket: nil,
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

// MARK: - Fallback auto-activation policy (pure, testable)

/// State change produced when evaluating Claude's latest reading against the
/// fallback auto-enable rules.
enum FallbackTransition: Equatable {
    case none
    /// Claude crossed the configured threshold; Gemini was automatically turned
    /// on in prep so its quota is ready when the user switches over.
    case autoActivated(window: String, utilization: Int)
    /// Claude's constrained windows dropped back below the re-arm margin (reset);
    /// an auto-activated fallback can cleanly stand down and return to Claude.
    case autoDeactivated
}

/// Pure state machine governing automatic fallback preparation and stand-down.
///
/// Design rules:
/// - Manual ON owns its own lifecycle: auto-deactivation never turns off a
///   fallback the user explicitly toggled on.
/// - Manual OFF while Claude is still capped latches `dismissedForCurrentCap` so
///   the next 5-minute poll never fights the user by turning Gemini right back on.
/// - Re-arms once both Claude windows drop `rearmMargin` points below threshold
///   (e.g. after Friday's weekly reset).
/// - Auto-activation requires the fallback CLI (`agy`) to actually be installed,
///   so Claude-only users never see a broken Gemini tab when they hit a cap.
struct FallbackTracker: Equatable {
    private(set) var autoActivated: Bool = false
    private(set) var dismissedForCurrentCap: Bool = false
    /// Tracks which window(s) were at/above threshold while auto-activated so a
    /// 5h reset cleanly stands down even if weekly is e.g. 92% (uncapped), while
    /// keeping Gemini active if weekly is still >= threshold.
    private var cappedFiveHour: Bool = false
    private var cappedSevenDay: Bool = false

    init(autoActivated: Bool = false, dismissedForCurrentCap: Bool = false) {
        self.autoActivated = autoActivated
        self.dismissedForCurrentCap = dismissedForCurrentCap
    }

    /// Whether the fallback provider should be active (polled and shown in the
    /// menu switcher).
    func isFallbackActive(manualEnabled: Bool) -> Bool {
        manualEnabled || autoActivated
    }

    /// Record that the user manually toggled the fallback ON in Settings.
    /// Promotes an auto-activated session to user-owned.
    mutating func markManuallyEnabled() {
        autoActivated = false
        dismissedForCurrentCap = false
        cappedFiveHour = false
        cappedSevenDay = false
    }

    /// Record that the user manually toggled the fallback OFF. If it was
    /// auto-activated (or Claude is currently capped), suppress re-activation
    /// until Claude's usage drops below the re-arm margin.
    mutating func markManuallyDisabled(claudeCurrentlyCapped: Bool) {
        let wasAuto = autoActivated
        autoActivated = false
        cappedFiveHour = false
        cappedSevenDay = false
        if wasAuto || claudeCurrentlyCapped {
            dismissedForCurrentCap = true
        }
    }

    /// Evaluate a fresh Claude usage snapshot.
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
/// Gemini view:
/// - Active 5h (> 0%) + weekly: "57%/21% · 3h12m" (omitting the reset suffix if
///   no future reset timestamp is reported)
/// - 5h absent or 0% (e.g. weekly-only / future Ultra tier): "21%"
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
/// `100% → Gemini 28%/14%` clean). The health row stays available in the menu.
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
/// "100%" into a muted "Ø" leading into "→Gemini 28%/14%".
func shouldCollapseCappedClaudeInMenuBar(
    claudeFiveHour: Int,
    claudeSevenDay: Int,
    claudeLoaded: Bool,
    fallbackActive: Bool
) -> Bool {
    claudeLoaded && fallbackActive && max(claudeFiveHour, claudeSevenDay) >= 100
}

/// Active provider resolution: never leaves the user stranded on a disabled
/// provider. Pure helper so menu/bar rendering always agrees.
func effectiveActiveProvider(selected: ProviderID, fallbackActive: Bool) -> ProviderID {
    if selected == .gemini && !fallbackActive {
        return .claude
    }
    return selected
}

// MARK: - ProviderManager

/// Coordinates the primary Claude provider, optional/auto-prepared Gemini
/// fallback, and whichever provider is currently displayed in the menu bar.
final class ProviderManager: ObservableObject {
    static let shared = ProviderManager()

    @Published private(set) var geminiAutoActivated: Bool = false
    @Published private(set) var activeProvider: ProviderID = .claude

    private var fallbackTracker = FallbackTracker()
    private let settingsManager = SettingsManager.shared
    private let geminiService = GeminiUsageService.shared

    private init() {
        syncWithSettings()
    }

    var isFallbackActive: Bool {
        fallbackTracker.isFallbackActive(manualEnabled: settingsManager.settings.geminiFallbackEnabled)
    }

    func setActiveProvider(_ provider: ProviderID) {
        let resolved = effectiveActiveProvider(selected: provider, fallbackActive: isFallbackActive)
        activeProvider = resolved
        settingsManager.setActiveProvider(resolved)
    }

    func setGeminiManualEnabled(_ enabled: Bool, claudeUsage: UsageSnapshot, claudeLoaded: Bool) {
        let threshold = settingsManager.settings.geminiAutoEnableThreshold
        let capped = claudeLoaded && max(claudeUsage.fiveHourUtilization, claudeUsage.sevenDayUtilization) >= threshold

        if enabled {
            fallbackTracker.markManuallyEnabled()
        } else {
            fallbackTracker.markManuallyDisabled(claudeCurrentlyCapped: capped)
        }
        settingsManager.setGeminiFallbackEnabled(enabled)
        geminiAutoActivated = fallbackTracker.autoActivated
        syncWithSettings()
    }

    /// Re-evaluate auto-fallback rules whenever a fresh Claude snapshot lands.
    @discardableResult
    func evaluateClaudeUsage(fiveHour: Int, sevenDay: Int, hasLoaded: Bool) -> FallbackTransition {
        guard hasLoaded else { return .none }
        let settings = settingsManager.settings
        let transition = fallbackTracker.evaluate(
            claudeFiveHour: fiveHour,
            claudeSevenDay: sevenDay,
            threshold: settings.geminiAutoEnableThreshold,
            autoEnableConfigured: settings.geminiAutoEnable,
            manualEnabled: settings.geminiFallbackEnabled,
            cliAvailable: geminiService.isCLIAvailable
        )
        geminiAutoActivated = fallbackTracker.autoActivated

        switch transition {
        case .autoActivated:
            syncWithSettings()
        case .autoDeactivated:
            // Claude reset — snap back to Claude and stand down background polling.
            settingsManager.setActiveProvider(.claude)
            syncWithSettings()
        case .none:
            break
        }
        return transition
    }

    /// Clear any auto-activation / dismissal latch (e.g. "Reset to Defaults").
    func resetAutoState() {
        fallbackTracker = FallbackTracker()
        geminiAutoActivated = false
        syncWithSettings()
    }

    /// Keep Gemini polling and activeProvider in sync with current settings and
    /// auto-activation state.
    func syncWithSettings() {
        let fallbackActive = isFallbackActive
        if fallbackActive {
            geminiService.startPolling()
        } else {
            geminiService.stopPolling()
        }
        let resolved = effectiveActiveProvider(
            selected: settingsManager.settings.activeProvider,
            fallbackActive: fallbackActive
        )
        if activeProvider != resolved {
            activeProvider = resolved
        }
        if settingsManager.settings.activeProvider != resolved {
            settingsManager.setActiveProvider(resolved)
        }
    }
}

