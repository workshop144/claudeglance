import Foundation

// MARK: - Antigravity CLI (`agy usage --json`) response model

struct AgyUsageResponse: Decodable {
    let status: String?
    let response: String?
    let command: CommandPayload?

    struct CommandPayload: Decodable {
        let name: String?
        let data: DataPayload?
    }

    struct DataPayload: Decodable {
        let description: String?
        let groups: [ModelGroup]?
    }

    struct ModelGroup: Decodable {
        let name: String
        let description: String?
        let buckets: [Bucket]
    }

    struct Bucket: Decodable {
        let id: String?
        let name: String?
        let description: String?
        let window: String?
        let remainingFraction: Double?
        let resetTime: String?

        enum CodingKeys: String, CodingKey {
            case id, name, description, window
            case remainingFraction = "remaining_fraction"
            case resetTime = "reset_time"
        }
    }
}

// MARK: - Errors & pure parsing

enum GeminiUsageError: LocalizedError, Equatable {
    case cliNotFound
    case notSignedIn
    case commandFailed(exitCode: Int32, detail: String?)
    case timedOut
    case invalidJSON
    case noQuotaBuckets

    var errorDescription: String? {
        switch self {
        case .cliNotFound:
            return "Antigravity CLI (agy) not found — install it to track Gemini usage"
        case .notSignedIn:
            return "Sign in with `agy login` to check Gemini quota"
        case .commandFailed(let code, _):
            return "Couldn't read Gemini usage (agy exited \(code))"
        case .timedOut:
            return "Timed out waiting for `agy usage` — will retry next poll"
        case .invalidJSON:
            return "Couldn't parse `agy usage --json` output"
        case .noQuotaBuckets:
            return "No 5h/weekly Gemini quota reported for this account"
        }
    }
}

/// Convert a `remaining_fraction` (0.0 = exhausted, 1.0 = full headroom) into
/// a clamped "used %" integer (0–100) matching Claude's utilization convention.
func utilizationFromRemainingFraction(_ remaining: Double) -> Int {
    let clamped = min(1.0, max(0.0, remaining))
    return min(100, max(0, Int(((1.0 - clamped) * 100.0).rounded())))
}

/// Parse the stdout JSON from `agy usage --json` into a normalized
/// `ProviderSnapshot`. Pure and unit-testable.
func parseAgyUsageJSON(_ data: Data, now: Date = Date()) throws -> ProviderSnapshot {
    let decoded: AgyUsageResponse
    do {
        decoded = try JSONDecoder().decode(AgyUsageResponse.self, from: data)
    } catch {
        throw GeminiUsageError.invalidJSON
    }

    if let status = decoded.status?.uppercased(), !status.isEmpty, status != "SUCCESS" {
        if let msg = decoded.response?.lowercased(),
           msg.contains("sign in") || msg.contains("login") || msg.contains("auth") || msg.contains("api key") {
            throw GeminiUsageError.notSignedIn
        }
        throw GeminiUsageError.commandFailed(exitCode: 1, detail: decoded.response)
    }

    let groups = decoded.command?.data?.groups ?? []
    guard !groups.isEmpty else {
        throw GeminiUsageError.noQuotaBuckets
    }

    // Prefer the explicit "Gemini Models" group; fall back to the first group if
    // Google ever adjusts the group label.
    let geminiGroup = groups.first { $0.name.localizedCaseInsensitiveContains("gemini") } ?? groups[0]

    let fiveHourBucket = geminiGroup.buckets.first {
        $0.window?.lowercased() == "5h" || ($0.id?.lowercased().hasSuffix("-5h") == true)
    }
    let weeklyBucket = geminiGroup.buckets.first {
        $0.window?.lowercased() == "weekly" || ($0.id?.lowercased().hasSuffix("-weekly") == true)
    }

    func toWindow(_ bucket: AgyUsageResponse.Bucket?) -> ProviderWindow? {
        guard let bucket, let remaining = bucket.remainingFraction else { return nil }
        let resetAt: Date? = bucket.resetTime.flatMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : parseResetTimestamp(trimmed)
        }
        return ProviderWindow(
            utilization: utilizationFromRemainingFraction(remaining),
            resetAt: resetAt,
            resetIn: resetAt.map { formatTimeRemaining(until: $0, from: now) }
        )
    }

    let fiveHour = toWindow(fiveHourBucket)
    let weekly = toWindow(weeklyBucket)

    guard fiveHour != nil || weekly != nil else {
        throw GeminiUsageError.noQuotaBuckets
    }

    // Optional third-party bucket (e.g. "Claude and GPT models" on Antigravity
    // Pro/Ultra). Only surface once there is non-zero usage, mirroring how
    // Claude keeps the Sonnet row quiet when unused.
    var secondary: SecondaryBucket? = nil
    if let thirdPartyGroup = groups.first(where: { $0.name != geminiGroup.name }) {
        let bucket = thirdPartyGroup.buckets.first {
            $0.window?.lowercased() == "weekly" || ($0.id?.lowercased().hasSuffix("-weekly") == true)
        } ?? thirdPartyGroup.buckets.first
        if let bucket, let remaining = bucket.remainingFraction {
            let util = utilizationFromRemainingFraction(remaining)
            if util > 0 {
                let resetAt = bucket.resetTime.flatMap { $0.isEmpty ? nil : parseResetTimestamp($0) }
                secondary = SecondaryBucket(label: "3P models", utilization: util, resetAt: resetAt)
            }
        }
    }

    return ProviderSnapshot(
        provider: .gemini,
        fiveHour: fiveHour,
        sevenDay: weekly,
        secondaryBucket: secondary,
        lastUpdated: now
    )
}

