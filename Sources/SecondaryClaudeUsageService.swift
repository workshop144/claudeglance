import Foundation

// MARK: - Secondary Claude account helpers (pure, testable)

/// Usage credits (`extra_usage`) state reported by a secondary Claude account's
/// `/api/oauth/usage` response.
struct SecondaryClaudeExtraUsage: Equatable {
    let isEnabled: Bool
    let utilization: Int?
    let usedCents: Int?
    let limitCents: Int?
}

/// Convert an Anthropic `/api/oauth/usage` response for the secondary Claude
/// account into the shared `ProviderSnapshot` plus optional overage metadata.
func secondaryClaudeSnapshot(
    from response: OAuthUsageResponse,
    now: Date = Date()
) -> (snapshot: ProviderSnapshot, extraUsage: SecondaryClaudeExtraUsage?) {
    let fiveHourReset = response.fiveHour?.resetsAtDate
    let sevenDayReset = response.sevenDay?.resetsAtDate

    let fiveHour: ProviderWindow? = response.fiveHour.map { period in
        ProviderWindow(
            utilization: min(100, max(0, Int(period.utilization))),
            resetAt: fiveHourReset,
            resetIn: fiveHourReset.map { formatTimeRemaining(until: $0, from: now) }
        )
    }
    let sevenDay: ProviderWindow? = response.sevenDay.map { period in
        ProviderWindow(
            utilization: min(100, max(0, Int(period.utilization))),
            resetAt: sevenDayReset,
            resetIn: sevenDayReset.map { formatTimeRemaining(until: $0, from: now) }
        )
    }
    let sonnet: SecondaryBucket? = response.sevenDaySonnet.map { period in
        SecondaryBucket(
            label: "Sonnet",
            utilization: min(100, max(0, Int(period.utilization))),
            resetAt: period.resetsAtDate
        )
    }

    let snapshot = ProviderSnapshot(
        provider: .claudeSecondary,
        fiveHour: fiveHour,
        sevenDay: sevenDay,
        secondaryBucket: sonnet,
        lastUpdated: now
    )

    let extra: SecondaryClaudeExtraUsage? = response.extraUsage.map { ex in
        SecondaryClaudeExtraUsage(
            isEnabled: ex.isEnabled,
            utilization: ex.utilization.map { Int($0) },
            usedCents: ex.usedCredits,
            limitCents: ex.monthlyLimit
        )
    }

    return (snapshot, extra)
}

// MARK: - SecondaryClaudeUsageService

/// Polls `/api/oauth/usage` for an optional second Claude account authenticated
/// via `OAuthLoginService.secondary` (separate Keychain item, separate refresh
/// single-flight, separate poll timer). Does zero work unless `.claudeSecondary`
/// is active in `ProviderManager.activeFallbacks` and signed in.
final class SecondaryClaudeUsageService: ObservableObject {
    static let shared = SecondaryClaudeUsageService()

    @Published private(set) var currentSnapshot: ProviderSnapshot = .placeholder(for: .claudeSecondary)
    @Published private(set) var currentExtraUsage: SecondaryClaudeExtraUsage?
    @Published private(set) var error: String?
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var hasLoaded: Bool = false

    private var fiveHourSamples: [UsageSample] = []
    var fiveHourBurn: BurnEstimate? { estimateBurn(from: fiveHourSamples) }

    private var refreshTimer: Timer?
    private var isPolling = false
    private var normalInterval: TimeInterval {
        TimeInterval(clampedRefreshMinutes(SettingsManager.shared.settings.usageRefreshMinutes) * 60)
    }
    private let backoffInterval: TimeInterval = 15 * 60

    private let auth: OAuthLoginService
    private let historyStore: FallbackHistoryStore
    var urlSession: URLSession

    private var lastManualRefresh: Date?
    private let minManualRefresh: TimeInterval = 10
    private let gateLock = NSLock()
    private var gate = FetchGate()

    init(
        auth: OAuthLoginService = .secondary,
        urlSession: URLSession = .shared,
        historyStore: FallbackHistoryStore = .shared
    ) {
        self.auth = auth
        self.urlSession = urlSession
        self.historyStore = historyStore
    }

    func canRefreshNow(_ now: Date = Date()) -> Bool {
        manualRefreshAllowed(last: lastManualRefresh, now: now, minInterval: minManualRefresh)
    }

    func startPolling() {
        guard auth.isSignedIn else {
            stopPolling()
            return
        }
        guard !isPolling else { return }
        isPolling = true
        fetchUsage()
        scheduleTimer(interval: normalInterval)
    }

