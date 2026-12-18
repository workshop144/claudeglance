import Foundation
import ServiceManagement

final class SettingsManager: ObservableObject {
    static let shared = SettingsManager()

    @Published var settings: AppSettings {
        didSet { saveSettings() }
    }

    private let defaults = UserDefaults.standard
    private let settingsKey = "ClaudeUsageSettings"

    private init() {
        if let data = defaults.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = decoded
        } else {
            settings = AppSettings()
        }
    }

    private func saveSettings() {
        if let encoded = try? JSONEncoder().encode(settings) {
            defaults.set(encoded, forKey: settingsKey)
        }
    }

    func setWarningThreshold(_ value: Double) { settings.warningThreshold = value }
    func setCriticalThreshold(_ value: Double) { settings.criticalThreshold = value }
    func setNotificationsEnabled(_ enabled: Bool) { settings.notificationsEnabled = enabled }
    func setResetNotificationsEnabled(_ enabled: Bool) { settings.resetNotificationsEnabled = enabled }
    func setShowRingIcon(_ enabled: Bool) { settings.showRingIcon = enabled }
    func setShowFiveHour(_ enabled: Bool) { settings.showFiveHour = enabled }
    func setShowSevenDay(_ enabled: Bool) { settings.showSevenDay = enabled }
    func setShowSonnet(_ enabled: Bool) { settings.showSonnet = enabled }
    func setShowFiveHourReset(_ enabled: Bool) { settings.showFiveHourReset = enabled }
    func setShowSevenDayReset(_ enabled: Bool) { settings.showSevenDayReset = enabled }
    func setShowHealth(_ enabled: Bool) { settings.showHealth = enabled }
    func setShowActivity(_ enabled: Bool) { settings.showActivity = enabled }
    func setShowUsageCredits(_ enabled: Bool) { settings.showUsageCredits = enabled }
    func setShowContextWindow(_ enabled: Bool) { settings.showContextWindow = enabled }
    func setShowSessionGrade(_ enabled: Bool) { settings.showSessionGrade = enabled }
    func setShowUptimeHistory(_ enabled: Bool) { settings.showUptimeHistory = enabled }
    func setShowRemaining(_ enabled: Bool) { settings.showRemaining = enabled }
    func setShowMenuBarIcon(_ enabled: Bool) { settings.showMenuBarIcon = enabled }
    func setTintMenuBarByThreshold(_ enabled: Bool) { settings.tintMenuBarByThreshold = enabled }
    func setGlobalShortcutEnabled(_ enabled: Bool) { settings.globalShortcutEnabled = enabled }
    func setUsageRefreshMinutes(_ minutes: Int) { settings.usageRefreshMinutes = clampedRefreshMinutes(minutes) }
    func setFallbackSlots(secondary: ProviderID?, tertiary: ProviderID?) {
        let norm = normalizedFallbackSlots(secondary: secondary, tertiary: tertiary)
        settings.secondaryFallback = norm.secondary
        settings.tertiaryFallback = norm.tertiary
    }
    func setGeminiFallbackEnabled(_ enabled: Bool) { settings.geminiFallbackEnabled = enabled }
    func setGeminiAutoEnable(_ enabled: Bool) { settings.geminiAutoEnable = enabled }
    func setGeminiAutoEnableThreshold(_ threshold: Int) {
        settings.geminiAutoEnableThreshold = clampedFallbackThreshold(threshold)
    }
    func setSecondaryClaudeName(_ name: String) { settings.secondaryClaudeName = name }
    func setCustomFallbackScriptPath(_ path: String) { settings.customFallbackScriptPath = path }
    func setCustomFallbackName(_ name: String) { settings.customFallbackName = name }
    func setIncludeFallbackActivity(_ enabled: Bool) { settings.includeFallbackActivity = enabled }
    func setActiveProvider(_ provider: ProviderID) { settings.activeProvider = provider }
    func resetToDefaults() { settings = AppSettings() }

    // MARK: - Launch at login

    // Login-item state is owned by the system (SMAppService), not persisted in
    // AppSettings — so the toggle always reflects reality even if the user
    // changes it in System Settings › General › Login Items.
    var isLaunchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
