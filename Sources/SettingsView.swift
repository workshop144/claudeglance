import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var settingsManager: SettingsManager
    @ObservedObject var usageService: UsageService
    @ObservedObject private var auth = OAuthLoginService.shared
    @ObservedObject private var secondaryAuth = OAuthLoginService.secondary
    @ObservedObject private var updates = UpdateController.shared
    @ObservedObject private var secondaryClaudeService = SecondaryClaudeUsageService.shared
    @ObservedObject private var geminiService = GeminiUsageService.shared
    @ObservedObject private var codexService = CodexUsageService.shared
    @ObservedObject private var customService = CustomScriptUsageService.shared
    @ObservedObject private var providerManager = ProviderManager.shared
    @ObservedObject private var sandboxAccess = SandboxFolderAccess.shared

    // Browser-OAuth sign-in: the code the user pastes back from the callback page.
    @State private var pastedCode: String = ""
    @State private var secondaryPastedCode: String = ""

    @State private var warningThreshold: Double = 80
    @State private var criticalThreshold: Double = 90
    @State private var notificationsEnabled: Bool = true
    @State private var resetNotificationsEnabled: Bool = true

    @State private var showRingIcon: Bool = false
    @State private var showFiveHour: Bool = true
    @State private var showSevenDay: Bool = true
    @State private var showSonnet: Bool = false
    @State private var showFiveHourReset: Bool = true
    @State private var showSevenDayReset: Bool = false
    @State private var showHealth: Bool = true
    @State private var showActivity: Bool = true
    @State private var showUsageCredits: Bool = true
    @State private var showContextWindow: Bool = false
    @State private var showSessionGrade: Bool = false
    @State private var showUptimeHistory: Bool = false
    @State private var showRemaining: Bool = false
    @State private var showMenuBarIcon: Bool = true
    @State private var tintMenuBarByThreshold: Bool = false
    @State private var globalShortcutEnabled: Bool = false
    @State private var usageRefreshMinutes: Int = 5
    @State private var secondaryFallbackSlot: FallbackSlot = .gemini
    @State private var tertiaryFallbackSlot: FallbackSlot = .none
    @State private var geminiFallbackEnabled: Bool = false
    @State private var geminiAutoEnable: Bool = true
    @State private var geminiAutoEnableThreshold: Int = 99
    @State private var secondaryClaudeName: String = "Claude 2"
    @State private var customFallbackScriptPath: String = ""
    @State private var customFallbackName: String = "Custom"
    @State private var includeFallbackActivity: Bool = true

    @State private var launchAtLogin: Bool = false
    @State private var launchAtLoginError: String? = nil

    @State private var resetHovering = false
    @State private var versionHovering = false

    // Claude Code statusline setup [#27].
    @State private var showWireConfirm = false
    @State private var statusLineMessage: String? = nil
    @State private var statusLineError = false

    @State private var historyMessage: String? = nil
    @State private var historyError = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    authRow
                    rowDivider
                    fallbackSection
                    rowDivider

                    // The binding's setter performs the register/unregister so
                    // there's no onChange observer to recurse when we re-sync the
                    // toggle to the real system status below.
                    toggleRow(icon: "power", title: "Launch at login",
                              description: "Start ClaudeGlance automatically when you log in.",
                              isOn: Binding(get: { launchAtLogin },
                                            set: { applyLaunchAtLogin($0) })) { _ in }
                    if let launchAtLoginError {
                        Text(launchAtLoginError)
                            .font(.system(size: 11))
                            .foregroundColor(.red)
                            .padding(.leading, 38)
                            .padding(.bottom, 4)
                    }
                    updatesRow
                    rowDivider

                    toggleRow(icon: "menubar.rectangle", title: "Show menu-bar icon",
                              description: "Show the icon/gauge in the menu bar. Off = a text-only menu bar.",
                              isOn: $showMenuBarIcon) { settingsManager.setShowMenuBarIcon($0) }
                    toggleRow(icon: "paintpalette", title: "Tint menu bar at thresholds",
                              description: "Color menu-bar percentages amber at warning and red at critical thresholds.",
                              isOn: $tintMenuBarByThreshold) { settingsManager.setTintMenuBarByThreshold($0) }
                    toggleRow(icon: "keyboard", title: "Global keyboard shortcuts",
                              description: "Press ⌃⌥G to open the menu, or ⌃⌥P to cycle between Claude and active fallbacks.",
                              isOn: $globalShortcutEnabled) { settingsManager.setGlobalShortcutEnabled($0) }
                    toggleRow(icon: "arrow.left.arrow.right", title: "Show remaining, not used",
                              description: "Display headroom (\"84% left\") instead of utilization (\"16%\").",
                              isOn: $showRemaining) { settingsManager.setShowRemaining($0) }
                    toggleRow(icon: "circle.circle", title: "Show ring gauge",
                              description: "Show a dual-ring usage gauge (outer 5h, inner 7d) in the menu bar.",
                              isOn: $showRingIcon) { settingsManager.setShowRingIcon($0) }
                    toggleRow(icon: "clock", title: "Show 5h session %",
                              description: "Display 5-hour session usage in the menu bar.",
                              isOn: $showFiveHour) { settingsManager.setShowFiveHour($0) }
                    toggleRow(icon: "calendar", title: "Show 7d weekly %",
                              description: "Display 7-day weekly usage in the menu bar.",
                              isOn: $showSevenDay) { settingsManager.setShowSevenDay($0) }
                    toggleRow(icon: "cpu", title: "Show Sonnet %",
                              description: "Display Sonnet model usage in the menu bar.",
                              isOn: $showSonnet) { settingsManager.setShowSonnet($0) }
                    toggleRow(icon: "timer", title: "Show 5h reset countdown",
                              description: "Show time remaining until the 5-hour limit resets.",
                              isOn: $showFiveHourReset) { settingsManager.setShowFiveHourReset($0) }
                    toggleRow(icon: "timer", title: "Show 7d reset countdown",
                              description: "Show time remaining until the weekly limit resets.",
                              isOn: $showSevenDayReset) { settingsManager.setShowSevenDayReset($0) }
                    toggleRow(icon: "waveform.path.ecg", title: "Show service health",
                              description: "Show a colored Claude service-status dot in the menu bar.",
                              isOn: $showHealth) { settingsManager.setShowHealth($0) }
                    toggleRow(icon: "chart.line.uptrend.xyaxis", title: "Show today's activity",
                              description: "Show today's tokens, active time, and messages from local Claude Code logs.",
                              isOn: $showActivity) { settingsManager.setShowActivity($0) }
                    toggleRow(icon: "creditcard", title: "Show usage credits",
                              description: "Show whether usage credits are on, with a link to manage them.",
                              isOn: $showUsageCredits) { settingsManager.setShowUsageCredits($0) }
                    toggleRow(icon: "memorychip", title: "Show context window",
                              description: "Show how full your active Claude Code session's context window is (sized per model — 1M for Opus 4.6+, Sonnet 4.6+ and Fable, 200K for Haiku and older models).",
                              isOn: $showContextWindow) { settingsManager.setShowContextWindow($0) }
                    toggleRow(icon: "checkmark.seal", title: "Show session grade",
                              description: "Show today's composite health grade (A–F) from cache efficiency, limit headroom, and context.",
                              isOn: $showSessionGrade) { settingsManager.setShowSessionGrade($0) }
                    toggleRow(icon: "chart.bar.xaxis", title: "Show uptime history",
                              description: "Show a 30-day Claude service-status uptime bar under the health row.",
                              isOn: $showUptimeHistory) { settingsManager.setShowUptimeHistory($0) }
                    rowDivider

                    toggleRow(icon: "bell", title: "Enable usage alerts",
                              description: "Notify you when usage crosses your thresholds.",
                              isOn: $notificationsEnabled) { settingsManager.setNotificationsEnabled($0) }
                    toggleRow(icon: "arrow.clockwise.circle", title: "Reset notifications",
                              description: "Notify you when a limit resets after you were near it.",
                              isOn: $resetNotificationsEnabled) { settingsManager.setResetNotificationsEnabled($0) }

                    sliderRow(icon: "exclamationmark.triangle", title: "Warning threshold",
                              description: "Warn at \(Int(warningThreshold))% of weekly usage.",
                              value: $warningThreshold) { settingsManager.setWarningThreshold($0) }
                    sliderRow(icon: "exclamationmark.octagon", title: "Critical threshold",
                              description: "Alert at \(Int(criticalThreshold))% of weekly usage.",
                              value: $criticalThreshold) { settingsManager.setCriticalThreshold($0) }

                    stepperRow(icon: "timer", title: "Refresh interval",
                               description: "Poll usage every \(usageRefreshMinutes) min (1–30).",
                               value: $usageRefreshMinutes, range: 1...30) { settingsManager.setUsageRefreshMinutes($0) }

                    rowDivider
                    #if MAC_APP_STORE
                    localLogsAccessSection
                    #else
                    statusLineSection
                    #endif

                    rowDivider
                    historySection

                    HStack {
                        Spacer()
                        Button(action: resetToDefaults) {
                            Text("Reset to Defaults")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(resetHovering ? .white : .primary)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(resetHovering ? Color.blue : Color(NSColor.controlBackgroundColor))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(Color.gray.opacity(0.35), lineWidth: resetHovering ? 0 : 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .onHover { resetHovering = $0 }
                    }
                    .padding(.top, 28)
                    .padding(.bottom, 4)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }

            Divider()
            footer
        }
        .frame(width: 440, height: 560)
        .onAppear { loadSettings() }
    }

    // MARK: - Rows

    private var authRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                rowIcon("lock.fill", color: authIsSignedIn ? .green : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude sign-in")
                        .font(.system(size: 13, weight: .medium))
                    Text(authSubtitle)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
                authControl
            }
            authDetail
        }
        .padding(.vertical, 8)
        .help(oauthScopeDescription(fallbackActive: OAuthConfig.scopeFallbackActive()))
    }

    private var authIsSignedIn: Bool {
        if case .signedIn = auth.state { return true }
        return false
    }

    private var authSubtitle: String {
        switch auth.state {
        case .signedIn:    return "Signed in. Token renews automatically."
        case .awaitingBrowser: return "Finish in your browser. This updates on its own when you're done."
        case .awaitingCode: return "Paste the code the page shows below."
        case .error(let message): return message
        case .signedOut:   return "Sign in with your Claude account to read your usage."
        }
    }

    @ViewBuilder
    private var authControl: some View {
        switch auth.state {
        case .signedIn:
            Button("Sign out") { auth.signOut() }
                .controlSize(.small)
        case .awaitingBrowser:
            ProgressView()
                .controlSize(.small)
        case .awaitingCode:
            EmptyView()
        case .signedOut, .error:
            Button("Sign in to Claude") { auth.beginLogin() }
                .controlSize(.small)
        }
    }

    @ViewBuilder
    private var authDetail: some View {
        switch auth.state {
        case .awaitingBrowser:
            // The loopback flow finishes itself; offer an escape hatch for the
            // rare browser/firewall setup where the redirect never lands.
            HStack(spacing: 8) {
                Button("Browser didn't come back? Paste a code instead") { auth.beginManualLogin() }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                Spacer()
                Button("Cancel") { auth.cancelLogin() }
                    .controlSize(.small)
            }
            .padding(.leading, 38)
        case .awaitingCode:
            HStack(spacing: 8) {
                TextField("Paste code from the page", text: $pastedCode)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .onSubmit { submitPastedCode() }
                Button("Complete") { submitPastedCode() }
                    .controlSize(.small)
                    .disabled(pastedCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel") { auth.cancelLogin() }
                    .controlSize(.small)
            }
            .padding(.leading, 38)
        default:
            EmptyView()
        }
    }

    private func submitPastedCode() {
        let input = pastedCode
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        pastedCode = ""
        Task { await auth.completeLogin(pastedInput: input) }
    }

    // MARK: - Fallback providers (Secondary + optional Third)

    private var fallbackSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                rowIcon("arrow.triangle.branch", color: providerManager.isFallbackActive ? .accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Secondary fallback")
                        .font(.system(size: 13, weight: .medium))
                    Text(slotStatusLine(for: secondaryFallbackSlot, emptyHint: "Off — Claude only."))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Picker("", selection: Binding(
                    get: { secondaryFallbackSlot },
                    set: { newSec in
                        let norm = normalizedFallbackSlots(secondary: newSec.provider, tertiary: tertiaryFallbackSlot.provider)
                        secondaryFallbackSlot = FallbackSlot(provider: norm.secondary)
                        tertiaryFallbackSlot = FallbackSlot(provider: norm.tertiary)
                        providerManager.setFallbackSlots(secondary: norm.secondary, tertiary: norm.tertiary)
                    }
                )) {
                    ForEach(FallbackSlot.availableChoices) { slot in
                        Text(slot.displayName).tag(slot)
                    }
                }
                .labelsHidden()
                .frame(width: 155)
            }
            .padding(.vertical, 8)

            if secondaryFallbackSlot != .none {
                #if !MAC_APP_STORE
                HStack(spacing: 14) {
                    rowIcon("2.circle", color: providerManager.tertiaryAutoActivated ? .accentColor : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Third fallback")
                            .font(.system(size: 13, weight: .medium))
                        Text(slotStatusLine(for: tertiaryFallbackSlot, emptyHint: "Optional — cascades only if secondary also hits its limit."))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Picker("", selection: Binding(
                        get: { tertiaryFallbackSlot },
                        set: { newTert in
                            let norm = normalizedFallbackSlots(secondary: secondaryFallbackSlot.provider, tertiary: newTert.provider)
                            secondaryFallbackSlot = FallbackSlot(provider: norm.secondary)
                            tertiaryFallbackSlot = FallbackSlot(provider: norm.tertiary)
                            providerManager.setFallbackSlots(secondary: norm.secondary, tertiary: norm.tertiary)
                        }
                    )) {
                        ForEach(tertiarySlotChoices) { slot in
                            Text(slot.displayName).tag(slot)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 155)
                }
                .padding(.vertical, 8)
                #endif

                if secondaryFallbackSlot == .claudeSecondary || tertiaryFallbackSlot == .claudeSecondary {
                    secondaryClaudeConfigSection
                }

                if secondaryFallbackSlot == .custom || tertiaryFallbackSlot == .custom {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            TextField("Name (e.g. Cursor)", text: $customFallbackName)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11))
                                .frame(width: 120)
                                .onChange(of: customFallbackName) { settingsManager.setCustomFallbackName($0) }
                            TextField("Path to executable script", text: $customFallbackScriptPath)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11))
                                .onChange(of: customFallbackScriptPath) {
                                    settingsManager.setCustomFallbackScriptPath($0)
                                    providerManager.syncWithSettings()
                                }
                            HoverButton(title: "Choose…") { chooseCustomScript() }
                        }
                        Text("Executable must print JSON: {\"name\":\"Cursor\",\"five_hour\":{\"utilization\":32},\"seven_day\":{\"utilization\":45}}")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, 38)
                    .padding(.bottom, 8)
                }

                HStack(spacing: 14) {
                    rowIcon("sparkles", color: providerManager.isFallbackActive ? .accentColor : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show fallback now")
                            .font(.system(size: 13, weight: .medium))
                        Text(manualFallbackSubtitle)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { geminiFallbackEnabled || providerManager.isAnyAutoActivated },
                        set: { newValue in
                            geminiFallbackEnabled = newValue
                            providerManager.setFallbackManualEnabled(
                                newValue,
                                claudeUsage: usageService.currentUsage,
                                claudeLoaded: usageService.hasLoaded
                            )
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                }
                .padding(.vertical, 8)

                toggleRow(
                    icon: "bolt.badge.automatic",
                    title: "Auto-enable at \(geminiAutoEnableThreshold)% usage",
                    description: "Prepare your fallback automatically when Claude reaches \(geminiAutoEnableThreshold)% on 5h or weekly (and cascade to third if configured), standing down on reset.",
                    isOn: $geminiAutoEnable
                ) { settingsManager.setGeminiAutoEnable($0) }

                if geminiAutoEnable {
                    stepperRow(
                        icon: "gauge.with.needle",
                        title: "Auto-enable threshold",
                        description: "Trigger fallback once usage hits \(geminiAutoEnableThreshold)% (80–100%).",
                        value: $geminiAutoEnableThreshold,
                        range: 80...100
                    ) { settingsManager.setGeminiAutoEnableThreshold($0) }
                }

                #if !MAC_APP_STORE
                toggleRow(
                    icon: "flame",
                    title: "Include fallback logs in activity & streak",
                    description: "Fold local Antigravity and Codex transcripts into Today's tokens, streak, heatmap, and cost charts.",
                    isOn: $includeFallbackActivity
                ) { settingsManager.setIncludeFallbackActivity($0) }
                #endif

                ForEach(providerManager.activeFallbacks) { provider in
                    HStack(spacing: 8) {
                        Text(liveSummary(for: provider))
                            .font(.system(size: 11))
                            .foregroundColor(providerManager.error(for: provider) != nil ? .orange : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        HoverButton(title: providerManager.isLoading(provider) ? "Checking…" : "Check now") {
                            providerManager.refresh(provider, manual: true)
                        }
                    }
                    .padding(.leading, 38)
                    .padding(.bottom, 6)
                }
            }
        }
    }

    private var secondaryClaudeConfigSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Label (e.g. Work)", text: $secondaryClaudeName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .frame(width: 130)
                    .onChange(of: secondaryClaudeName) { settingsManager.setSecondaryClaudeName($0) }
                Spacer()
                secondaryAuthControl
            }
            Text(secondaryAuthSubtitle)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            secondaryAuthDetail
        }
        .padding(.leading, 38)
        .padding(.bottom, 8)
        .help(oauthScopeDescription(fallbackActive: OAuthConfig.scopeFallbackActive()))
    }

    private var secondaryAuthSubtitle: String {
        switch secondaryAuth.state {
        case .signedIn:
            return "Signed in (separate Keychain item). Token renews automatically."
        case .awaitingBrowser:
            return "Finish signing in with your second Claude account in the browser."
        case .awaitingCode:
            return "Paste the code shown on the callback page below."
        case .error(let message):
            return message
        case .signedOut:
            return "Sign in with a second Claude account (switch accounts or use another browser profile on claude.ai if already logged in)."
        }
    }

    @ViewBuilder
    private var secondaryAuthControl: some View {
        switch secondaryAuth.state {
        case .signedIn:
            Button("Sign out") {
                secondaryAuth.signOut()
                secondaryClaudeService.clearForSignOut()
                providerManager.syncWithSettings()
            }
            .controlSize(.small)
        case .awaitingBrowser:
            ProgressView()
                .controlSize(.small)
        case .awaitingCode:
            EmptyView()
        case .signedOut, .error:
            Button("Sign in") { secondaryAuth.beginLogin() }
                .controlSize(.small)
        }
    }

    @ViewBuilder
    private var secondaryAuthDetail: some View {
        switch secondaryAuth.state {
        case .awaitingBrowser:
            HStack(spacing: 8) {
                Button("Browser didn't come back? Paste a code instead") { secondaryAuth.beginManualLogin() }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                Spacer()
                Button("Cancel") { secondaryAuth.cancelLogin() }
                    .controlSize(.small)
            }
        case .awaitingCode:
            HStack(spacing: 8) {
                TextField("Paste code from the page", text: $secondaryPastedCode)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .onSubmit { submitSecondaryPastedCode() }
                Button("Complete") { submitSecondaryPastedCode() }
                    .controlSize(.small)
                    .disabled(secondaryPastedCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel") { secondaryAuth.cancelLogin() }
                    .controlSize(.small)
            }
        default:
            EmptyView()
        }
    }

    private func submitSecondaryPastedCode() {
        let input = secondaryPastedCode
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        secondaryPastedCode = ""
        Task { await secondaryAuth.completeLogin(pastedInput: input) }
    }

    private var tertiarySlotChoices: [FallbackSlot] {
        FallbackSlot.availableChoices.filter { $0 == .none || $0 != secondaryFallbackSlot }
    }

    private var manualFallbackSubtitle: String {
        if providerManager.isAnyAutoActivated && !geminiFallbackEnabled {
            return "Auto-enabled because Claude is near its limit. Toggle off to dismiss until Claude resets."
        }
        return "Off by default. Turn on to pin your configured fallback(s) in the menu bar right now."
    }

    private func slotStatusLine(for slot: FallbackSlot, emptyHint: String) -> String {
        guard let provider = slot.provider else { return emptyHint }
        switch provider {
        case .claudeSecondary:
            if case .signedIn = secondaryAuth.state {
                return "\(providerManager.displayName(for: .claudeSecondary)) signed in (isolated Keychain item)."
            }
            return "Not signed in — sign in to your second Claude account below."
        case .gemini:
            if let path = geminiService.detectedCLIPath {
                return "Antigravity CLI found (\(path))."
            }
            return "Antigravity CLI (agy) not found — install agy and run `agy login`."
        case .codex:
            if let path = codexService.detectedCLIPath {
                return "Codex CLI found (\(path))."
            }
            return "Codex CLI (codex) not found — install codex and run `codex login`."
        case .custom:
            if let path = customService.resolvedPath {
                return customService.isScriptAvailable
                    ? "Executable script ready (\(path))."
                    : "Not executable (\(path)) — run `chmod +x`."
            }
            return "Choose an executable script below that outputs quota JSON."
        case .claude:
            return emptyHint
        }
    }

    private func chooseCustomScript() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.prompt = "Choose Script"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        customFallbackScriptPath = prettyPath(url)
        settingsManager.setCustomFallbackScriptPath(customFallbackScriptPath)
        providerManager.syncWithSettings()
    }

    private func liveSummary(for provider: ProviderID) -> String {
        let label = providerManager.displayName(for: provider)
        if let error = providerManager.error(for: provider) {
            return "\(label): \(error)"
        }
        if providerManager.hasLoaded(provider) {
            let s = providerManager.snapshot(for: provider)
            var parts: [String] = []
            if let f = s.fiveHour, f.utilization > 0 || s.sevenDay == nil {
                parts.append("5h \(f.utilization)%")
            }
            if let w = s.sevenDay {
                let tag = w.label == "Month" ? "30d" : "7d"
                parts.append("\(tag) \(w.utilization)%")
            }
            let plan = s.planLabel.map { " (\($0))" } ?? ""
            return "\(label)\(plan): " + parts.joined(separator: " · ")
        }
        return providerManager.isLoading(provider)
            ? "Checking \(label) quota…"
            : "Waiting for first \(label) reading…"
    }

    private func toggleRow(icon: String, title: String, description: String,
                           isOn: Binding<Bool>, onChange: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 14) {
            rowIcon(icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(description)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .onChange(of: isOn.wrappedValue) { onChange($0) }
        }
        .padding(.vertical, 8)
    }

    private func sliderRow(icon: String, title: String, description: String,
                           value: Binding<Double>, onChange: @escaping (Double) -> Void) -> some View {
        HStack(alignment: .top, spacing: 14) {
            rowIcon(icon)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(description)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Slider(value: value, in: 0...100, step: 5)
                    .onChange(of: value.wrappedValue) { onChange($0) }
                    .padding(.top, 2)
                // Labeled ticks every 20% so the thumb position reads cleanly.
                HStack(spacing: 0) {
                    ForEach(Array(stride(from: 0, through: 100, by: 20)), id: \.self) { n in
                        Text("\(n)")
                        if n != 100 { Spacer() }
                    }
                }
                .font(.system(size: 9))
                .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 8)
    }

    private func stepperRow(icon: String, title: String, description: String,
                            value: Binding<Int>, range: ClosedRange<Int>,
                            onChange: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 14) {
            rowIcon(icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(description).font(.system(size: 11)).foregroundColor(.secondary)
            }
            Spacer()
            Stepper("", value: value, in: range)
                .labelsHidden()
                .onChange(of: value.wrappedValue) { onChange($0) }
        }
        .padding(.vertical, 8)
    }

    // MARK: - History backup

    /// Streaks, the heatmap and the utilization chart are kept in
    /// `~/Library/Application Support/ClaudeGlance` and mirrored to
    /// `~/.claudeglance`, so upgrades and ordinary uninstalls leave them alone.
    /// Export covers the rest: a new Mac, or an uninstaller that takes both.
    private var historySection: some View {
        HStack(alignment: .top, spacing: 14) {
            rowIcon("clock.arrow.circlepath")
            VStack(alignment: .leading, spacing: 6) {
                Text("History backup")
                    .font(.system(size: 13, weight: .medium))
                Text("Your streaks, heatmap and utilization history are stored outside the app, so they survive upgrades and reinstalls. Export a copy to move them to another Mac.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    HoverButton(title: "Export…") { exportHistory() }
                    HoverButton(title: "Import…") { importHistory() }
                    HoverButton(title: "Reveal in Finder") { revealHistory() }
                }
                .padding(.top, 2)
                Text("Importing merges — it only ever adds days back, never overwrites what you already have.")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 1)
                if let historyMessage {
                    Text(historyMessage)
                        .font(.system(size: 11))
                        .foregroundColor(historyError ? .red : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
    }

    private func exportHistory() {
        guard let data = HistoryBackupService.exportData() else {
            historyError = true
            historyMessage = "Couldn't build the backup."
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = HistoryBackupService.suggestedFileName
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            historyError = false
            historyMessage = "Exported to \(prettyPath(url))."
        } catch {
            historyError = true
            historyMessage = error.localizedDescription
        }
    }

    private func importHistory() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url),
              let backup = HistoryBackupService.restore(from: data) else {
            historyError = true
            historyMessage = "That file isn't a ClaudeGlance history export."
            return
        }
        historyError = false
        historyMessage = HistoryBackupService.summary(backup)
    }

    private func revealHistory() {
        guard let dir = HistoryStorage.primaryDirectory else {
            historyError = true
            historyMessage = "Couldn't locate the history folder."
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    // MARK: - Claude Code statusline [#27]

    /// Sparkle auto-update [13]: one switch and "Check now", or one line saying why
    /// this copy does not update itself (Nix store, development build).
    @ViewBuilder
    private var updatesRow: some View {
        if let reason = updates.policy.explanation {
            HStack(spacing: 14) {
                rowIcon("arrow.down.circle")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Updates")
                        .font(.system(size: 13, weight: .medium))
                    Text(reason)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
            }
            .padding(.vertical, 8)
        } else {
            HStack(spacing: 14) {
                rowIcon("arrow.down.circle")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Automatically check for updates")
                        .font(.system(size: 13, weight: .medium))
                    Text("Look for a new version once a day and offer to install it.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
                HoverButton(title: "Check now") { updates.checkNow() }
                    .disabled(!updates.canCheckForUpdates)
                Toggle("", isOn: Binding(get: { updates.automaticallyChecks },
                                         set: { updates.setAutomaticallyChecks($0) }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }
            .padding(.vertical, 8)
        }
    }

    #if MAC_APP_STORE
    private var localLogsAccessSection: some View {
        HStack(alignment: .top, spacing: 14) {
            rowIcon("folder.badge.gearshape", color: sandboxAccess.hasGrantedAccess ? .green : .secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text("Local Claude Code logs (optional)")
                    .font(.system(size: 13, weight: .medium))
                Text(sandboxAccess.grantedDisplayPath.map {
                    "Granted read-only access to \($0). Powers Today's tokens, streaks, cost breakdown, and context window."
                } ?? "Cloud quota works automatically without folder access. Optionally grant read-only access to ~/.claude to enable local activity, streaks, cost, and context-window views.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    HoverButton(title: sandboxAccess.hasGrantedAccess ? "Change folder…" : "Grant access to ~/.claude…") {
                        if sandboxAccess.promptForFolderAccess() {
                            MetricsService.shared.refresh()
                            ContextWindowService.shared.refresh()
                        }
                    }
                    if sandboxAccess.hasGrantedAccess {
                        HoverButton(title: "Revoke") {
                            sandboxAccess.revokeAccess()
                            MetricsService.shared.refresh()
                            ContextWindowService.shared.refresh()
                        }
                    }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
    }
    #endif

    private var statusLineSection: some View {
        HStack(alignment: .top, spacing: 14) {
            rowIcon("terminal")
            VStack(alignment: .leading, spacing: 6) {
                Text("Terminal & CLI statusline")
                    .font(.system(size: 13, weight: .medium))
                Text("Show ClaudeGlance's live usage (and active fallbacks like Ø →Gemini) inside Claude Code, or in tmux / Starship / Codex while running agy or codex.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                // The two buttons are alternatives — you only need one. The "or"
                // between them makes that explicit.
                HStack(spacing: 8) {
                    HoverButton(title: "Add to settings.json") { showWireConfirm = true }
                    Text("or")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    HoverButton(title: "Install & copy snippet") { installStatusLine() }
                }
                .padding(.top, 2)
                HStack(spacing: 8) {
                    HoverButton(title: "Copy tmux") { copyTerminalSnippet(.tmux) }
                    HoverButton(title: "Copy Starship") { copyTerminalSnippet(.starship) }
                    HoverButton(title: "Copy Codex [tui]") { copyTerminalSnippet(.codex) }
                }
                .padding(.top, 2)
                Text("Claude Code: “Add to settings.json” wires the script automatically (backs up settings.json first). For agy or codex sessions, drop the standalone `--plain` script into tmux/Starship or paste Codex's native `[tui]` block into ~/.codex/config.toml.")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 1)
                if let statusLineMessage {
                    Text(statusLineMessage)
                        .font(.system(size: 11))
                        .foregroundColor(statusLineError ? .red : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .confirmationDialog("Add ClaudeGlance's statusline to ~/.claude/settings.json?",
                            isPresented: $showWireConfirm, titleVisibility: .visible) {
            Button("Add to settings.json") { wireStatusLine() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A timestamped backup of settings.json is saved first. Restart your Claude Code sessions to see the statusline.")
        }
    }

    /// A small pill button that fills blue (white text) on hover — the same
    /// affordance as the "Reset to Defaults" button below.
    private struct HoverButton: View {
        let title: String
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(hovering ? .white : .primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(hovering ? Color.blue : Color(NSColor.controlBackgroundColor)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.gray.opacity(0.35), lineWidth: hovering ? 0 : 1))
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
        }
    }

    private enum TerminalSnippetTarget {
        case tmux, starship, codex
    }

    private func copyTerminalSnippet(_ target: TerminalSnippetTarget) {
        do {
            let text: String
            let note: String
            switch target {
            case .tmux:
                let url = try StatusLineSetup.installScript()
                text = StatusLineSetup.tmuxSnippet(forPath: url.path)
                note = "Installed \(prettyPath(url)) and copied tmux status-right snippet."
            case .starship:
                let url = try StatusLineSetup.installScript()
                text = StatusLineSetup.starshipSnippet(forPath: url.path)
                note = "Installed \(prettyPath(url)) and copied Starship TOML module — paste into ~/.config/starship.toml."
            case .codex:
                text = StatusLineSetup.codexTuiSnippet
                note = "Copied Codex [tui] status_line block — paste into ~/.codex/config.toml (or run /statusline in Codex)."
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            statusLineError = false
            statusLineMessage = note
        } catch {
            statusLineError = true
            statusLineMessage = error.localizedDescription
        }
    }

    private func installStatusLine() {
        do {
            let url = try StatusLineSetup.installScript()
            StatusLineSetup.copySnippetToPasteboard()
            statusLineError = false
            statusLineMessage = "Installed to \(prettyPath(url)). Snippet copied — paste it into ~/.claude/settings.json, then restart your Claude Code sessions."
        } catch {
            statusLineError = true
            statusLineMessage = error.localizedDescription
        }
    }

    private func wireStatusLine() {
        do {
            // Make sure the script is in place before pointing settings.json at it.
            try StatusLineSetup.installScript()
            let result = try StatusLineSetup.wireIntoSettings()
            statusLineError = false
            var msg = result.replacedExisting
                ? "Replaced your existing statusLine in settings.json."
                : "Added to ~/.claude/settings.json."
            if let backup = result.backup { msg += " Backup: \(prettyPath(backup))." }
            msg += " Restart your Claude Code sessions to see it."
            statusLineMessage = msg
        } catch {
            statusLineError = true
            statusLineMessage = error.localizedDescription
        }
    }

    /// Abbreviate a path under the home directory with `~` for display.
    private func prettyPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
    }

    private func rowIcon(_ name: String, color: Color = .secondary) -> some View {
        Image(systemName: name)
            .font(.system(size: 16))
            .foregroundColor(color)
            .frame(width: 24, alignment: .center)
    }

    private var rowDivider: some View {
        Divider().padding(.vertical, 4)
    }

    private var footer: some View {
        HStack {
            Text("Data from claude.ai OAuth")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            Spacer()
            // Small, unobtrusive build provenance so it's clear which build is
            // running while testing; links to the exact commit/branch on GitHub.
            // Darkens on hover (secondary → primary) to read as a link — the same
            // subtle affordance as the version signature in the menu footer.
            Link(destination: BuildInfo.current.url) {
                Text(BuildInfo.current.label)
                    .font(.system(size: 10))
                    .foregroundColor(versionHovering ? .primary : .secondary)
            }
            .buttonStyle(.plain)
            .onHover { versionHovering = $0 }
            .help(BuildInfo.current.helpText)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private func loadSettings() {
        warningThreshold = settingsManager.settings.warningThreshold
        criticalThreshold = settingsManager.settings.criticalThreshold
        notificationsEnabled = settingsManager.settings.notificationsEnabled
        resetNotificationsEnabled = settingsManager.settings.resetNotificationsEnabled
        showRingIcon = settingsManager.settings.showRingIcon
        showFiveHour = settingsManager.settings.showFiveHour
        showSevenDay = settingsManager.settings.showSevenDay
        showSonnet = settingsManager.settings.showSonnet
        showFiveHourReset = settingsManager.settings.showFiveHourReset
        showSevenDayReset = settingsManager.settings.showSevenDayReset
        showHealth = settingsManager.settings.showHealth
        showActivity = settingsManager.settings.showActivity
        showUsageCredits = settingsManager.settings.showUsageCredits
        showContextWindow = settingsManager.settings.showContextWindow
        showSessionGrade = settingsManager.settings.showSessionGrade
        showUptimeHistory = settingsManager.settings.showUptimeHistory
        showRemaining = settingsManager.settings.showRemaining
        showMenuBarIcon = settingsManager.settings.showMenuBarIcon
        tintMenuBarByThreshold = settingsManager.settings.tintMenuBarByThreshold
        globalShortcutEnabled = settingsManager.settings.globalShortcutEnabled
        usageRefreshMinutes = settingsManager.settings.usageRefreshMinutes
        secondaryFallbackSlot = settingsManager.settings.secondaryFallbackSlot
        tertiaryFallbackSlot = settingsManager.settings.tertiaryFallbackSlot
        geminiFallbackEnabled = settingsManager.settings.geminiFallbackEnabled
        geminiAutoEnable = settingsManager.settings.geminiAutoEnable
        geminiAutoEnableThreshold = settingsManager.settings.geminiAutoEnableThreshold
        secondaryClaudeName = settingsManager.settings.secondaryClaudeName
        customFallbackScriptPath = settingsManager.settings.customFallbackScriptPath
        customFallbackName = settingsManager.settings.customFallbackName
        includeFallbackActivity = settingsManager.settings.includeFallbackActivity
        launchAtLogin = settingsManager.isLaunchAtLoginEnabled
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        do {
            try settingsManager.setLaunchAtLogin(enabled)
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = "Couldn't \(enabled ? "enable" : "disable") launch at login: \(error.localizedDescription)"
        }
        // Re-sync to the actual system state — on success this is a no-op; on
        // failure it snaps the toggle back to reality.
        launchAtLogin = settingsManager.isLaunchAtLoginEnabled
    }

    private func resetToDefaults() {
        settingsManager.resetToDefaults()
        providerManager.resetAutoState()
        loadSettings()
    }
}
