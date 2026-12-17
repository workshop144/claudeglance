import Foundation

// MARK: - Persisted utilization history

/// One persisted utilization reading — the OAuth 5h/7d percentages aren't in the
/// local jsonl, so we record them ourselves to chart their trend over time.
struct HistorySample: Codable, Equatable {
    let t: Date
    let h5: Int
    let h7: Int
    // Sonnet-weekly %, optional so files written before this field still decode.
    let hSonnet: Int?

    init(t: Date, h5: Int, h7: Int, hSonnet: Int? = nil) {
        self.t = t; self.h5 = h5; self.h7 = h7; self.hSonnet = hSonnet
    }
}

/// Drops samples older than `cutoff` — pure, testable.
func prunedHistory(_ samples: [HistorySample], since cutoff: Date) -> [HistorySample] {
    samples.filter { $0.t >= cutoff }
}

/// Recent 5h-utilization values (oldest → newest) within `window` of `now`. Pure.
func recentFiveHour(_ samples: [HistorySample], within window: TimeInterval, now: Date) -> [Int] {
    prunedHistory(samples, since: now.addingTimeInterval(-window)).map { $0.h5 }
}

/// Rolls samples older than `rawWindow` down to one per hour, keeping that hour's
/// *worst* 5h reading (ties go to the later sample, so the 7d/Sonnet figures
/// alongside it stay the freshest of the hour). Full 5-minute resolution is what
/// the sparkline and "what happened just now" need; a year of it is 100k samples
/// for a chart that can't render them, so older history is thinned instead of
/// thrown away. Pure, testable.
func downsampledHistory(_ samples: [HistorySample], now: Date,
                        rawWindow: TimeInterval = 48 * 3600) -> [HistorySample] {
    let cutoff = now.addingTimeInterval(-rawWindow)
    var hourly: [Int: HistorySample] = [:]
    var recent: [HistorySample] = []

    for s in samples {
        guard s.t < cutoff else { recent.append(s); continue }
        let hour = Int(floor(s.t.timeIntervalSinceReferenceDate / 3600))
        if let kept = hourly[hour] {
            if s.h5 > kept.h5 || (s.h5 == kept.h5 && s.t >= kept.t) { hourly[hour] = s }
        } else {
            hourly[hour] = s
        }
    }
    return (Array(hourly.values) + recent).sorted { $0.t < $1.t }
}

/// Unions two readings of the history, de-duplicated by timestamp. Used to
/// reconcile the primary and mirror copies on load — whichever survived an
/// uninstall restores what the other lost — and to fold in an imported backup.
///
/// Samples less than a second apart are the same sample, with `a` winning:
/// backups written before 1.8.1 stored whole-second timestamps (truncated) and
/// 1.8.1 stores milliseconds (rounded, so x.9996 can come back as x+1.000), while
/// live samples carry the full fraction. Exact or same-second matching misses
/// some of those pairs and the sample comes back twice. Polls are minutes apart,
/// so two real samples are never within a second of each other.
func mergedHistory(_ a: [HistorySample], _ b: [HistorySample]) -> [HistorySample] {
    func second(_ d: Date) -> Int64 { Int64(floor(d.timeIntervalSinceReferenceDate)) }
    var bySecond: [Int64: HistorySample] = [:]
    for s in a { bySecond[second(s.t)] = s }
    for s in b {
        let k = second(s.t)
        let known = (k - 1...k + 1).contains { key in
            guard let other = bySecond[key] else { return false }
            return abs(other.t.timeIntervalSince(s.t)) < 1
        }
        if !known { bySecond[k] = s }
    }
    return bySecond.values.sorted { $0.t < $1.t }
}

