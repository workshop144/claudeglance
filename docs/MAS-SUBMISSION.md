# Mac App Store Submission Guide (`ClaudeGlanceMAS`)

This guide walks through archiving, uploading, and submitting the sandboxed Mac App Store build flavor (**Glance for Claude**, target `ClaudeGlanceMAS`, bundle ID `io.github.broots144.GlanceForClaude`) while keeping the direct-download Homebrew/Sparkle flagship (`ClaudeGlance`) completely untouched.

## What `ClaudeGlanceMAS` Changes for App Review Compliance

- **App Sandbox enabled** (`Resources/ClaudeGlanceMAS.entitlements`): `com.apple.security.app-sandbox = true`, `network.client`, `network.server` (localhost PKCE loopback only), `files.user-selected.read-write`, and `files.bookmarks.app-scope`.
- **Zero Sparkle** (Guideline 2.4.5(iv)): `Sparkle.framework` is not linked or embedded; `UpdatePolicy.appStore` reports "Updates are managed by the Mac App Store."
- **Apple Privacy Manifest bundled** (`Resources/PrivacyInfo.xcprivacy`): declares zero tracking, zero collected data, and required-reason APIs (`UserDefaults` `CA92.1`, `FileTimestamp` `C617.1`).
- **Required Info.plist keys** (`Resources/Info-MAS.plist`): `LSApplicationCategoryType = public.app-category.developer-tools`, `ITSAppUsesNonExemptEncryption = false`.
- **Optional security-scoped folder bookmark** (`Sources/SandboxFolderAccess.swift`): cloud quota works out of the box with zero filesystem access; users can optionally grant read-only access to `~/.claude` via `NSOpenPanel` for local Claude Code activity, streaks, cost, and context-window tabs.
- **No unsandboxed CLI subprocesses**: local `agy`, `codex`, custom executable fallbacks, and `~/.claude/settings.json` statusline editing are compiled out (`#if MAC_APP_STORE`); multi-account Claude works natively over HTTPS OAuth.
- **Guideline 5.2.2 naming**: Display name is **Glance for Claude** (instead of leading with "Claude...") to reduce trademark auto-rejection risk.

---

## Step 1: Create the App Record in App Store Connect