    func stopPolling() {
        isPolling = false
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    /// Clear cached readings when the user signs out of the secondary account.
    @MainActor
    func clearForSignOut() {
        stopPolling()
        fiveHourSamples = []
        hasLoaded = false
        currentSnapshot = .placeholder(for: .claudeSecondary)
        currentExtraUsage = nil
        error = nil
        isLoading = false
    }

    private func scheduleTimer(interval: TimeInterval) {
        refreshTimer?.invalidate()
        guard isPolling else { return }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            self?.fetchUsage()
        }
    }

    @discardableResult
    func fetchUsage(manual: Bool = false) -> Bool {
        if manual {
            guard canRefreshNow() else { return false }
            lastManualRefresh = Date()
        }
        gateLock.lock()
        let start = gate.begin()
        gateLock.unlock()
        guard start else { return true }

        DispatchQueue.main.async { self.isLoading = true }

        Task {
            var rateLimited = false
            defer { self.fetchFinished(rateLimited: rateLimited) }
            do {
                let token = try await auth.validAccessToken()
                let response = try await fetchOAuthUsage(accessToken: token)
                let now = Date()
                let (snapshot, extra) = secondaryClaudeSnapshot(from: response, now: now)
                let fiveHourUtil = snapshot.fiveHour?.utilization ?? 0
                let sevenDayUtil = snapshot.sevenDay?.utilization ?? 0

                await MainActor.run {
                    if snapshot.fiveHour != nil {
                        self.fiveHourSamples = appendingSample(
                            UsageSample(time: now, utilization: fiveHourUtil),
                            to: self.fiveHourSamples
                        )
                    }
                    self.historyStore.record(
                        provider: .claudeSecondary,
                        fiveHour: fiveHourUtil,
                        sevenDay: sevenDayUtil
                    )
                    self.currentExtraUsage = extra
                    self.hasLoaded = true
                    self.currentSnapshot = snapshot
                    self.error = nil
                    self.isLoading = false
                    self.scheduleTimer(interval: self.normalInterval)
                }
            } catch let error as NSError {
                let isUsageHTTP = error.domain == "OAuthUsage"
                let isRateLimit = isRateLimitError(error)
                rateLimited = isRateLimit
                let isAuthError = isUsageHTTP && (error.code == 401 || error.code == 403)
                let needsWiderScope = isMissingScopeRejection(error)
                    && !OAuthConfig.scopeFallbackActive()
                await MainActor.run {
                    if needsWiderScope {
                        OAuthConfig.recordScopeFallback()
                        self.auth.signOut()
                        self.error = "ClaudeGlance needs one more permission to read usage. Sign in to your second Claude account again in Settings."
                        self.scheduleTimer(interval: self.normalInterval)
                        self.isLoading = false
                        return
                    }
                    if isAuthError { self.auth.invalidateCache() }
                    let delay = isRateLimit
                        ? usageRetryDelay(retryAfter: error.userInfo["Retry-After"] as? String,
                                          fallback: self.backoffInterval)
                        : self.normalInterval
                    self.error = usageErrorMessage(for: error, retryAt: Date().addingTimeInterval(delay))
                    self.scheduleTimer(interval: delay)
                    self.isLoading = false
                }
            }
        }
        return true
    }

    private func fetchFinished(rateLimited: Bool) {
        gateLock.lock()
        let again = gate.finish(rateLimited: rateLimited)
        gateLock.unlock()
        if again { DispatchQueue.main.async { self.fetchUsage() } }
    }

    func fetchOAuthUsage(accessToken: String) async throws -> OAuthUsageResponse {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")

        #if DEBUG
        print("[SecondaryClaudeUsageService] GET /api/oauth/usage")
        #endif

        let (data, response) = try await urlSession.data(for: request)
        let body = String(data: data, encoding: .utf8) ?? "<binary>"

        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }

        #if DEBUG
        print("[SecondaryClaudeUsageService] HTTP \(http.statusCode) — \(body.prefix(300))")
        #endif

        guard http.statusCode == 200 else {
            var info: [String: Any] = [NSLocalizedDescriptionKey: "HTTP \(http.statusCode): \(body)"]
            if let retryAfter = http.value(forHTTPHeaderField: "Retry-After") {
                info["Retry-After"] = retryAfter
            }
            throw NSError(domain: "OAuthUsage", code: http.statusCode, userInfo: info)
        }

        return try JSONDecoder().decode(OAuthUsageResponse.self, from: data)
    }
}
