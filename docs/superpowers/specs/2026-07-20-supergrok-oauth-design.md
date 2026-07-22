# SuperGrok OAuth + API Key Dual Auth — Design Spec

**Date:** 2026-07-20  
**Status:** Approved for planning  
**Project root:** `/Users/andy/Development/supergrok-zed`  
**Related:** [connector design](2026-07-19-supergrok-zed-connector-design.md), [menu bar app design](2026-07-20-macos-menubar-app-design.md)

## 1. Purpose

Support **two explicit auth modes** for SuperGrok for Zed:

1. **Subscription (OAuth)** — browser login with an xAI account so requests use an existing **SuperGrok** or **X Premium** subscription (no API key, no separate pay-per-token billing for that path).
2. **API key** — existing console.x.ai `XAI_API_KEY` path (pay-per-token).

Users choose the active mode in the menu bar app. Only the active mode’s credentials are used by the local connector.

## 2. Background

- SuperGrok / X Premium (consumer subscription on grok.com / xAI account) and the **developer API** (console.x.ai keys) are **separate billing tracks**.
- The MVP connector and app only supported API keys. That does not use SuperGrok subscription quota.
- Other clients (e.g. Hermes Agent, Kilo Code, OpenClaw) implement **OAuth 2.0 PKCE** against `accounts.x.ai`, then call `https://api.x.ai/v1` with a Bearer access token.
- Some SuperGrok tiers have been observed to return **HTTP 403** on OAuth-backed API calls even after successful login. Documented fallback: switch to API key mode. Not fixable in this app alone.

## 3. Goals

- Dual auth with an **explicit active mode** (`oauth` | `api_key`) — no silent preference when both credentials exist.
- OAuth **sign-in / sign-out only in the menu bar app** (v1).
- App owns login UI and Keychain; **connector owns token use and OAuth refresh** so the LaunchAgent keeps working after the app quits.
- Preserve existing API key flow, config paths, aliases, and OpenAI-compatible proxy behavior.
- Clear UX when session expires or the active mode has no credentials.

## 4. Non-goals (this version)

- CLI / headless / device-code OAuth (`supergrok-zed auth login`)
- Cookie or grok.com reverse-engineering
- Multi-account OAuth
- Changing Zed provider setup beyond the existing dummy client key pattern
- Migrating the proxy to the Responses API unless a spike proves OAuth **requires** it for chat
- App Store sandbox redesign beyond what browser OAuth + Keychain need

## 5. Architecture

```
User
  │
  ▼
Menu bar app (Settings → Account)
  ├─ auth_mode: oauth | api_key
  ├─ OAuth: ASWebAuthenticationSession / PKCE → accounts.x.ai
  ├─ Keychain: API key item + OAuth token bundle
  └─ rewrite ~/.config/supergrok-zed/{config.toml, env}
           │
           ▼
LaunchAgent → bundled Python connector
  ├─ read auth_mode
  ├─ resolve Bearer (access token or API key)
  ├─ oauth: refresh before expiry / on 401 (once)
  └─ proxy → https://api.x.ai/v1/...
           │
           ▼
Zed (OpenAI-compatible client on 127.0.0.1)
```

**Approach chosen:** App owns login; connector owns token use + refresh. Explicit mode only. OAuth UI app-only in v1.

## 6. Account UI & modes

**Settings → Account**

| Control | Behavior |
|---------|----------|
| **Auth mode** | Segmented control: **Subscription (OAuth)** · **API key**. Persisted as `auth_mode` in `config.toml`. |
| **OAuth mode** | Status: Signed out / Signed in / Session expired. **Sign in with xAI**, **Sign out**. No API key field. |
| **API key mode** | Existing SecureField, Save / Clear, link to console.x.ai. No OAuth buttons. |
| **Start service** | Enabled only when the **active** mode has usable credentials. |

**Sign-in (OAuth)**

