import Foundation

// MARK: - Antigravity & Codex local transcript parsing (for streaks & activity)

private struct AntigravityLogLine: Decodable {
    let step_index: Int?
    let created_at: String?
    let model: String?
    let input_tokens: Int?
    let cache_read_tokens: Int?
    let output_tokens: Int?
    let tool_calls: [ToolCall]?

    struct ToolCall: Decodable {
        let id: String?
        let name: String?
    }
}

private struct CodexRolloutLine: Decodable {
    let timestamp: String?
    let type: String?
    let payload: Payload?

    struct Payload: Decodable {
        let type: String?
        let model: String?
        let info: TokenInfo?
    }

    struct TokenInfo: Decodable {
        let last_token_usage: TokenUsage?
        let total_token_usage: TokenUsage?
    }

    struct TokenUsage: Decodable {
        let input_tokens: Int?
        let cached_input_tokens: Int?
        let cache_write_input_tokens: Int?
        let output_tokens: Int?
        let total_tokens: Int?
    }
}

/// Parse an Antigravity `transcript.jsonl` chunk into `TranscriptEntry` records
/// compatible with `aggregateMetrics` and `aggregateToolUsage`. Pure/testable.
///
/// In Antigravity logs `input_tokens` is already non-cached input (distinct from
/// `cache_read_tokens`), matching Claude Code's accounting convention.
func parseAntigravityTranscript(_ data: Data, conversationId: String) -> [TranscriptEntry] {
    let decoder = JSONDecoder()
    var out: [TranscriptEntry] = []
    var index = 0

    for rawLine in data.split(separator: 0x0A) {
        index += 1
        guard let line = try? decoder.decode(AntigravityLogLine.self, from: Data(rawLine)),
              let ts = line.created_at,
              let date = parseResetTimestamp(ts) else { continue }

        let input = max(0, line.input_tokens ?? 0)
        let cacheRead = max(0, line.cache_read_tokens ?? 0)
        let output = max(0, line.output_tokens ?? 0)
        let tools: [TranscriptEntry.ToolUse] = (line.tool_calls ?? []).compactMap { call in
            guard let name = call.name, !name.isEmpty else { return nil }
            return TranscriptEntry.ToolUse(id: call.id, name: name)
        }

        let hasUsage = (input + cacheRead + output) > 0
        guard hasUsage || !tools.isEmpty else { continue }

        let usage: MetricsLogLine.Usage? = hasUsage
            ? MetricsLogLine.Usage(
                input_tokens: input,
                output_tokens: output,
                cache_read_input_tokens: cacheRead,
                cache_creation_input_tokens: 0
            )
            : nil
        let step = line.step_index ?? index
        out.append(TranscriptEntry(
            date: date,
            role: "assistant",
            messageId: "ag:\(conversationId):\(step)",
            requestId: nil,
            model: line.model ?? "gemini",
            usage: usage,
            toolUses: tools,
            sessionId: conversationId,
            isSidechain: false,
            cwd: nil,
            gitBranch: nil
        ))
    }
    return out
}

/// Parse a Codex `rollout-*.jsonl` file into `TranscriptEntry` records. Pure/testable.
///
/// In Codex `token_count` events, `last_token_usage.input_tokens` includes
/// `cached_input_tokens` (and `cache_write_input_tokens`), so we subtract them
/// before building `MetricsLogLine.Usage` to avoid double-counting. Duplicate
/// consecutive `total_token_usage.total_tokens` snapshots are skipped.
func parseCodexRollout(_ data: Data, sessionId: String) -> [TranscriptEntry] {
    let decoder = JSONDecoder()
    var out: [TranscriptEntry] = []
    var currentModel = "codex"
    var lastCumulativeTotal: Int? = nil
    var index = 0

    for rawLine in data.split(separator: 0x0A) {
        index += 1
        guard let line = try? decoder.decode(CodexRolloutLine.self, from: Data(rawLine)) else { continue }

        if let model = line.payload?.model, !model.isEmpty {
            currentModel = model
        }

        guard line.type == "event_msg",
              line.payload?.type == "token_count",
              let info = line.payload?.info,
              let last = info.last_token_usage,
              let ts = line.timestamp,
              let date = parseResetTimestamp(ts) else { continue }

        if let cumTotal = info.total_token_usage?.total_tokens {
            if cumTotal == lastCumulativeTotal { continue }
            lastCumulativeTotal = cumTotal
        }

        let rawInput = max(0, last.input_tokens ?? 0)
        let cacheRead = max(0, last.cached_input_tokens ?? 0)
        let cacheWrite = max(0, last.cache_write_input_tokens ?? 0)
        let nonCachedInput = max(0, rawInput - cacheRead - cacheWrite)
        let output = max(0, last.output_tokens ?? 0)

        guard (nonCachedInput + cacheRead + cacheWrite + output) > 0 else { continue }

        let usage = MetricsLogLine.Usage(
            input_tokens: nonCachedInput,
            output_tokens: output,
            cache_read_input_tokens: cacheRead,
            cache_creation_input_tokens: cacheWrite
        )
        out.append(TranscriptEntry(
            date: date,
            role: "assistant",
            messageId: "codex:\(sessionId):\(index)",
            requestId: nil,
            model: currentModel,
            usage: usage,
            toolUses: [],
            sessionId: sessionId,
            isSidechain: false,
            cwd: nil,
            gitBranch: nil
        ))
    }
    return out
}

