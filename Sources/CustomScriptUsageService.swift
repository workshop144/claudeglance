import Foundation

// MARK: - Custom JSON script fallback provider

/// Minimal, flexible JSON contract a user-provided executable script can print
/// to stdout so any subscription (Cursor, GitHub Copilot, Windsurf, etc.) plugs
/// into ClaudeGlance's Secondary/Third fallback slots without brittle scrapers:
///
/// ```json
/// {
///   "name": "Cursor",
///   "plan": "Pro",
///   "five_hour": { "utilization": 32, "resets_at": "2026-12-17T18:00:00Z" },
///   "seven_day": { "utilization": 45, "resets_at": "2026-12-22T00:00:00Z", "label": "Month" }
/// }
/// ```
/// Either `utilization` (0–100 used) or `remaining_fraction` (0.0–1.0 left) may
/// be supplied per window; `resets_at` accepts an ISO-8601 string or Unix epoch seconds.
struct CustomScriptResponse: Decodable {
    let name: String?
    let plan: String?
    let fiveHour: ScriptWindow?
    let sevenDay: ScriptWindow?

    enum CodingKeys: String, CodingKey {
        case name, plan
        case fiveHour = "five_hour"
        case sevenDay = "seven_day"
    }

    struct ScriptWindow: Decodable {
        let utilization: Double?
        let remainingFraction: Double?
        let resetsAtDate: Date?
        let label: String?

        enum CodingKeys: String, CodingKey {
            case utilization
            case remainingFraction = "remaining_fraction"
            case resetsAt = "resets_at"
            case label
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            utilization = try c.decodeIfPresent(Double.self, forKey: .utilization)
            remainingFraction = try c.decodeIfPresent(Double.self, forKey: .remainingFraction)
            label = try c.decodeIfPresent(String.self, forKey: .label)
            if let str = try? c.decodeIfPresent(String.self, forKey: .resetsAt), !str.isEmpty {
                resetsAtDate = parseResetTimestamp(str)
            } else if let epoch = try? c.decodeIfPresent(Double.self, forKey: .resetsAt), epoch > 0 {
                resetsAtDate = Date(timeIntervalSince1970: epoch)
            } else {
                resetsAtDate = nil
            }
        }
    }
}

enum CustomScriptUsageError: LocalizedError, Equatable {
    case notConfigured
    case notExecutable(String)
    case commandFailed(Int32)
    case timedOut
    case invalidJSON
    case noQuotaBuckets

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Choose an executable script in Settings to track custom usage"
        case .notExecutable(let path):
            return "Custom script is not executable (\(path)) — run `chmod +x`"
        case .commandFailed(let code):
            return "Custom usage script exited with status \(code)"
        case .timedOut:
            return "Custom usage script timed out — will retry next poll"
        case .invalidJSON:
            return "Couldn't parse JSON from custom usage script"
        case .noQuotaBuckets:
            return "Custom script output had no five_hour or seven_day window"
        }
    }
}

/// Expand leading `~` and trim whitespace on a user-entered script path. Pure.
func resolvedCustomScriptPath(_ raw: String, homeDir: String = NSHomeDirectory()) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if trimmed == "~" { return homeDir }
    if trimmed.hasPrefix("~/") {
        return homeDir + String(trimmed.dropFirst())
    }
    return trimmed
}

/// Parse stdout JSON from a custom fallback script into a `ProviderSnapshot` plus
/// an optional display name override reported by the script itself. Pure.
func parseCustomScriptJSON(_ data: Data, now: Date = Date()) throws -> (snapshot: ProviderSnapshot, customName: String?) {
    let decoded: CustomScriptResponse
    do {
        decoded = try JSONDecoder().decode(CustomScriptResponse.self, from: data)
    } catch {
        throw CustomScriptUsageError.invalidJSON
    }

    func toWindow(_ raw: CustomScriptResponse.ScriptWindow?) -> ProviderWindow? {
        guard let raw else { return nil }
        let util: Int
        if let used = raw.utilization {
            util = min(100, max(0, Int(used.rounded())))
        } else if let rem = raw.remainingFraction {
            util = utilizationFromRemainingFraction(rem)
        } else {
            return nil
        }
        let resetAt = raw.resetsAtDate
        let label = raw.label?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ProviderWindow(
            utilization: util,
            resetAt: resetAt,
            resetIn: resetAt.map { formatTimeRemaining(until: $0, from: now) },
            label: (label?.isEmpty == false) ? label : nil
        )
    }

    let five = toWindow(decoded.fiveHour)
    let seven = toWindow(decoded.sevenDay)
    guard five != nil || seven != nil else {
        throw CustomScriptUsageError.noQuotaBuckets
    }

    let plan = decoded.plan?.trimmingCharacters(in: .whitespacesAndNewlines)
    let name = decoded.name?.trimmingCharacters(in: .whitespacesAndNewlines)
    let snapshot = ProviderSnapshot(
        provider: .custom,
        fiveHour: five,
        sevenDay: seven,
        secondaryBucket: nil,
        planLabel: (plan?.isEmpty == false) ? plan : nil,
        lastUpdated: now
    )
    return (snapshot, (name?.isEmpty == false) ? name : nil)
}

