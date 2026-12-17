import Foundation

// MARK: - Codex CLI (`codex app-server --stdio`, `account/rateLimits/read`) model

struct CodexRPCResponse: Decodable {
    let id: Int?
    let result: ResultPayload?
    let error: RPCErrorPayload?

    struct RPCErrorPayload: Decodable {
        let code: Int?
        let message: String?
    }

    struct ResultPayload: Decodable {
        let rateLimits: RateLimits?
        let rateLimitsByLimitId: [String: RateLimits]?
    }

    struct RateLimits: Decodable {
        let limitId: String?
        let primary: RateWindow?
        let secondary: RateWindow?
        let planType: String?
    }

    struct RateWindow: Decodable {
        let usedPercent: Double?
        let windowDurationMins: Int?
        let resetsAt: Int?
    }
}

// MARK: - Errors & pure parsing

enum CodexUsageError: LocalizedError, Equatable {
    case cliNotFound
    case notSignedIn
    case rpcFailed(String)
    case timedOut
    case invalidJSON
    case noQuotaBuckets

    var errorDescription: String? {
        switch self {
        case .cliNotFound:
            return "Codex CLI (codex) not found — install it to track Codex usage"
        case .notSignedIn:
            return "Sign in with `codex login` to check Codex quota"
        case .rpcFailed(let detail):
            return detail.isEmpty ? "Couldn't read Codex usage" : "Couldn't read Codex usage (\(detail))"
        case .timedOut:
            return "Timed out waiting for Codex app-server — will retry next poll"
        case .invalidJSON:
            return "Couldn't parse Codex rate-limit response"
        case .noQuotaBuckets:
            return "No quota windows reported for this Codex account"
        }
    }
}

/// Convert a Codex `usedPercent` (0–100, possibly fractional) into a clamped Int.
func clampedCodexUsedPercent(_ used: Double) -> Int {
    min(100, max(0, Int(used.rounded())))
}

/// Parse the JSON-RPC response line for `account/rateLimits/read` into a
/// normalized `ProviderSnapshot`. Pure and unit-testable.
///
/// Window classification uses `windowDurationMins` rather than assuming
/// `primary == 5h`:
/// - `<= 720` mins (e.g. 300m = 5h) maps to `fiveHour`
/// - `> 720` mins (e.g. 10080m = 7d, or 43200m = 30d on Free tier) maps to
///   `sevenDay` with a `"Month"` label when `>= 28 days`
func parseCodexRateLimitsJSON(_ data: Data, now: Date = Date()) throws -> ProviderSnapshot {
    let decoded: CodexRPCResponse
    do {
        decoded = try JSONDecoder().decode(CodexRPCResponse.self, from: data)
    } catch {
        throw CodexUsageError.invalidJSON
    }

    if let rpcError = decoded.error {
        let msg = rpcError.message ?? ""
        let lower = msg.lowercased()
        if lower.contains("login") || lower.contains("sign in") || lower.contains("auth") || lower.contains("unauthorized") {
            throw CodexUsageError.notSignedIn
        }
        throw CodexUsageError.rpcFailed(msg)
    }

    let limits = decoded.result?.rateLimits
        ?? decoded.result?.rateLimitsByLimitId?["codex"]
        ?? decoded.result?.rateLimitsByLimitId?.values.first

    guard let limits else {
        throw CodexUsageError.noQuotaBuckets
    }

    func toWindow(_ raw: CodexRPCResponse.RateWindow?, defaultLabel: String?) -> ProviderWindow? {
        guard let raw, let used = raw.usedPercent else { return nil }
        let resetAt: Date? = raw.resetsAt.flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
        let label: String?
        if let mins = raw.windowDurationMins, mins >= 28 * 1440 {
            label = "Month"
        } else {
            label = defaultLabel
        }
        return ProviderWindow(
            utilization: clampedCodexUsedPercent(used),
            resetAt: resetAt,
            resetIn: resetAt.map { formatTimeRemaining(until: $0, from: now) },
            label: label
        )
    }

    var fiveHour: ProviderWindow? = nil
    var longWindow: ProviderWindow? = nil

    let windows = [limits.primary, limits.secondary].compactMap { $0 }
    for raw in windows {
        let isShort = (raw.windowDurationMins ?? 300) <= 720
        if isShort && fiveHour == nil {
            fiveHour = toWindow(raw, defaultLabel: nil)
        } else if longWindow == nil {
            longWindow = toWindow(raw, defaultLabel: "Week")
        }
    }

    guard fiveHour != nil || longWindow != nil else {
        throw CodexUsageError.noQuotaBuckets
    }

    let planLabel: String? = limits.planType.flatMap { raw in
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst().lowercased()
    }

    return ProviderSnapshot(
        provider: .codex,
        fiveHour: fiveHour,
        sevenDay: longWindow,
        secondaryBucket: nil,
        planLabel: planLabel,
        lastUpdated: now
    )
}

// MARK: - CLI discovery (pure, testable)