/// Records the OAuth 5h/7d utilization on each poll and persists it to both
/// history locations, thinned and pruned to a rolling year. The in-memory
/// `samples` is the read path (touched only on the main thread, like the menu);
/// disk writes are async.
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()

    static let fileName = "usage-history.json"

    @Published private(set) var samples: [HistorySample] = []
    /// Keep a year. Beyond ~48h the samples are hourly, so a full year is roughly
    /// 9k rows — small enough to load eagerly, long enough to show a real trend.
    private let retention: TimeInterval = 365 * 24 * 3600
    private let io = DispatchQueue(label: "io.github.broots144.ClaudeGlance.history", qos: .utility)

    private init() {
        samples = DurableJSON.load(HistoryStore.fileName, as: [HistorySample].self,
                                   merging: mergedHistory) ?? []
    }

    /// Blocks until every save queued so far has run (tests).
    func waitForPendingSaves() { io.sync {} }

    /// Append a reading (main thread), thin + prune the in-memory window, persist async.
    func record(fiveHour: Int, sevenDay: Int, sonnet: Int? = nil, at date: Date = Date()) {
        samples.append(HistorySample(t: date, h5: fiveHour, h7: sevenDay, hSonnet: sonnet))
        samples = downsampledHistory(prunedHistory(samples, since: date.addingTimeInterval(-retention)),
                                     now: date)
        let snapshot = samples
        io.async { DurableJSON.save(snapshot, to: HistoryStore.fileName) }
    }

    /// Recent 5h values for the in-menu sparkline (default: last 2 hours).
    func fiveHourTrend(within window: TimeInterval = 2 * 3600, now: Date = Date()) -> [Int] {
        recentFiveHour(samples, within: window, now: now)
    }

    /// The last `days` of samples. Callers that reason about "recent" pressure —
    /// the plan-fit nudge, the default chart range — must window explicitly now
    /// that the store keeps a year; an all-time peak would pin those to whatever
    /// the worst week of the year was.
    func recent(days: Int, now: Date = Date()) -> [HistorySample] {
        prunedHistory(samples, since: now.addingTimeInterval(-Double(days) * 24 * 3600))
    }

    /// Folds an imported history in — the restore path.
    func merge(_ imported: [HistorySample], now: Date = Date()) {
        let union = mergedHistory(samples, imported)
        samples = downsampledHistory(prunedHistory(union, since: now.addingTimeInterval(-retention)),
                                     now: now)
        let snapshot = samples
        io.async { DurableJSON.save(snapshot, to: HistoryStore.fileName) }
    }
}

// MARK: - Fallback provider utilization history

/// Persisted utilization history for non-Claude fallback providers (Gemini,
/// Codex, Custom), stored in a separate file (`fallback-history.json`) so
/// Claude's existing `usage-history.json` and `HistoryBackup` stay untouched
/// and backward-compatible.
struct FallbackHistoryArchive: Codable, Equatable {
    var byProvider: [String: [HistorySample]]

    init(byProvider: [String: [HistorySample]] = [:]) {
        self.byProvider = byProvider
    }
}

/// Union two fallback-history archives per provider key using `mergedHistory`.
func mergedFallbackHistory(_ a: FallbackHistoryArchive, _ b: FallbackHistoryArchive) -> FallbackHistoryArchive {
    var out = a.byProvider
    for (key, samples) in b.byProvider {
        out[key] = mergedHistory(out[key] ?? [], samples)
    }
    return FallbackHistoryArchive(byProvider: out)
}

final class FallbackHistoryStore: ObservableObject {
    static let shared = FallbackHistoryStore()

    static let fileName = "fallback-history.json"

    @Published private(set) var byProvider: [String: [HistorySample]] = [:]
    private let retention: TimeInterval = 365 * 24 * 3600
    private let io = DispatchQueue(label: "io.github.broots144.ClaudeGlance.fallback-history", qos: .utility)

    private init() {
        let loaded = DurableJSON.load(FallbackHistoryStore.fileName, as: FallbackHistoryArchive.self,
                                      merging: mergedFallbackHistory)
        byProvider = loaded?.byProvider ?? [:]
    }

    func waitForPendingSaves() { io.sync {} }

    func samples(for provider: ProviderID) -> [HistorySample] {
        byProvider[provider.rawValue] ?? []
    }

    func recent(for provider: ProviderID, days: Int, now: Date = Date()) -> [HistorySample] {
        prunedHistory(samples(for: provider), since: now.addingTimeInterval(-Double(days) * 24 * 3600))
    }

    func fiveHourTrend(for provider: ProviderID, within window: TimeInterval = 2 * 3600, now: Date = Date()) -> [Int] {
        recentFiveHour(samples(for: provider), within: window, now: now)
    }

    func record(provider: ProviderID, fiveHour: Int, sevenDay: Int, at date: Date = Date()) {
        guard provider != .claude else { return }
        var list = byProvider[provider.rawValue] ?? []
        list.append(HistorySample(t: date, h5: fiveHour, h7: sevenDay))
        list = downsampledHistory(prunedHistory(list, since: date.addingTimeInterval(-retention)), now: date)
        byProvider[provider.rawValue] = list
        let archive = FallbackHistoryArchive(byProvider: byProvider)
        io.async { DurableJSON.save(archive, to: FallbackHistoryStore.fileName) }
    }
}