1. Open [App Store Connect](https://appstoreconnect.apple.com) -> **Apps** -> **+** -> **New App**.
2. Fill in:
   - **Platform:** macOS
   - **Name:** `Glance for Claude` (if taken, try `Glance for Claude Usage` or `Usage Glance for Claude`)
   - **Primary Language:** English (U.S.)
   - **Bundle ID:** `io.github.broots144.GlanceForClaude` (if not listed yet, click **Register a new bundle ID** in Developer Portal -> App IDs -> macOS -> Explicit ID `io.github.broots144.GlanceForClaude` — no extra capabilities needed)
   - **SKU:** `claudeglance-mas-macos`
   - **User Access:** Full Access
3. Under **App Information**:
   - **Subtitle:** `Menu bar quota & limits monitor` (<= 30 chars)
   - **Primary Category:** `Developer Tools`
   - **Secondary Category:** `Productivity`
4. Under **App Privacy**:
   - **Privacy Policy URL:** `https://github.com/workshop144/claudeglance/blob/main/docs/PRIVACY.md`
   - Click **Get Started** -> **No, we do not collect data from this app** -> **Save** -> **Publish**.
5. Under **Pricing and Availability**:
   - Select **Free** (USD 0.00), all territories.

---

## Step 2: Archive & Upload from Xcode (Automatic Signing)

1. Run `just gen` and open `ClaudeGlance.xcodeproj` in Xcode:
   ```bash
   just gen && open ClaudeGlance.xcodeproj
   ```
2. Select the **ClaudeGlanceMAS** scheme and destination **Any Mac (Apple Silicon, Intel)**.
3. Confirm **Signing & Capabilities** on the `ClaudeGlanceMAS` target:
   - **Automatically manage signing:** checked
   - **Team:** Workshop 144 LLC (`Q4PR8D5TG8`)
   - Xcode automatically creates and installs your **Apple Distribution** certificate and Mac App Store provisioning profile.
4. Click **Product -> Archive**.
5. In the **Organizer** window, select the archive -> **Distribute App** -> **App Store Connect** -> **Upload**.
6. Wait ~5–15 minutes for App Store Connect to finish processing the build (you'll get an email when it appears under **TestFlight** / **Build**).

*(Tip: Before uploading, you can locally verify the sandboxed Release build compiles cleanly via `just build-mas`.)*

---

## Step 3: Screenshots & Store Listing

macOS App Store requires at least 1 screenshot at **1280x800**, **1440x900**, **2560x1600**, or **2880x1800** (16:10 aspect ratio):

1. Capture clean 2560x1600 (or 1440x900) screenshots showing:
   - The menu bar + open dropdown menu (showing 5h/7d gauges, reset countdown, service health)
   - The Dashboard **Usage** tab (history line chart + multi-account Headroom comparison)
   - The Settings window (clean toggles + optional folder access)
2. **Support URL:** `https://github.com/workshop144/claudeglance/issues`
3. **Marketing URL (optional):** `https://github.com/workshop144/claudeglance`
4. **Description** (suggested copy — clearly positioned as an independent utility):
   > Glance for Claude is a lightweight, privacy-first macOS menu bar utility that lets you monitor your Claude.ai subscription usage (5-hour session, 7-day weekly, Sonnet, and reset countdowns) at a glance without keeping a browser tab open.
   >
   > Features:
   > - Real-time 5-hour session, 7-day weekly, and Sonnet utilization in your menu bar
   > - Optional dual-ring gauge with pace marker, remaining-headroom mode, and threshold tinting
   > - Burn rate & run-out ETA, usage-credits status, and live Claude service health
   > - Multi-account support with a ranked Dashboard headroom comparison (100 - max(5h, 7d))
   > - Utilization history charts (7d / 30d / 90d / All) and reset notifications
   > - Optional read-only local Claude Code log stats (tokens, streaks, cost breakdown, context window) via macOS folder picker
   > - 100% local and private: zero analytics, zero telemetry, zero third-party servers. OAuth tokens are stored exclusively in your local macOS Keychain.
   >
   > Glance for Claude is an independent companion utility and is not affiliated with, sponsored by, or endorsed by Anthropic, PBC.

---

## Step 4: App Review Notes (Copy-Paste to Maximize First-Pass Approval)

Paste the following into **App Review Information -> Notes**:

```text
1. Menu-Bar-Only App (LSUIElement = true):
Glance for Claude lives in the macOS menu bar (top right) and does not appear in the Dock. On first launch while signed out, the Settings window opens automatically so the user can sign in right away. You can also click the menu bar icon ("Sign in") at any time to open the menu, Settings, or Dashboard.

2. Why com.apple.security.network.server is requested:
During OAuth 2.0 PKCE browser sign-in, the app starts a short-lived local HTTP loopback listener bound exclusively to 127.0.0.1 / [::1] on an ephemeral port to receive the OAuth redirect callback (matching standard native OAuth RFC 8252). The listener verifies the cryptographic state token, immediately closes after receiving the callback (or when cancelled), and never accepts remote network connections. A manual code-paste fallback is also available.

3. Optional Local Folder Access:
Cloud usage tracking works immediately after signing in without any file access. Optionally, users who run Claude Code can click "Grant access to ~/.claude..." in Settings to authorize read-only access to their local transcript folder via NSOpenPanel (persisted via an app-scoped security bookmark) to compute local token/streak/cost charts entirely on-device.

4. Independent Utility Disclaimer:
Glance for Claude is an independent third-party companion utility for Claude.ai subscribers and is not affiliated with or endorsed by Anthropic, PBC. All API traffic goes directly from the user's Mac to Anthropic over HTTPS; we operate no servers and collect no user data.
```

> **Note on Demo Account (Guideline 2.1):** Because Claude.ai requires a paid Claude subscription (Pro/Max) to return non-empty quota data and uses browser OAuth, if App Review asks for a demo account, either provide a dedicated test Claude account or reply in Resolution Center with a short screen recording demonstrating the full sign-in, menu bar, multi-account, and Dashboard flow (Apple routinely accepts a screen recording for third-party developer tools tied to external paid accounts).
