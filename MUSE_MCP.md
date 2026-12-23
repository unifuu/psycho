# Psycho Agent Control and Meta Muse

Psycho can accept a small, user-authorized set of agent actions. This document explains how to use it with Meta Muse first, and with another MCP-capable client such as Dot when that client can connect to a local or tunneled HTTP MCP endpoint.

## What this integration does

When **Agent Access** is enabled in Psycho, the app starts an authenticated connector on this local address:

```text
http://127.0.0.1:45187
```

The connector exposes only the following actions:

| Action | Classification | What it does |
| --- | --- | --- |
| List modes | Read | Returns configured mode IDs and names. |
| Get session status | Read | Returns active mode, time remaining, and break state. |
| Start session | Sensitive write | Starts a configured mode for 5–720 minutes. |

Psycho remains the source of truth for all session behavior. A start request uses the same session controller as the dashboard: it preserves allowed apps in their current state, monitors post-launch app activity, preserves the five-minute break behavior, ends automatically, records private local focused time, and keeps Emergency Stop available.

The connector cannot edit mode configuration, browser distraction rules, or schedules; reveal application allowlists or Calendar events; return focus history; pause restrictions; stop a session; or disable Emergency Stop.

## Choose the right Muse path

### 1. Muse for Mac: quickest path

Muse for Mac can operate local apps after you grant the macOS permissions it requests. Open Psycho, configure a mode, then ask Muse something such as:

> Open Psycho and start my Japanese Study session.