// MARK: - CLI discovery (pure, testable)

/// Locate the `agy` binary across PATH and standard macOS installation locations.
/// GUI apps launched by Finder/Login Items inherit a minimal PATH (`/usr/bin:/bin`),
/// so checking Homebrew and user-local paths ensures reliable discovery.
func findAgyBinary(
    pathEnv: String? = ProcessInfo.processInfo.environment["PATH"],
    homeDir: String = NSHomeDirectory(),
    isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
) -> String? {
    var candidates: [String] = []
    if let pathEnv, !pathEnv.isEmpty {
        for dir in pathEnv.split(separator: ":") where !dir.isEmpty {
            candidates.append("\(dir)/agy")
        }
    }
    candidates += [
        "/opt/homebrew/bin/agy",
        "/usr/local/bin/agy",
        "\(homeDir)/.local/bin/agy",
        "\(homeDir)/.gemini/antigravity-cli/bin/agy"
    ]

    var seen = Set<String>()
    for path in candidates where seen.insert(path).inserted {
        if isExecutable(path) {
            return path
        }
    }
    return nil
}

// MARK: - Subprocess runner

struct AgyCommandResult: Equatable {
    let exitCode: Int32
    let stdout: Data
    let stderr: Data
}

/// Execute `agy usage --json` directly (no shell) with a bounded timeout and
/// concurrent pipe draining so large outputs can never deadlock.
func runAgyUsageProcess(executablePath: String, timeout: TimeInterval = 15) async throws -> AgyCommandResult {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = ["usage", "--json"]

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
                continuation.resume(throwing: GeminiUsageError.cliNotFound)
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
                continuation.resume(throwing: GeminiUsageError.timedOut)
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

/// Classify a non-zero `agy usage --json` result into a concise user-facing error.
func classifyAgyFailure(exitCode: Int32, stdout: Data, stderr: Data) -> GeminiUsageError {
    let combined = (String(data: stderr, encoding: .utf8) ?? "")
        + " "
        + (String(data: stdout, encoding: .utf8) ?? "")
    let lower = combined.lowercased()
    if lower.contains("not logged in")
        || lower.contains("sign in")
        || lower.contains("agy login")
        || lower.contains("unauthenticated")
        || lower.contains("api key") {
        return .notSignedIn
    }
    return .commandFailed(exitCode: exitCode, detail: nil)
}

// MARK: - GeminiUsageService

final class GeminiUsageService: ObservableObject {
    static let shared = GeminiUsageService()

    @Published private(set) var currentSnapshot: ProviderSnapshot = .placeholder(for: .gemini)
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

    // Injectable seams for unit testing.
    var binaryResolver: () -> String? = { findAgyBinary() }
    var commandRunner: (String) async throws -> AgyCommandResult = { path in
        try await runAgyUsageProcess(executablePath: path)
    }

    var detectedCLIPath: String? { binaryResolver() }
    var isCLIAvailable: Bool { binaryResolver() != nil }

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
                guard let path = self.binaryResolver() else {
                    throw GeminiUsageError.cliNotFound
                }
                let result = try await self.commandRunner(path)
                guard result.exitCode == 0 else {
                    throw classifyAgyFailure(exitCode: result.exitCode, stdout: result.stdout, stderr: result.stderr)
                }
                let snapshot = try parseAgyUsageJSON(result.stdout, now: Date())

                await MainActor.run {
                    if let fiveHour = snapshot.fiveHour {
                        self.fiveHourSamples = appendingSample(
                            UsageSample(time: snapshot.lastUpdated, utilization: fiveHour.utilization),
                            to: self.fiveHourSamples
                        )
                    }
                    FallbackHistoryStore.shared.record(
                        provider: .gemini,
                        fiveHour: snapshot.fiveHour?.utilization ?? 0,
                        sevenDay: snapshot.sevenDay?.utilization ?? 0,
                        at: snapshot.lastUpdated
                    )
                    self.hasLoaded = true
                    self.currentSnapshot = snapshot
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