1. User selects Subscription → Sign in with xAI.
2. App runs OAuth 2.0 PKCE against `accounts.x.ai` (browser + local callback; exact `client_id`, authorize/token URLs, redirect, and scopes determined in an early implementation spike).
3. On success: store tokens in Keychain, set `auth_mode = oauth`, rewrite LaunchAgent env, show signed-in state.
4. Sign out: delete OAuth Keychain items and clear oauth fields from env; do not delete API key.

**Mode switching**

- Switching modes does **not** delete the other mode’s credentials.
- Only the active mode is written into the LaunchAgent env and used by the connector.
- If the service is running when mode or credentials change: rewrite env and **restart** the LaunchAgent so the process picks up new secrets.

**Popover / status copy**

- Mode `oauth`, missing/expired tokens after failed refresh → “Sign in with xAI in Settings”.
- Mode `api_key`, no key → “Add API key in Settings” (existing behavior).

## 7. Token storage & LaunchAgent handoff

### 7.1 Keychain (app)

| Item | Content |
|------|---------|
| Existing API key entry | Unchanged service/account identifiers |
| New OAuth entry | `access_token`, `refresh_token`, `expires_at`, optional `token_type` / account hint if present |

Separate Keychain accounts so Clear key ≠ Sign out.

### 7.2 Config

`~/.config/supergrok-zed/config.toml`:

```toml
auth_mode = "oauth"   # or "api_key"
```

**Default:** `api_key` for backward compatibility with existing installs and CLI-only users.

### 7.3 Env file (`~/.config/supergrok-zed/env`, mode `0600`)

App rewrites this whenever mode or credentials change, and on Start. Bash-safe quoting as today.

| Active mode | Auth-related env vars only |
|-------------|----------------------------|
| `api_key` | `XAI_API_KEY='…'` |
| `oauth` | `XAI_ACCESS_TOKEN='…'`, `XAI_REFRESH_TOKEN='…'`, `XAI_TOKEN_EXPIRES_AT='…'` — **no** `XAI_API_KEY` |

### 7.4 Writers

| Actor | Writes |
|-------|--------|
| App | Keychain, `auth_mode`, full env rewrite, LaunchAgent install/start/restart |
| Connector | On successful OAuth refresh: update access token, expiry, and rotated refresh token **in the env file** |

**v1 Keychain sync:** App re-reads env (or re-syncs Keychain from env) when Settings opens or on status poll in oauth mode so UI matches connector-refreshed tokens. Avoid dual-writer Keychain updates from Python in v1 unless a clean path already exists.

**App quit:** Tokens remain in Keychain + env; LaunchAgent continues; connector refreshes without the app.

## 8. Connector auth behavior

### 8.1 Load order

1. Read `auth_mode` from config (`oauth` | `api_key`; default `api_key`).
2. Resolve credentials from env **only** for that mode (ignore the other mode’s env vars if present).
3. If active mode has no usable credential → OpenAI-style `auth_error` with mode-specific message:
   - api_key: `XAI_API_KEY is not set`
   - oauth: `XAI_ACCESS_TOKEN is not set (sign in with xAI in SuperGrok for Zed)`

### 8.2 Upstream requests

- Unchanged proxy shape: OpenAI-compatible routes, model aliases, timeouts, pre-stream retries.
- Upstream base: `https://api.x.ai/v1` (unless spike requires a different path for OAuth chat).
- Header: `Authorization: Bearer <access_token or api_key>`.
- Client `Authorization` headers still ignored.

### 8.3 OAuth refresh (mode = oauth only)

| When | Action |
|------|--------|
| Before request | If `expires_at` missing or within ~60s skew, refresh first. |
| On upstream `401` | One refresh, rewrite env tokens, retry the request once. |
| Refresh success | Update env: access token, expiry, new refresh token if rotated. |
| Refresh failure (`invalid_grant`, other 4xx) | Do not loop. Clear or mark oauth session unusable in env; return clear auth error (“Sign in again”). |

