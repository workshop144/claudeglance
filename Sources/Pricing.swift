import Foundation

// MARK: - Model pricing (for computing $ cost from local Claude Code logs)

/// Per-1M-token USD rates for a model.
struct ModelRate: Equatable {
    let input: Double
    let output: Double
}

/// Per-1M-token pricing for a model name as it appears in the Claude Code logs.
/// Matched by substring so it tolerates the dated/suffixed ids in the jsonl
/// (e.g. "claude-opus-4-8", "claude-3-5-haiku-20241022"). Rates verified against
/// the claude-api reference (June 2026); order matters — current/more-specific
/// ids are checked before the legacy fallbacks.
func modelRate(for model: String) -> ModelRate {
    let m = model.lowercased()
    if m.contains("fable")                            { return ModelRate(input: 10, output: 50) }
    if m.contains("opus-4") || m.contains("opus4") {
        // Opus 4 and 4.1 kept the Opus 3 price; 4.5 and later are $5/$25.
        let minor = opus4MinorVersion(m) ?? 0
        return minor >= 5 ? ModelRate(input: 5, output: 25) : ModelRate(input: 15, output: 75)
    }
    if m.contains("opus")                             { return ModelRate(input: 15, output: 75) }   // Opus 3 (legacy)
    if m.contains("sonnet")                           { return ModelRate(input: 3, output: 15) }    // Sonnet 3.5–4.x
    if m.contains("haiku-4") || m.contains("haiku4")  { return ModelRate(input: 1, output: 5) }     // Haiku 4.5
    if m.contains("haiku")                            { return ModelRate(input: 0.8, output: 4) }   // Haiku 3.5 (legacy)
    // Fallback provider models (API-equivalent estimates for local activity/cost tracking).
    if m.contains("gemini") && m.contains("neon")     { return ModelRate(input: 2.5, output: 15) }
    if m.contains("gemini") && m.contains("carbon")   { return ModelRate(input: 1.5, output: 10) }
    if m.contains("gemini") && m.contains("hydrogen") { return ModelRate(input: 0.3, output: 2.5) }
    if m.contains("gemini")                           { return ModelRate(input: 1.25, output: 10) }
    if m.contains("codex") || m.contains("gpt-") || m.hasPrefix("o3") || m.hasPrefix("o4") {
        return ModelRate(input: 2.5, output: 10)
    }
    return ModelRate(input: 3, output: 15)                                                          // unknown → Sonnet-class
}

/// The minor version of an Opus 4 id: 8 for "claude-opus-4-8", 1 for
/// "claude-opus-4-1-20250805". Nil for plain Opus 4, including the dated
/// "claude-opus-4-20250514", whose next digits are a date, not a version. A minor
/// is one digit followed by "-" or the end of the id.
func opus4MinorVersion(_ model: String) -> Int? {
    let m = model.lowercased()
    guard let r = m.range(of: "opus-4-") ?? m.range(of: "opus4-") else { return nil }
    let rest = m[r.upperBound...]
    guard let first = rest.first, first.isASCII, let digit = first.wholeNumberValue else { return nil }
    let after = rest.dropFirst().first
    guard after == nil || after == "-" else { return nil }
    return digit
}

/// A short, human label for a raw model id from the logs — used to group the
/// Cost tab's per-model breakdown. Pulls the "4-8"-style minor out of current
/// Opus ids (e.g. "claude-opus-4-8-2026…" → "Opus 4.8") and otherwise falls back
/// to the model family. Pure and testable.
func displayModelName(for model: String) -> String {
    let m = model.lowercased()
    if m.contains("fable") { return "Fable 5" }
    if m.contains("opus") {
        if let minor = opus4MinorVersion(m) { return "Opus 4.\(minor)" }
        if m.contains("opus-4") || m.contains("opus4") { return "Opus 4" }
        return "Opus 3"
    }
    if m.contains("sonnet") { return "Sonnet" }
    if m.contains("haiku-4") || m.contains("haiku4") { return "Haiku 4.5" }
    if m.contains("haiku") { return "Haiku" }
    if m.contains("gemini") && m.contains("neon") { return "Gemini 4 Neon" }
    if m.contains("gemini") && m.contains("carbon") { return "Gemini 4 Carbon" }
    if m.contains("gemini") && m.contains("hydrogen") { return "Gemini 4 Hydrogen" }
    if m.contains("gemini") { return "Gemini" }
    if m.contains("codex") || m.contains("gpt-") || m.hasPrefix("o3") || m.hasPrefix("o4") { return "Codex" }
    return model.isEmpty ? "Unknown" : model
}

/// USD cost for one usage record. Cache-creation (write) tokens bill at 1.25× the
/// input rate and cache-read at 0.10× — Anthropic's standard cache multipliers.
/// This is the "API-equivalent" value: what the usage would cost at pay-as-you-go
/// rates (a flat subscription doesn't bill per token).
func tokenCostUSD(model: String, input: Int, output: Int, cacheCreation: Int, cacheRead: Int) -> Double {
    let rate = modelRate(for: model)
    let inPerToken = rate.input / 1_000_000
    let outPerToken = rate.output / 1_000_000
    return Double(input) * inPerToken
        + Double(output) * outPerToken
        + Double(cacheCreation) * inPerToken * 1.25
        + Double(cacheRead) * inPerToken * 0.10
}

/// What a usage record would have cost with **no** prompt caching — cache-read
/// and cache-creation tokens billed as ordinary input. The gap between this and
/// `tokenCostUSD` is what caching saved you.
func tokenCostUncachedUSD(model: String, input: Int, output: Int, cacheCreation: Int, cacheRead: Int) -> Double {
    let rate = modelRate(for: model)
    let inPerToken = rate.input / 1_000_000
    let outPerToken = rate.output / 1_000_000
    return Double(input + cacheCreation + cacheRead) * inPerToken + Double(output) * outPerToken
}

/// Projects a full month's spend from the month-to-date total: the daily average
/// so far (`monthCost / day-of-month`) extrapolated across every day in the month.
func monthlyProjection(monthCostUSD: Double, now: Date = Date(), calendar: Calendar = .current) -> Double {
    let day = calendar.component(.day, from: now)
    guard day > 0 else { return monthCostUSD }
    let daysInMonth = calendar.range(of: .day, in: .month, for: now)?.count ?? 30
    return (monthCostUSD / Double(day)) * Double(daysInMonth)
}
