# Psycho

## Objective

Create a lightweight native macOS application that reduces distractions during focused study or work. The initial focus mode supports Japanese study.

## Current scope

- Create, select, rename, delete, and reorder focus modes through a sidebar-and-editor management window.
- Edit modes as a draft; save changes explicitly or discard them with Cancel or the close control.
- Save each mode's name, allowed applications, and domain-only distraction list in `~/Library/Application Support/Psycho/config.json`, with a local `config.backup.json` copy beside it.
- Set a session end time directly from the home dashboard using a framed editable time control or adjust it in 15-minute steps, then count down from the current time to that selected end time.
- Offer an opt-in Pomodoro mode with a tomato indicator, limited to one hour of elapsed time from Start, including breaks and any one-minute waits. It runs 25-minute focus intervals and notifies the user when each interval ends. At the end of each focus interval, pause restrictions for a five-minute break. When the break timer reaches zero, ask whether the user is ready for the next focus interval; choosing to wait starts a one-minute countdown and asks again at zero. End the Pomodoro session automatically at the one-hour limit. Emergency Stop remains available throughout.
- Show a fixed 420 × 500-point dashboard when idle. During an active session, collapse it to a fixed 248 × 56-point, borderless Live Activity-style activity pill that prioritizes the mode title and rounded-up whole minutes remaining, includes an active indicator and progress track, snaps to the top-right of the active screen’s visible area, and retains the live menu-bar countdown. During a Pomodoro break, show only the tomato and break countdown in the pill. The activity pill becomes orange in the final five minutes. An explicit control restores the normal dashboard without ending the session, and a dashboard control collapses it again. When a timer completes normally, return to the dashboard and show an in-app encouragement message.
- Keep the main window recoverable while Psycho remains running: closing it hides it instead of ending the app, and a Dock reopen brings the dashboard or activity pill back to a visible screen location.
- Consolidate the Current Mode actions behind a single settings icon that opens Manage Modes, Agent Access, Block Distractions, Psycho Schedule, and Time Tracking, plus the opt-in Apple Calendar connection when access has not yet been granted.
- Start with a Japanese Study mode that allows ChatGPT (`com.openai.chat`), Codex (`com.openai.codex`), Anki (`net.ankiweb.anki`), and Obsidian (`md.obsidian`).
- Let the user search and choose installed non-system apps plus Safari, Music, Calendar, Notes, and Reminders. Those selected user-facing Apple apps are restricted when absent from the active mode’s allowlist; core macOS processes and background agents remain available.
- Preserve allowed apps exactly as they are when a session starts: do not launch, reopen, hide, or activate them.
- Monitor user-facing app launches and activations.
- Hide a disallowed app, request a normal quit, and show a Psycho alert.
- Show an original focus reminder in the alert for a disallowed app.
- Allow a five-minute temporary break that automatically restores monitoring and restrictions.
- Exclude Pomodoro breaks from tracked focused time while keeping all focus intervals in the same session record.
- Stop monitoring automatically when the timer ends or when Emergency Stop is used.
- Package a transparent, filled purple heart app icon in the macOS application bundle.
- Present every allowed application on the fixed home window in a card-based layout shared with Manage Modes; do not collapse extra apps into a count.
- Show each allowed application's installed macOS icon on the home view and in the Manage Modes app picker, with a generic fallback for unavailable apps.
- Open Manage Modes as an independent, movable macOS window instead of a modal sheet.
- Let the user opt in to read today’s remaining Apple Calendar events for the local home dashboard. Request macOS Full Access (required to read event details) only from an explicit control; never create, edit, upload, or persist calendar events.
- Let the user opt in to a local, authenticated agent-control connector for Meta Muse and other MCP-capable clients. It may list mode names and IDs, report session status, and start a configured mode for a bounded duration; it may not edit modes, return allowlisted applications or Calendar data, pause restrictions, or stop a session.
- Let the user maintain a per-mode, domain-only distraction list in an independent **Block Distractions** window. Preserve its draft until an explicit save. Export the selected mode's rules as local JSON for the optional browser companion; do not persist full URLs, browser history, tab data, page content, credentials, or tokens.
- Include an optional, browser-specific companion source package for Chrome, Edge, Firefox, and Safari. Its static declarative rules block a listed domain and its subdomains only after the user deliberately installs/enables the relevant browser extension or content blocker. It must not automatically install, remotely update, or claim operating-system-level website blocking.
- Let the user create local focus schedules for a saved mode with daily, weekday, weekend, weekly, or custom-day recurrence, a local start time, and a 5–720 minute duration. Prompt before starting by default; automatic start is an explicit per-schedule choice. Check schedules only while Psycho is running, de-duplicate a due occurrence, and ignore stale occurrences rather than starting a surprise session.
- Keep schedules in `~/Library/Application Support/Psycho/focus-schedules.json` with `focus-schedules.backup.json` beside it. Schedules must not create a login item, background daemon, external notification service, or network listener.
- Track focused session intervals locally, excluding breaks. Show summaries for day, week, month, and year and preserve completed, early-stopped, emergency-stopped, and interrupted outcomes. Keep history in `~/Library/Application Support/Psycho/focus-history.json` with `focus-history.backup.json`; an in-progress local marker may support crash recovery without counting downtime.