/// Locate the `codex` binary across PATH and standard macOS installation paths.
func findCodexBinary(
    pathEnv: String? = ProcessInfo.processInfo.environment["PATH"],
    homeDir: String = NSHomeDirectory(),
    isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
) -> String? {
    var candidates: [String] = []
    if let pathEnv, !pathEnv.isEmpty {
        for dir in pathEnv.split(separator: ":") where !dir.isEmpty {
            candidates.append("\(dir)/codex")
        }
    }
    candidates += [
        "/opt/homebrew/bin/codex",
        "/usr/local/bin/codex",
        "\(homeDir)/.local/bin/codex",
        "\(homeDir)/.npm-global/bin/codex"
    ]

    var seen = Set<String>()
    for path in candidates where seen.insert(path).inserted {
        if isExecutable(path) {
            return path
        }
    }
    return nil
}

// MARK: - Official `codex app-server --stdio` RPC runner

/// Query `account/rateLimits/read` over `codex app-server --stdio` (direct
/// Process execution, no shell), then shut the child process down cleanly.
func runCodexRateLimitsRPC(executablePath: String, timeout: TimeInterval = 15) async throws -> Data {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = ["app-server", "--stdio"]

            var env = ProcessInfo.processInfo.environment
            let existingPath = env["PATH"] ?? "/usr/bin:/bin"
            if !existingPath.contains("/opt/homebrew/bin") {
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
            }
            process.environment = env

            let inPipe = Pipe()
            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardInput = inPipe
            process.standardOutput = outPipe
            process.standardError = errPipe

            do {
                try process.run()
            } catch {
                continuation.resume(throwing: CodexUsageError.cliNotFound)
                return
            }

            // Drain stderr concurrently so the buffer can never fill and deadlock.
            var stderrData = Data()
            DispatchQueue.global(qos: .utility).async {
                stderrData = errPipe.fileHandleForReading.readDataToEndOfFile()
            }

            let lock = NSLock()
            var finished = false
            func finish(_ result: Result<Data, Error>) {
                lock.lock()
                guard !finished else { lock.unlock(); return }
                finished = true
                lock.unlock()
                try? inPipe.fileHandleForWriting.close()
                if process.isRunning { process.terminate() }
                continuation.resume(with: result)
            }

            // Bounded timeout so a stalled app-server can never wedge polling.
            let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            timer.schedule(deadline: .now() + timeout)
            timer.setEventHandler {
                finish(.failure(CodexUsageError.timedOut))
            }
            timer.resume()
            defer { timer.cancel() }

            func writeLine(_ line: String) {
                if let bytes = (line + "\n").data(using: .utf8) {
                    try? inPipe.fileHandleForWriting.write(contentsOf: bytes)
                }
            }

            let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.10.0"
            writeLine(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"claudeglance","version":"\#(appVersion)"}}}"#)

            var buffer = Data()
            var sentRateRead = false
            let reader = outPipe.fileHandleForReading

            while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)

                while let nl = buffer.firstIndex(of: 0x0A) {
                    let lineData = buffer[buffer.startIndex..<nl]
                    buffer.removeSubrange(buffer.startIndex...nl)
                    guard !lineData.isEmpty,
                          let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                          let id = obj["id"] as? Int else { continue }

                    if id == 1 && !sentRateRead {
                        sentRateRead = true
                        writeLine(#"{"method":"initialized","params":{}}"#)
                        writeLine(#"{"id":2,"method":"account/rateLimits/read","params":{}}"#)
                    } else if id == 2 {
                        finish(.success(Data(lineData)))
                        return
                    }
                }
            }

            // EOF without a response to id == 2.
            let errText = String(data: stderrData, encoding: .utf8)?.lowercased() ?? ""
            if errText.contains("login") || errText.contains("sign in") || errText.contains("auth") {
                finish(.failure(CodexUsageError.notSignedIn))
            } else {
                finish(.failure(CodexUsageError.rpcFailed("codex exited before responding")))
            }
        }
    }
}

// MARK: - CodexUsageService

final class CodexUsageService: ObservableObject {
    static let shared = CodexUsageService()

    @Published private(set) var currentSnapshot: ProviderSnapshot = .placeholder(for: .codex)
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
    var binaryResolver: () -> String? = { findCodexBinary() }
    var rpcRunner: (String) async throws -> Data = { path in
        try await runCodexRateLimitsRPC(executablePath: path)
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
                    throw CodexUsageError.cliNotFound
                }
                let json = try await self.rpcRunner(path)
                let snapshot = try parseCodexRateLimitsJSON(json, now: Date())

                await MainActor.run {
                    if let fiveHour = snapshot.fiveHour {
                        self.fiveHourSamples = appendingSample(
                            UsageSample(time: snapshot.lastUpdated, utilization: fiveHour.utilization),
                            to: self.fiveHourSamples
                        )
                    }
                    FallbackHistoryStore.shared.record(
                        provider: .codex,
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