// MARK: - Local directory discovery & mtime/size cache

/// Default Antigravity CLI brain directory (`~/.gemini/antigravity-cli/brain`).
func antigravityBrainDirectory(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
    home.appendingPathComponent(".gemini/antigravity-cli/brain", isDirectory: true)
}

/// Default Codex sessions directory (`$CODEX_HOME/sessions` or `~/.codex/sessions`).
func codexSessionsDirectory(
    env: [String: String] = ProcessInfo.processInfo.environment,
    home: URL = FileManager.default.homeDirectoryForCurrentUser
) -> URL {
    if let custom = env["CODEX_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
        let expanded = (custom as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true).appendingPathComponent("sessions", isDirectory: true)
    }
    return home.appendingPathComponent(".codex/sessions", isDirectory: true)
}

/// Caches decoded Antigravity and Codex transcript entries by `(path, size, mtime)`
/// so 60-second `MetricsService` polls only re-read files that actually changed.
final class FallbackTranscriptCache {
    private struct CachedFile {
        var size: UInt64
        var modified: Date
        var entries: [TranscriptEntry]
    }

    private var files: [String: CachedFile] = [:]

    func entries(
        antigravityBrain: URL = antigravityBrainDirectory(),
        codexSessions: URL = codexSessionsDirectory(),
        modifiedSince cutoff: Date
    ) -> [TranscriptEntry] {
        let fm = FileManager.default
        var live = Set<String>()
        var out: [TranscriptEntry] = []
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]

        // 1. Antigravity: ~/.gemini/antigravity-cli/brain/<conv-id>/.system_generated/logs/transcript.jsonl
        // Direct lookup per conversation folder avoids `.skipsHiddenFiles` skipping `.system_generated`.
        if let convDirs = try? fm.contentsOfDirectory(at: antigravityBrain, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for convDir in convDirs {
                let transcript = convDir.appendingPathComponent(".system_generated/logs/transcript.jsonl")
                guard let values = try? transcript.resourceValues(forKeys: keys),
                      let modified = values.contentModificationDate,
                      modified >= cutoff else { continue }
                let size = UInt64(values.fileSize ?? 0)
                let path = transcript.path
                live.insert(path)
                if let cached = files[path], cached.size == size, cached.modified == modified {
                    out.append(contentsOf: cached.entries)
                } else if let data = try? Data(contentsOf: transcript) {
                    let parsed = parseAntigravityTranscript(data, conversationId: convDir.lastPathComponent)
                    files[path] = CachedFile(size: size, modified: modified, entries: parsed)
                    out.append(contentsOf: parsed)
                }
            }
        }

        // 2. Codex: ~/.codex/sessions/**/rollout-*.jsonl
        if let enumerator = fm.enumerator(at: codexSessions, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator where url.pathExtension == "jsonl" && url.lastPathComponent.hasPrefix("rollout-") {
                guard let values = try? url.resourceValues(forKeys: keys),
                      let modified = values.contentModificationDate,
                      modified >= cutoff else { continue }
                let size = UInt64(values.fileSize ?? 0)
                let path = url.path
                live.insert(path)
                if let cached = files[path], cached.size == size, cached.modified == modified {
                    out.append(contentsOf: cached.entries)
                } else if let data = try? Data(contentsOf: url) {
                    let parsed = parseCodexRollout(data, sessionId: url.deletingPathExtension().lastPathComponent)
                    files[path] = CachedFile(size: size, modified: modified, entries: parsed)
                    out.append(contentsOf: parsed)
                }
            }
        }

        files = files.filter { live.contains($0.key) }
        return out
    }
}
