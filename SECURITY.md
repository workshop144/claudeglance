# Security Policy

## Supported versions

ClaudeGlance is a small project; only the **latest release** receives security
fixes. Please make sure you're on the most recent version before reporting.

## Reporting a vulnerability

**Please do not open a public issue for security problems.**

Report vulnerabilities privately via GitHub's
[**Report a vulnerability**](https://github.com/workshop144/claudeglance/security/advisories/new)
button (under the repository's **Security** tab). If that's unavailable, contact
the maintainer through their GitHub profile.

Please include:

- A description of the issue and its impact
- Steps to reproduce, or a proof of concept
- The affected version and your macOS version

You can expect an initial response within a few days. Once a fix is available,
we'll coordinate disclosure and credit you if you'd like.

## Scope notes

ClaudeGlance signs you in through your browser using an OAuth 2.0 PKCE flow and
stores the resulting access/refresh tokens in its **own local macOS Keychain
item** (`ClaudeGlance-credentials`; an optional second Claude account added in
1.12.0 uses its own isolated item `ClaudeGlance-credentials-secondary` with the
same PKCE, loopback `[::1]` reservation, least-privilege scope, and ACL-reclaim
guarantees). Tokens are sent only to Anthropic's own
OAuth token and usage endpoints over HTTPS, and are never logged or transmitted
anywhere else. Sign-in requests only the `user:profile` scope, which is enough to
read usage; it never requests `org:create_api_key`, so a leaked token can't mint
API keys. If Anthropic ever refuses that token for a missing scope, the app asks
you to sign in once more with `user:profile user:inference`. Reports about how the app stores, refreshes, transmits, or exposes
those tokens are especially welcome.

Updates (1.9.0 on) come from `appcast.xml` on the latest GitHub release. The
feed and every update are signed with an EdDSA key held by the maintainer; the
app refuses an unsigned feed and an update whose signature does not match the
public key built into it, and macOS also checks the update's Developer ID
signature. Reports about the update path are welcome too.

Optional fallback providers (1.10.0 on) invoke the user's locally installed
Antigravity CLI (`agy usage --json`), Codex CLI (`codex app-server --stdio`,
sending `account/rateLimits/read`), or (1.11.0 on) a user-selected executable
script directly via `Process` with no shell interpolation and a 15-second
timeout. They run only when explicitly enabled or auto-triggered by a configured
fallback slot, and ClaudeGlance never reads, caches, or transmits Google,
OpenAI, or third-party credentials itself. Optional local activity scanning
(1.11.0 on) reads only token-count metadata from `~/.gemini/antigravity-cli/brain`
and `~/.codex/sessions` locally on disk; nothing leaves the machine.

> Note: the browser flow reuses Claude's **public** OAuth client (the same public
> client the Claude Code CLI uses; no client secret is involved). There is no
> separate third-party client registration for usage apps, so this reuse is
> unofficial and could change if Anthropic alters that client.