This works through the visible app interface and does not require MCP. Meta documents that Muse for Mac can take actions in local apps using macOS Automation permission. [How Muse works with files and apps on Mac](https://www.meta.com/help/superintelligence/1126304576638594/)

If Muse needs to remain running after the session begins, add Muse to that mode’s allowed applications. Otherwise Psycho may treat it as a disallowed user-facing app and hide it or request a normal quit.

### 2. Structured connector: reliable tool calls

Use this path when Muse or another agent supports a Custom Connector / MCP endpoint and you want dependable structured calls instead of UI automation.

MCP describes the tool interface; it does **not** make a local service reachable from the cloud. A remote Muse service cannot call `127.0.0.1` on your Mac. You need a relay or tunnel that you operate and trust:

```text
Muse
  → authenticated public HTTPS relay or tunnel
  → http://127.0.0.1:45187 on your Mac
  → Psycho session controller
```

Psycho never creates a public listener, uploads your configuration, or runs a hosted relay for you.

## Enable Agent Access

1. Open Psycho and select the small connected-nodes button next to **Manage**.
2. Turn on **Allow trusted agent control**.
3. Confirm that the window says the local connector is ready.
4. Copy the OpenAPI or MCP URL as needed.
5. Reveal and copy the token only into the trusted connector’s secret/authentication field.

The token is a bearer credential: anyone who has it can invoke the three exposed actions while Agent Access is enabled. Psycho stores it in the macOS Keychain, not in `config.json`. Do not put it in a prompt, a URL, a source file, a screenshot, a log, or a Git repository.

Turning Agent Access off immediately stops the listener and revokes the token. **Regenerate Token** revokes the old token, so update every existing client afterward.

## Meta Muse structured-connector setup

1. Enable Agent Access in Psycho and verify its local URL.
2. Configure a trusted HTTPS relay or tunnel with the upstream set to `http://127.0.0.1:45187`. The relay must authenticate callers, use TLS, rate-limit requests, and must not publish the bearer token in a URL or log.
3. Keep Psycho running while the relay is needed.
4. In Muse, create or connect a Custom Connector if that option is available for your account. Give it the relay’s **public HTTPS** URL and set bearer authentication using the Psycho token through the connector’s secure credential flow.
5. Give Muse the public HTTPS URL ending in `/openapi.json`, or provide the equivalent API/MCP tool documentation below. The OpenAPI document uses a relative server URL, so tools resolve against the same public relay origin that served it.
6. Mark `psycho_start_session` / `POST /v1/sessions` as a **Sensitive write**. Muse must ask for approval on every session start; do not configure it as an always-allowed action.
7. Ask Muse, for example: “Start Japanese Study for 60 minutes.” It should first list modes, use the matching mode ID, summarize the mode and duration, obtain approval, then start the session.

Meta’s Custom Connector guidance says it may guide you through providing service API information. For a connector submitted for discovery, Meta’s Connector Platform requires an endpoint, authentication details, tool documentation, write/sensitive classifications, and review. [How Muse works with Connectors](https://www.meta.com/en-gb/help/superintelligence/1687253048996149/) and [Muse Connector Guidelines](https://platform.muse.ai/docs)

Do not claim that a relay is secure merely because it has a public URL. Use a provider and authentication model you understand, limit it to this one local upstream, and revoke the Psycho token when you no longer need it.

## HTTP API

All API endpoints except `GET /openapi.json` require:

```http
Authorization: Bearer YOUR_FOCUS_CONNECTOR_TOKEN
```

### `GET /`

Returns a safe connector-status document with links to `/openapi.json` and `/mcp`. It does not return any mode, session, token, Calendar, or allowlist data.

### `GET /openapi.json`

Returns the OpenAPI 3.1 description for the local API. It contains no personal configuration or credential.

### `GET /v1/modes`

Read-only. Returns only configured mode IDs and names.

```json
{
  "success": true,
  "modes": [
    { "id": "4D92E89A-817A-4D5D-8B10-6757A2CB74A8", "name": "Japanese Study" }
  ]
}
```

### `GET /v1/session`

Read-only. Returns no Calendar information or application allowlists.

```json
{
  "success": true,
  "session": {
    "isActive": false,
    "activeModeID": null,
    "activeModeName": null,
    "remainingSeconds": 0,
    "restrictionsPaused": false
  }
}
```

### `POST /v1/sessions`

Sensitive write. Starts an inactive session in one persisted mode.

```json
{
  "mode_id": "4D92E89A-817A-4D5D-8B10-6757A2CB74A8",
  "duration_minutes": 60
}
```

`duration_minutes` must be an integer from 5 through 720. The endpoint rejects an unknown mode and rejects a second start while a session is active. Typical errors are `agent_control_disabled` (403), `mode_not_found` (404), `session_active` (409), and `invalid_duration` (422).

To make retries safe, callers may send a caller-generated `Idempotency-Key` header (maximum 128 characters). Repeating a successful start with the same key and the same mode/duration returns the original result for 24 hours rather than creating a second start request. Reusing a key for a different mode or duration is rejected. If a client loses a response without using an idempotency key, it should call `GET /v1/session` before retrying.

## MCP endpoint

The MCP HTTP endpoint is:

```text
POST /mcp
```

The MCP tool names retain their original identifiers for compatibility with existing clients. The endpoint uses the same bearer token. It supports `initialize`, `ping`, `tools/list`, and `tools/call`, plus `notifications/initialized`. After `initialize`, a client must send `MCP-Protocol-Version: 2025-06-18`. Psycho rejects browser-style `Origin` headers to protect its local endpoint from DNS-rebinding attacks, so a relay must not add one.

| MCP tool | Inputs | Classification |
| --- | --- | --- |
| `psycho_list_modes` | none | Read |
| `psycho_get_session_status` | none | Read |
| `psycho_start_session` | `mode_id` (UUID), `duration_minutes` (5–720), optional `request_id` (idempotency key) | Sensitive write |

The server returns `structuredContent` for tool results. It does not provide an MCP event stream (`GET /mcp` returns `405 Method Not Allowed`), so a client must support one-request JSON MCP responses. A compatible local client can point to `http://127.0.0.1:45187/mcp`; a remote client must use the authenticated HTTPS relay URL instead.

## Privacy and security boundaries

| Psycho shares | Psycho never shares through this connector |
| --- | --- |
| Mode IDs and names | `config.json` or backup contents |
| Whether a session is active | Allowed application lists or installed applications |
| Active mode name, time remaining, break state | Calendar event details |
| Requested duration and start result | Browser distraction rules or browser activity |
| — | Schedules or focus-time history |
|  | Connector token or Keychain data |

- Agent Access is off by default.
- The listener is bound to loopback (`127.0.0.1`) only. Never forward it directly without authentication and TLS.
- The local token is revocable, but it is not a substitute for securing a public relay.
- Treat starting a session as consequential: it preserves allowed apps in their current state and can hide/request normal termination of disallowed user apps.
- MCP has no tool for browser rules, browser blocking, schedules, or time tracking. Those features stay private to the local Psycho app.
- Psycho does not use `forceTerminate()` and does not restrict system processes or background agents.
- This remains post-launch monitoring, not operating-system-level app blocking.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| “Local connector is unavailable” | Another process may use port 45187. Quit that process or restart Psycho, then re-enable Agent Access. |
| HTTP 401 | Copy the current token again. Regenerating it invalidates old clients. |
| HTTP 403 | Enable Agent Access in Psycho. |
| HTTP 409 | A session is already active. Use Psycho’s own Emergency Stop if you need to end it; the connector deliberately cannot stop sessions. |
| Muse cannot connect | A cloud-hosted Muse cannot reach `localhost`. Verify the authenticated HTTPS relay points to the local URL and that Psycho is running. |
| Muse disappears after starting | Add Muse to the chosen mode’s allowed apps if it must continue controlling the Mac during the focus session. |

For a quick local diagnostic, use a terminal with the token held only in a temporary environment variable, then clear it afterward. Do not paste a real token into shell history or support messages.