API key mode: no refresh logic.

### 8.4 Health

- `GET /healthz` remains liveness-only (no credential check).
- Optional `/v1/auth/status` is **not** required for v1.

### 8.5 CLI (v1)

- CLI + LaunchAgent continue to work with `XAI_API_KEY` when `auth_mode = api_key`.
- If `auth_mode = oauth` without app-provided tokens, fail with a message to sign in via the menu bar app. No browser OAuth in the CLI in v1.

## 9. Failure modes

| Situation | Behavior |
|-----------|----------|
| OAuth cancelled / timeout | Stay signed out; no partial tokens; user-visible “Sign-in cancelled”. |
| OAuth OK, chat returns 403 | Surface upstream error; Settings/README hint that subscription may not include this API path — try API key mode. |
| Refresh revoked / `invalid_grant` | Clear oauth env tokens; “Session expired — sign in again”. No refresh thrash. |
| Mode oauth after Sign out | OAuth env cleared; Start disabled; connector auth_error until stop/restart if still running. |
| Mode switch while running | Rewrite env + restart LaunchAgent. |
| OAuth callback port conflict | Prefer system auth session / allowed redirect; else fixed loopback with clear error. Exact parameters from spike. |
| Both secrets in Keychain | Harmless; only active mode used. |

## 10. Security

- Secrets only in Keychain and `env` (mode `0600`); never in `config.toml` or logs.
- Do not log access tokens, refresh tokens, or API keys.
- Loopback-only bind for the connector remains required (anyone who can reach the bind address can use the active upstream credential).
- OAuth refresh token rotation: always persist the latest refresh token from the token endpoint.

## 11. Testing

| Layer | Coverage |
|-------|----------|
| Python | `auth_mode` resolution; Bearer from access token vs API key; refresh-before-expiry; 401 → refresh → one retry; refresh fail → no loop; mode isolation of env vars. |
| Swift | `auth_mode` round-trip; env writer for both modes; Keychain API key vs oauth isolation; Account pane mode switch (unit / light UI tests). |
| Manual | Sign in → Start → chat (Zed or curl); quit app → still works; force expiry → refresh; Sign out → fails cleanly; switch to API key → works; switch back to OAuth without re-login if tokens kept. |

## 12. Implementation order

1. **Spike** xAI OAuth: `client_id`, authorize/token URLs, redirect URI, scopes, token response shape, whether chat completions accepts the OAuth Bearer (vs Responses-only).
2. Config + env dual-mode + connector credential resolution + refresh.
3. Keychain oauth items + Account UI (mode, sign-in/out, status).
4. Restart-on-mode-change + popover copy.
5. README, tests, then notarized DMG when ready to ship.

## 13. README / user-facing notes (when implementing)

- Document that SuperGrok subscription ≠ API key billing.
- Document dual mode and that only the active mode is used.
- Document OAuth sign-in requires the menu bar / tray app (v1).
- Windows tray app + installer ship as **v1.0.0-alpha** (GitHub prerelease; needs testing) — [Releases](https://github.com/andypduk/supergrok-zed/releases/tag/v1.0.0).
- Document possible 403 on some subscription tiers and API key fallback.
- Keep existing dummy Zed client key guidance.

## 14. Open items resolved by spike (not design blockers)

These do not change the dual-mode architecture; they are implementation details:

- Exact OAuth client registration parameters xAI accepts for third-party / open clients.
- Whether `ASWebAuthenticationSession` redirect is accepted or loopback (e.g. `http://127.0.0.1:…/callback`) is required.
- Token JSON field names and refresh rotation semantics.
- Whether any OAuth-only models or endpoints differ from the API key catalog.

If the spike finds OAuth cannot call `/v1/chat/completions`, amend this spec with the minimal protocol change (e.g. Responses adapter) before full implementation.
