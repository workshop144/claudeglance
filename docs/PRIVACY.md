# Privacy Policy — Glance for Claude (ClaudeGlance)

*Last updated: December 18, 2026*

Workshop 144 LLC built **Glance for Claude** (also distributed directly as **ClaudeGlance**) as a local-first macOS menu-bar utility.

## Data Collection

**We do not collect, transmit, sell, or share any personal data.**

- There is no analytics SDK, telemetry, crash reporting server, advertising framework, or third-party tracking of any kind.
- The app contains no backend owned or operated by Workshop 144 LLC.

## Credentials and Network Requests

When you sign in to your Claude account:

- Authentication uses OAuth 2.0 with PKCE directly between your Mac and Anthropic (`claude.ai` and `console.anthropic.com`).
- Your OAuth access and refresh tokens are stored exclusively in your Mac's local **macOS Keychain** (`ClaudeGlance-credentials`, and `ClaudeGlance-credentials-secondary` if you add a second Claude account).
- Tokens are sent **only** over HTTPS to Anthropic's official OAuth token and usage endpoints (`api.anthropic.com/api/oauth/usage` and `console.anthropic.com/v1/oauth/token`).
- The app also reads public operational status JSON from `status.claude.com`.

## Local Files

- Usage history charts and preferences are stored locally on your Mac inside the app's container (`Application Support/ClaudeGlance`).
- On the Mac App Store edition, reading local Claude Code logs (`~/.claude/projects`) is **strictly optional** and only occurs if you explicitly grant read-only folder access through macOS's standard folder picker. All token counts, streaks, and cost estimates are computed locally on your Mac and never leave your device.

## Contact

For privacy questions or support, please open an issue at:
https://github.com/workshop144/claudeglance/issues