## Technical stack

- Swift
- SwiftUI
- AppKit and `NSWorkspace`
- Foundation, `UserDefaults`, Network, and Security
- `~/Library/Application Support/Psycho/config.json` plus `config.backup.json` for local, human-readable mode storage and backup
- `~/Library/Application Support/Psycho/focus-schedules.json` plus `focus-schedules.backup.json` for local schedule storage and backup
- `~/Library/Application Support/Psycho/focus-history.json` plus `focus-history.backup.json` and a local in-progress marker for private focus-time tracking and crash recovery
- An opt-in local browser-companion source package with declarative Chrome/Edge/Firefox and Safari rule formats; it contains no telemetry, remote configuration, or browser-history access
- A loopback-only HTTP and MCP connector at `127.0.0.1:45187`, protected by a Keychain-backed bearer token and disabled by default
- No external dependencies, hosted backend, database, cloud synchronization, or public listener

## Safety requirements

- Never terminate system processes or background agents.
- Never call `forceTerminate()`.
- Request only a normal application termination, which may allow the app to show its own save dialog.
- Do not modify macOS security settings or require root privileges.
- Keep Emergency Stop available and remove all restrictions at session end.
- Treat `start_session` as a sensitive write: validate that the requested persisted mode exists, require a duration from 5 through 720 minutes, and reject a request while another session is active.
- Keep the session controller as the sole authority for app restrictions, timer completion, five-minute breaks, and Emergency Stop. Agent control must not bypass any of them.
- Bind agent control to loopback only; never make Psycho itself listen on a public network interface. Store its revocable bearer token in the macOS Keychain, never in `config.json`, logs, or repository files.
- Keep browser rules domain-only and local. They are not a device-management or Network Extension filter and must never weaken browser security settings or expose a new listener.
- Keep schedule/history data private to Psycho. Agent control and MCP must never read, modify, return, or infer schedules, browser rules, focus history, or Calendar data.

## Known limitations

Psycho observes apps after they launch or become active. It cannot prevent a user app from launching at the operating-system level without managed-device controls or elevated privileges.

Website blocking is available only through an optional browser-specific companion that the user installs and enables. It cannot protect unsupported browsers or a profile where the companion is disabled, and it is not a macOS-wide website filter.

## Configuration storage

Psycho stores its working mode configuration at `~/Library/Application Support/Psycho/config.json` and writes `~/Library/Application Support/Psycho/config.backup.json` on every explicit mode save. The file includes mode names, app allowlists, and domain-only distraction rules. The root `config.json` is a public-safe template used only to seed a first run; personal settings are never mirrored into the repository. If the Application Support configuration is missing, Psycho can import a prior Documents configuration. The existing Application Support directory is shared across the app rename so saved data remains available.

Schedules and focus history use their own local Application Support files and backups so they do not broaden the mode configuration or the connector's data surface. None of these files is stored in Documents, uploaded, or exposed through MCP.

## Agent control and Meta Muse

Agent control is off by default and is configured from Psycho’s Agent Access window. When enabled, Psycho starts an authenticated listener only on `127.0.0.1:45187`; it exposes `GET /v1/modes`, `GET /v1/session`, `POST /v1/sessions`, and `POST /mcp`. The start endpoint accepts only a persisted mode ID and a 5–720 minute duration. A caller can provide an idempotency key so a lost successful response is not retried as a new start. It launches the normal session flow, including post-launch monitoring, the timer, five-minute breaks, automatic cleanup, and Emergency Stop, without opening or activating allowed apps.

The connector returns only focus mode IDs/names and non-sensitive session state. It never returns Calendar events, installed-app lists, application allowlists, browser distraction rules, schedules, focus history, configuration files, or secrets. Its token is generated locally and stored in the macOS Keychain. Disabling Agent Access stops the listener and revokes the token.

Muse for Mac can use Psycho’s visible interface through macOS Automation permission. A structured remote Muse Connector cannot reach `localhost` directly; it requires a user-operated, authenticated HTTPS relay or tunnel whose upstream is the loopback endpoint. Psycho does not create, host, or expose that relay. See `MUSE_MCP.md` for the setup, tool contract, and threat model.

## Non-goals for this release

- Operating-system-level, device-wide, category, keyword, or URL-path website filtering
- Automatic browser-extension installation, browser-history collection, browser telemetry, or a public browser-control service
- Background scheduling while Psycho is not running, login items, or wake-from-sleep session starts
- Cloud synchronization, user accounts, usage analytics, or a hosted Psycho relay service
