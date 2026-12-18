# Current Build State

Last updated: 2026-12-18 for v1.14.0 (terminal polish and ergonomics): live `user:profile` scope check verified on 2026-12-18 (`oauthScopeFallbackSince` unset after sign-out/sign-in on v1.13.0), opt-in menu-bar threshold tinting (`tintMenuBarByThreshold`), opt-in global shortcuts (`⌃⌥G` open menu, `⌃⌥P` cycle active provider via `GlobalHotkey.swift`), multi-provider statusline sidecar (`activeProvider`, `fallbackLabel`, `fallbackLine`, `Ø →Provider` collapse), standalone `--plain` mode in `claudeglance-statusline.sh` plus tmux/Starship/Codex `[tui]` copy snippets in Settings, and 7 new tests in `V114FeaturesTests.swift`. Developing on `develop` for local preview before PR to `main`.

## Phases (release lines)

- [x] v1.1 Sharper glance (v1.1.4)
- [x] v1.2 Foresight (v1.2.2)
- [x] v1.3 Memory (v1.3.4)
- [x] v1.4 Dashboard (v1.4.5), design in docs/plans/v1.4-dashboard.md
- [x] v1.5 Depth (v1.5.6)
- [x] v1.6 Reach (v1.6.5)
- [x] v1.7 Standalone sign-in and hardening (v1.7.0 to v1.7.7)
- [x] v1.8 Signed-out menu bar (v1.8.0, released 2026-10-15)
- [x] v1.8.1 Bug sweep (released 2026-11-06)
- [x] v1.8.2 Security hardening (released 2026-11-07): least-privilege scope, DMG provenance
- [x] v1.8.3 Review fixes (released 2026-11-07): session-generation guards, token error text, reset parsing, context window
- [x] v1.8.4 Signed and notarized [6] (released 2026-11-10), plan in docs/plans/v1.8.4-notarize.md
- [x] v1.9.0 Sparkle auto-update [13] (released 2026-11-11, PR #37), plan in docs/plans/v1.9-sparkle.md (D-010, D-011)
- [x] v1.9.1 Copy usage to clipboard [31] (released 2026-11-11, PR #42): menu item,
  `usageClipboardText` in CopyUsage.swift, 3 tests
- [x] v1.10.0 Fallback providers (Gemini and Codex, D-014): `UsageProvider.swift`,
  `GeminiUsageService.swift`, `CodexUsageService.swift`, Secondary/Third Settings pickers,
  dynamic pill switcher, provider-aware notifications and Copy usage, 39 new tests
- [x] v1.11.0 Fallback depth: `FallbackHistoryStore`, Dashboard Usage provider switcher,
  fallback menu sparklines and deep-links, capped-Claude reset tooltip,
  `CustomScriptUsageService`, local Antigravity/Codex activity and streak scanning
  (`FallbackActivity.swift`), 11 new tests
- [x] v1.12.0 Multi-account Claude [24]: `OAuthLoginService.secondary` with isolated Keychain
  item `ClaudeGlance-credentials-secondary`, `SecondaryClaudeUsageService`,
  `ProviderID.claudeSecondary`, user-editable label, Settings sign-in UI, Usage credits row,
  Dashboard headroom comparison (`100 - max(5h, 7d)`), 10 new tests
- [x] v1.13.0 Hardening: multi-monitor window placement and off-screen rescue
  (`WindowPlacement.swift`), display/wake/timezone/midnight observers, DST duplicate-day
  streak fix (`Activity.swift`), parameterized calendar metrics/tool aggregation, Keychain-free
  XCTest guard and Swift 6 warning cleanup in `OAuthLoginService.swift`, OAuth scope tooltip,
  12 new tests in `HardeningTests.swift`
- [ ] v1.14.0 Terminal polish and ergonomics (in progress on `develop`): live `user:profile`
  scope verification recorded, opt-in menu-bar threshold tinting, opt-in global shortcuts
  (`GlobalHotkey.swift`), multi-provider statusline sidecar and standalone `--plain` script with
  tmux/Starship/Codex snippets, 7 new tests in `V114FeaturesTests.swift`
- [ ] Exploratory: real prepaid balance [23], WidgetKit [25] (parked, D-012). Not started, demand unvalidated.

## What is true now

- Shipped version: 1.9.0 (tag v1.9.0 on 0ee0a46, release run 42930175433, 3m18s including
  notarization). Assets: DMG, zip, appcast.xml. Checked after release: the live
  `releases/latest/download/appcast.xml` serves 1.9.0; the downloaded DMG matches the feed's
  EdDSA signature and length (3057421); `spctl` says "Notarized Developer ID";
  `gh attestation verify` exits 0; the tap cask is 1.9.0 with `auto_updates true` and no caveats.
  Live on n0 (2026-11-11): `brew upgrade --cask --greedy claudeglance` took 1.8.4 to 1.9.0 with
  no Keychain prompt; Settings "Check now" reads the live feed and says up to date.
- Sparkle (1.9.0): Sparkle 2.10.1 by SPM, exact version. Feed
  `releases/latest/download/appcast.xml`, a one-item appcast that release.yml writes with
  `scripts/make-appcast.sh` and signs with sign_update (feed and DMG both EdDSA signed; the
  app sets SURequireSignedFeed and SUVerifyUpdateBeforeExtraction). The release fails if
  SPARKLE_ED_PRIVATE_KEY is missing or its public half (`scripts/sparkle-public-key.swift`)
  differs from the app's SUPublicEDKey `GYUVGOpOPMhboEaFgjIXDbE8SJY8mcvWBlpOhqzLIYg=`.
  Key generated on n0 2026-11-10: login Keychain account `claudeglance` and
  ~/.config/claudeglance-signing/sparkle_ed25519.key; `set-sparkle-secret.sh` there sets the
  secret. `UpdatePolicy` keeps the updater off in /nix/store and for builds not signed by team
  Q4PR8D5TG8 (dev-install, Xcode, ad-hoc fallback). CFBundleVersion now equals
  MARKETING_VERSION (it was empty). Cask gets `auto_updates true` on signed releases.
  Checked on n0: `just check` passes; a local Developer ID archive and export (temp keychain)
  signs every Sparkle component (framework, Autoupdate, Updater.app, both XPC services) with
  the team ID, hardened runtime and timestamp; `codesign --verify --deep --strict` passes;
  the designated requirement is bundle id plus team, so Sparkle updates keep Keychain access.
  An appcast dry run (fake DMG) signs and verifies. Not yet checked: notarization of the
  Sparkle-bearing build and a real Sparkle update (first live run is the v1.9.0 tag, then 1.9.1).

- Shipped version: 1.8.4 (tag v1.8.4 on 4f36d53, released 2026-11-10, release run
  42840745465). First Developer ID signed and notarized release: app and DMG both stapled;
  `spctl` on the downloaded DMG says "Notarized Developer ID", Workshop 144 LLC (Q4PR8D5TG8);
  `gh attestation verify` passes. DMG sha256 228913f8...; flake.nix pins 1.8.4 (this PR).
  The tap job was cancelled (no macOS runner within 15 minutes) and re-run; see Next for
  the cask check. The first notarization took about 35 minutes (new team, in-depth review).
  This Mac was upgraded with `brew upgrade --cask claudeglance` (1.8.1 to 1.8.3); the new build
  raised the usual post-update Keychain "allow access" prompt, which needs the operator's
  login password (see Next).
- CI minutes (2026-11-07): ci.yml skips docs-only changes (`**.md`, `docs/**`). Pushes use
  `paths-ignore`; PRs keep triggering so the STATE.md guard always runs, and a `changes` job
  lets the required macOS checks (Unit tests, Nix flake build) skip, failing closed if it errors.
  Repo is public, so hosted macOS/Linux minutes cost nothing; it stays off self-hosted runners.
- flake.lock (review L4): nixpkgs is locked to one commit of `nixpkgs-26.05-darwin` (moved off
  nixpkgs-unstable, which dropped x86_64-darwin; 26.05 is the last release with it).
  `scripts/check-flake-lock.sh` (CI Unit tests job and `just lint`) fails if the lock is
  missing, not on a 40-char rev with a narHash, or tracks a different branch than flake.nix.
  CI builds with `nix build --no-update-lock-file`. `scripts/update-flake.sh <version>` also
  refreshes the lock (nix if installed, else the digest-pinned nixos/nix:2.28.3 container via
  colima); `--lock-only` refreshes just the lock. Dependabot has no flake support we rely on,
  so the lock moves once per release by hand. Both darwin systems evaluate against the lock
  (checked in the container); the real darwin build is the CI "Nix flake build" job.
- v1.8.1 bug sweep (2026-11-06): token refresh is single-flight (SingleFlight) and a
  rejected refresh signs out only if the stored pair isn't newer; usage fetches run one at
  a time (FetchGate); weekly alerts re-arm after the reset; ResetTracker keeps the 5h
  boundary across null `resets_at`; statusline sidecar never shows placeholder or stale
  numbers as live and the script marks "(stale)"; failed incidents fetch keeps the last
  uptime; backups keep milliseconds and history merges per second; Opus 4/4.1 priced
  $15/$75; tool calls de-duplicated by tool_use id; TranscriptCache reads only appended
  transcript bytes and the context scan runs only while shown; symlinked settings.json
  kept; archive saves ordered; loopback sign-in reserves [::1] on its port and a replaced
  listener no longer hangs. OAuthLoginService has a `CredentialStore` seam for tests.
  Review follow-ups on PR #25: a 429 drops the coalesced fetch (backoff timer retries);
  history merge treats samples under 1s apart as one; a sign-out generation drops a
  refresh that finished after sign-out; TranscriptCache rereads a file whose byte before
  the cached offset changed; context row refreshes when it turns back on; statusline
  stale check uses /usr/bin/stat and digit-checks mtime. Still untested: a real browser
  sign-in with the [::1] reservation (Safari and Chrome) on a dev install; if it fails,
  revert 58dfb8e alone.
- Tests (2026-11-06 coverage pass): 310 tests. App line coverage 32.45% to 35.46%; excluding
  the AppKit/SwiftUI files (AppDelegate, SettingsView, DashboardView, main) 66.96% to 73.41%.
  Under XCTest (Debug builds only), HistoryStorage reads and writes a per-run temp folder
  (`HistoryStorage.testSandbox`, PID plus UUID, removed by a test observer when the bundle
  finishes), never ~/Library/Application Support/ClaudeGlance or ~/.claudeglance, so tests of
  the shared stores and the restore path cannot touch real history. StatusLineExporter.fileURL
  is built on `HistoryStorage.primaryDirectory`, so status.json follows the same rule.
  StatusService exposes awaitable `refreshStatus()` / `refreshIncidents()`;
  `StatusLineSetup.installScript(to:bundle:)` takes a destination. Still untested: UsageService
  `fetchUsage` end to end (needs a token seam on OAuthLoginService.shared), SettingsManager
  (writes the host app's real UserDefaults domain), MetricsService / ContextWindowService
  refresh (read real ~/.claude/projects), and the UI files.
- Sign-in scope (1.8.2, security L1): requests `user:profile` only (was `org:create_api_key
  user:profile user:inference`). Evidence it works: Claude Code's own `setup-token` asks this
  client for a single scope, and its strings name `user:profile` as the profile-endpoint scope.
  Fallback: a 403 from /api/oauth/usage whose body names a scope sets UserDefaults
  `oauthScopeFallback`, signs out and asks for one more sign-in, which then requests
  `user:profile user:inference`. Never org:create_api_key (unit-tested). Not yet verified by a
  real browser sign-in (an agent may not grant OAuth consent unasked): first sign-in after
  updating to 1.8.2 is the live check. Existing sessions keep their old broad-scope tokens
  until the user signs out and in (no forced re-login, documented as accepted Low).
- Session generation (1.8.3, review L1): every Keychain and cache write on the token slow path
  (`loadOrRefresh`) runs under `cacheLock` and checks the generation captured at entry
  (`persistIfCurrent`, `cacheIfCurrent`, `commitRefreshed`, `endRejectedSession`); a sign-in
  commits through `startSession` (bump, save, cache in one critical section). Tests park a
  `CredentialStore` call and race signOut / sign-in against it (SessionGenerationRaceTests).
- Background state (1.8.3, review L2): polls and refreshes change `state` through
  `backgroundAuthTransition`, which never leaves `.awaitingBrowser` or `.awaitingCode`.
- Token errors (1.8.3, review L6): `oauthTokenHTTPError` keeps only "HTTP <code>" in the
  description (body only under DEBUG); `signInFailureMessage` and `usageErrorMessage` give
  OAuthToken errors their own short text; a token 429 backs off by Retry-After like a usage 429.
- Reset times (1.8.3, review L7): `parseResetTimestamp` accepts `resets_at` with or without
  fractional seconds (Python isoformat drops a zero fraction).
- Context window (1.8.3, review L8): `contextWindowLimit` is version-aware. 1M for Opus 4.6+,
  Sonnet 4.6+ (`sonnet4MinorVersion`), Fable and ids ending "[1m]"; 200K for Opus 4/4.1/4.5,
  Sonnet 4/4.5, Haiku, Claude 3 and anything unrecognised (never overstate headroom).
- Sign-in: own OAuth 2.0 PKCE browser flow with a loopback listener bound to the
  request state (v1.7.4, PR #1 / #5). Tokens live in the app's own Keychain item
  `ClaudeGlance-credentials`, re-created under the running build at each launch (v1.7.6, PR #11).
  Signed out, the menu bar shows a locked ring and "Sign in" (v1.8.0, PR #16).
- Builds have the hardened runtime; CI and release fail without it
  (`scripts/check-hardened-runtime.sh`, v1.7.5, PR #9). CI builds are ad-hoc signed; releases
  are Developer ID signed and notarized since 1.8.4.
- Release provenance (security L2): release.yml attests ClaudeGlance.dmg with
  actions/attest-build-provenance (SHA-pinned v4.2.2; job has id-token and attestations write).
  README documents `gh attestation verify ClaudeGlance.dmg -R workshop144/claudeglance`.
  `scripts/check-workflows.sh` (CI Unit tests job and `just lint`) fails on any `uses:` not
  pinned to a 40-char SHA, or if the attestation step or its permissions go missing.
- Release workflow publishes the DMG and updates the Homebrew tap with a tap-scoped
  deploy key (PR #8), Developer ID signed and notarized (secrets set 2026-11-10).
- Release gate (2026-11-10, review L5, D-013): release.yml's first job `main-gate` (Linux)
  fails unless `git merge-base --is-ancestor "$GITHUB_SHA" origin/main`; `release` and
  `homebrew-tap` both need it and run in the `release` GitHub environment, whose deployment
  policy allows only `v*` tags (created by gh api). Tag ruleset `release-tags-admin-only`
  (id 26997972) blocks creating `v*` tags for everyone but the admin role (the operator's
  `git push origin vX.Y.Z` still works); `protect-release-tags` (24057474) still blocks
  deleting or moving them, no bypass. `scripts/check-workflows.sh` fails if the ancestor
  check, either `needs`, or either `environment: release` goes missing. Not yet exercised by
  a real tag: the next release is the live check (expect a "Tagged commit is on main" job
  and a `release` deployment). Undo: drop `main-gate`, `environment:` and the guard lines;
  `gh api -X DELETE repos/workshop144/claudeglance/rulesets/26997972`.
- CI (`.github/workflows/ci.yml`): unit tests, hardened Release build, `nix build` of the
  flake, and (from this change) the STATE.md guard on PRs.
- CI and release run on the `macos-26` runner (Xcode 26.6 default) since 2026-11-06; they were
  on `macos-15` (Xcode 16). Swift language mode stays 5.9 (Swift 6 strict concurrency not adopted).
  release.yml has run on macos-26 since 1.8.4. make-dmg.sh bounds
  the Finder osascript with a watchdog (OSA_TIMEOUT, default 120s) and the Build DMG step has
  timeout-minutes: 15, so an Apple Events hang falls back to an unstyled DMG. If the tagged
  release fails on macos-26, set runs-on back to macos-15 and re-tag (it fails before publishing).
- Dependabot: weekly, grouped minor+patch and majors per ecosystem with a 3 day cooldown;
  n0's hourly merger squash-merges green PRs (ADR-089 in workshop144/sublevel, PRs #18 to #20).
- Local history persists in the app's own stores (daily-activity.json and utilization
  history), so streaks survive Claude Code's 30 day transcript cleanup (v1.7.2).
- No open issues or PRs on workshop144/claudeglance as of 2026-11-06. `gh` without `-R`
  lists the upstream fork's issues instead (see LESSONS.md).
- Branch `develop` was deleted 2026-11-11 (D-013; last commit 51a1a52, whose only real
  change, the workshop144 URLs, is on main). All work lands by PR to main.

Verified 2026-11-06 on this Mac, `just verify-release` on fix/bugs-2026-11-06:

```
Executed 282 tests, with 0 failures (0 unexpected)
** TEST SUCCEEDED **
build/dd/Build/Products/Release/ClaudeGlance.app: flags=0x10002(adhoc,runtime)
release 1.8.1: check passed, CHANGELOG entry present
```

Not verified by hand: a real browser sign-in against claude.ai after the loopback change
(tests cover `localhost` reaching the listener via the ::1 fallback). Try one sign-in
with `scripts/dev-install.sh` before or right after tagging.

`just verify-flake`: `flake pinned to 1.8.0`.

## Security

Grade: **A** (2026-11-07 rubric: no open Medium or higher; every open Low below is documented
with a reason). Not A+: the accepted and blocked Lows below stay open.

Round r2 (2026-11-07 review), all fixed:
- L1 (Low) sign-out/sign-in race on the token slow path: fixed, PR #30, v1.8.3.
- L2 (Info) signed-out poll wiped an in-flight sign-in state: fixed, PR #30, v1.8.3.
- L4 (Low) flake.nix had no flake.lock: fixed, PR #32.
- L6 (Info) raw token-endpoint bodies in the UI, no token 429 backoff: fixed, PR #30, v1.8.3.
- L7 (Info) whole-second `resets_at` parsed to nil: fixed, PR #31, v1.8.3.
- L8 (Info) context window overstated for older Opus/Sonnet: fixed, PR #31, v1.8.3.

Max-effort code review (2026-11-07, claudeglance-code-review-max.md) L1 to L9: L1, L2, L4,
L6, L7, L8 are the r2 items above; L5 is r2 L5 below. Closed 2026-11-10:
- L3 (Low) sticky, loosely triggered scope fallback: fixed. A scope refusal now needs a 403
  whose body says `insufficient_scope`, or `permission_error` plus "scope"; the fallback is a
  date (`oauthScopeFallbackSince`), active for 30 days, after which sign-ins ask for
  `user:profile` alone again. The old Bool `oauthScopeFallback` migrates to a date on first
  read and is removed. Tests: testScopeFallbackExpires, testScopeFallbackRecordsAndClearsInDefaults,
  testLegacyScopeFallbackFlagMigratesToAnExpiringDate, testMissingScopeRejectionDetection.
  Not done: a Settings "reset sign-in permissions" control (the expiry does the same job).
- L9 (Low) statusline command not shell-quoted, snippet not JSON-escaped: fixed.
  `StatusLineSetup.command` is the single-quoted path (`'` as `'\''`); `snippet` is built with
  JSONSerialization. Tests: testStatusLineCommandIsShellQuoted (runs /bin/sh on a path with a
  space, quote, `$` and `"`), testStatusLineSnippetEscapesJSON. Users who wired the statusline
  before keep the bare path until they press "Wire into settings.json" again (harmless unless
  their home path has a space).
- r2 L5 / code-review L5 (Low) any `v*` tag on any branch shipped a signed, notarized Sparkle
  update: fixed (see "Release gate" above). Evidence: `scripts/check-workflows.sh` passes and
  fails when `environment: release` is changed (mutation run); `git merge-base --is-ancestor`
  exits 1 for a commit off main and 0 for main; `gh api .../environments/release/deployment-branch-policies`
  lists `v*` (tag); ruleset 26997972 has rule `creation` with RepositoryRole admin bypass.
  `just check` 2026-11-10: 337 tests, 0 failures; hardened runtime check passes.

Sparkle update path read (1.9.0/1.9.1, 2026-11-10), no new Medium or higher:
- Good: feed is https on github.com (`releases/latest/download/appcast.xml`); the app sets
  SURequireSignedFeed and SUVerifyUpdateBeforeExtraction, so the feed and the DMG are both
  EdDSA checked before anything is unpacked; Sparkle 2.10.1 is pinned exactly (Package.resolved
  revision ab7d712); release.yml pins the sign_update tarball by sha256, refuses a
  SPARKLE_ED_PRIVATE_KEY whose public half differs from SUPublicEDKey, verifies both signatures
  after signing, and checks tag == CFBundleShortVersionString == CFBundleVersion. Sparkle also
  checks the update's Developer ID code signature against the running app, so a leaked EdDSA
  key alone cannot ship an update (the Developer ID cert is needed too). Sparkle never installs
  a lower version, so marking an old release "latest" cannot downgrade users. The key is
  passed by stdin, never written to disk in CI. Updater off in /nix/store and for builds not
  signed by Q4PR8D5TG8. On n0 the key file is mode 0600 in a 0700 folder.
- S1 (Low, operator ask): the Apple, Sparkle and tap secrets are repo secrets, so a workflow on
  any branch (needs a write credential that can push a workflow) could read them. Now that the
  `release` environment exists, move them there: re-run `set-secrets.sh`, `set-sparkle-secret.sh`
  and the tap key setup with `gh secret set --env release`, then delete the repo-level copies.
  An agent did not move them (it would mean handling the private keys). Until then the
  main-gate and the tag creation rule cover the tag path.
- S2 (Info, carried r2 I7): `id-token: write` covers the whole release job, including the
  SHA-pinned softprops release action. It cannot change the attested DMG digest.

Round r1 findings: L1 fixed (PR #27, v1.8.2), L2 fixed (PR #28, v1.8.2), L3 fixed (GitHub
ruleset change, no repo diff).

- L3 (2026-11-07): ruleset `protect-main` (id 24057473) now also has a `pull_request` rule
  (0 approvals, so autonomous squash-merges still work) and `required_status_checks`
  "Unit tests" and "Nix flake build" (GitHub Actions app, not strict), with no bypass actors.
  `gh api repos/workshop144/claudeglance/rules/branches/main` lists all four rules. n0's dependabot-merge.py merges with
  `gh pr merge --squash` after green checks, which the rule allows (dry run 2026-11-07: exit 0).
  To undo: `gh api -X PUT repos/workshop144/claudeglance/rulesets/24057473` with only the
  deletion and non_fast_forward rules.

Open Lows (documented, count toward A):
- Accepted: sessions signed in before 1.8.2 keep their broad-scope tokens
  (`org:create_api_key user:profile user:inference`) until the user signs out and back in.
  No forced re-login on upgrade: it would sign every user out for a risk that needs a
  prior token theft. The CHANGELOG tells users to re-sign-in to narrow their token.
- Done (2026-12-18): live browser sign-out and sign-in on v1.13.0 succeeded with minimal
  `user:profile` scope only (`oauthScopeFallbackSince` remained unset in UserDefaults, zero
  fallback triggered).
- Done (was blocked on money): DMG not notarized. Signed and notarized since 1.8.4
  (2026-11-10, `spctl`: "Notarized Developer ID").
- Accepted: `pull_request` rule needs 0 approvals (single maintainer; autonomous merges).
  Required CI checks are the enforced gate.

Informational: the sign-in reuses Claude Code's public OAuth client (SECURITY.md). Defense in
depth already in place: least-privilege scope, SHA-pinned actions plus check-workflows.sh,
locked flake inputs plus check-flake-lock.sh, DMG provenance attestation, hardened runtime
check in CI, Keychain item re-created per build, PKCE plus loopback state binding.

## Open / BLOCKED

- Signing (done 2026-11-10): Developer ID Application certificate for team Q4PR8D5TG8,
  expires 2027-12-08; renew before then or releases fall back to failing the Gatekeeper check.
  Key, cert, .p12, the `claudeglance-ci` team API key (.p8, Developer role) and `set-secrets.sh`
  live in ~/.config/claudeglance-signing on n0, not in the repo; the operator should keep a
  backup. Repo secrets: `APPLE_CERTIFICATE_1`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_TEAM_ID`,
  `APPLE_API_KEY`, `APPLE_API_KEY_ID`, `APPLE_API_ISSUER`. The certificate is shared by every
  app the team ships; each repo should get its own `<repo>-ci` API key.
- SPARKLE_ED_PRIVATE_KEY set 2026-11-11; sparkle_ed25519.key backed up to the LastPass note
  "Workshop144 secrets" (operator confirmed). Losing the key strands every installed copy.
- Mac App Store (reviewed 2026-11-08, not started): not viable as built. Blockers are the
  App Sandbox (off; ~/.claude reads and settings.json writes need folder grants), the reused
  Claude Code OAuth client id, and the "Claude" name (guideline 5.2). Needs Anthropic's
  answer on the last two before any code. Also missing for MAS: PrivacyInfo.xcprivacy,
  LSApplicationCategoryType, ITSAppUsesNonExemptEncryption.
- Swift 6 concurrency note (`ImplicitStrongCapture` in `OAuthLoginService.swift`) resolved in v1.13.0.

## Next

Sparkle [13] is done and live-checked (2026-11-11, n0): 1.9.0 offered 1.9.1 from Settings
"Check now", installed it, relaunched, raised no Keychain prompt, and usage and Copy usage
work. Each release now reaches DMG and cask installs by itself.

1. Widgets [25] parked (D-012): the operator would not use one over the menu bar. If a user
   asks for widgets, start from this spike result. Spike (2026-11-11, on n0, removed after,
   throwaway project outside the repo): a Developer ID signed, hardened, sandboxed widget
   extension with App Group `Q4PR8D5TG8.io.github.broots144.WidgetSpike` and no provisioning
   profile archives, exports (developer-id, manual), registers with pluginkit, renders on the
   desktop, reads a file the unsandboxed host app wrote to the group container and writes one
   back. No "access data from other apps" prompt, no sandbox denials. So v1.10 needs no
   profiles and no new secrets. Not checked: notarization of an app carrying the widget (the
   release Gatekeeper step fails closed). Spike bundle ids
   io.github.broots144.WidgetSpike(.Widget) are throwaway; never reuse them.

2. Live `user:profile` scope check is done (verified 2026-12-18 on v1.13.0).
3. Hardening tests (timezone/DST, multi-monitor placement) landed in v1.13.0 (`HardeningTests.swift`). Next track after v1.14.0: separate sandboxed Mac App Store build flavor.