/// Run the user's custom executable directly (no shell) with a bounded timeout
/// and concurrent pipe draining.
func runCustomScriptProcess(executablePath: String, timeout: TimeInterval = 15) async throws -> AgyCommandResult {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = []

            var env = ProcessInfo.processInfo.environment
            let existingPath = env["PATH"] ?? "/usr/bin:/bin"
            if !existingPath.contains("/opt/homebrew/bin") {
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
            }
            process.environment = env

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe
            process.standardInput = FileHandle.nullDevice

            do {
                try process.run()
            } catch {
                continuation.resume(throwing: CustomScriptUsageError.notExecutable(executablePath))
                return
            }

            let outGroup = DispatchGroup()
            var stdoutData = Data()
            var stderrData = Data()

            outGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                stdoutData = outPipe.fileHandleForReading.readDataToEndOfFile()
                outGroup.leave()
            }
            outGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                stderrData = errPipe.fileHandleForReading.readDataToEndOfFile()
                outGroup.leave()
            }

            let done = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in done.signal() }

            if done.wait(timeout: .now() + timeout) == .timedOut {
                process.terminate()
                _ = done.wait(timeout: .now() + 2)
                continuation.resume(throwing: CustomScriptUsageError.timedOut)
                return
            }

            _ = outGroup.wait(timeout: .now() + 2)
            continuation.resume(returning: AgyCommandResult(
                exitCode: process.terminationStatus,
                stdout: stdoutData,
                stderr: stderrData
            ))
        }
    }
}

// MARK: - CustomScriptUsageService

final class CustomScriptUsageService: ObservableObject {
    static let shared = CustomScriptUsageService()

    @Published private(set) var currentSnapshot: ProviderSnapshot = .placeholder(for: .custom)
    @Published private(set) var reportedName: String?
    @Published private(set) var error: String?
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var hasLoaded: Bool = false
    @Published private(set) var isPolling: Bool = false

    private var fiveHourSamples: [UsageSample] = []
    var fiveHourBurn: BurnEstimate? { estimateBurn(from: fiveHourSamples) }

    private var refreshTimer: Timer?
    private var normalInterval: TimeInterval {
        TimeInterval(clampedRefreshMinutes(SettingsManager.shared.settings.usageRefreshMinutes) * 60)
    }

    private var lastManualRefresh: Date?
    private let minManualRefresh: TimeInterval = 10
    private let gateLock = NSLock()
    private var gate = FetchGate()

    var executableChecker: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    var commandRunner: (String) async throws -> AgyCommandResult = { path in
        try await runCustomScriptProcess(executablePath: path)
    }

    var resolvedPath: String? {
        resolvedCustomScriptPath(SettingsManager.shared.settings.customFallbackScriptPath)
    }

    var isScriptAvailable: Bool {
        guard let path = resolvedPath else { return false }
        return executableChecker(path)
    }

    /// Preferred display label: script-reported `"name"`, else Settings label,
    /// else `"Custom"`.
    var effectiveName: String {
        if let reported = reportedName, !reported.isEmpty { return reported }
        let configured = SettingsManager.shared.settings.customFallbackName
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return configured.isEmpty ? "Custom" : configured
    }

    private init() {}

    func canRefreshNow(_ now: Date = Date()) -> Bool {
        manualRefreshAllowed(last: lastManualRefresh, now: now, minInterval: minManualRefresh)
    }

    func startPolling() {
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
            defer { self.fetchFinished() }
            do {
                guard let path = self.resolvedPath else {
                    throw CustomScriptUsageError.notConfigured
                }
                guard self.executableChecker(path) else {
                    throw CustomScriptUsageError.notExecutable(path)
                }
                let result = try await self.commandRunner(path)
                guard result.exitCode == 0 else {
                    throw CustomScriptUsageError.commandFailed(result.exitCode)
                }
                let parsed = try parseCustomScriptJSON(result.stdout, now: Date())

                await MainActor.run {
                    if let fiveHour = parsed.snapshot.fiveHour {
                        self.fiveHourSamples = appendingSample(
                            UsageSample(time: parsed.snapshot.lastUpdated, utilization: fiveHour.utilization),
                            to: self.fiveHourSamples
                        )
                    }
                    FallbackHistoryStore.shared.record(
                        provider: .custom,
                        fiveHour: parsed.snapshot.fiveHour?.utilization ?? 0,
                        sevenDay: parsed.snapshot.sevenDay?.utilization ?? 0,
                        at: parsed.snapshot.lastUpdated
                    )
                    self.reportedName = parsed.customName
                    self.hasLoaded = true
                    self.currentSnapshot = parsed.snapshot
                    self.error = nil
                    self.isLoading = false
                    self.scheduleTimer(interval: self.normalInterval)
                }
            } catch {
                await MainActor.run {
                    self.error = error.localizedDescription
                    self.isLoading = false
                    self.scheduleTimer(interval: self.normalInterval)
                }
            }
        }
        return true
    }

    private func fetchFinished() {
        gateLock.lock()
        let again = gate.finish(rateLimited: false)
        gateLock.unlock()
        if again && isPolling {
            DispatchQueue.main.async { self.fetchUsage() }
        }
    }
}
