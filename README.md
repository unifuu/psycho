# Psycho

A native macOS focus app. Allow only the apps you need, hide and quit everything else.

<img src="Assets/screenshot.png" alt="Psycho screenshot" width="300">

Use the settings icon beside **Current Mode** to open Manage Modes, Agent Access, Block Distractions, Psycho Schedule, or Time Tracking. When Calendar access has not yet been granted, this menu also offers **Connect Apple Calendar**. Manage Modes lets you create, edit, delete, and reorder the modes shown on the dashboard.

Mode settings are stored locally in `~/Library/Application Support/Psycho/config.json`, with a backup beside it. Psycho uses the existing Psycho data directory so saved modes, schedules, and history are available after the rename. Psycho does not save configuration files to Documents.

Safari, Music, Calendar, Notes, and Reminders are available in Manage Modes. Like third-party apps, each is hidden and asked to quit during a session unless it is included in the active mode’s allowed-app list. Core macOS processes and background agents remain available.

Click the framed session time to edit it directly, or adjust it in 15-minute steps. You can also enable Pomodoro mode, indicated by a tomato icon. It runs for up to one hour total from Start, including breaks and one-minute waits, in 25-minute focus intervals with five-minute breaks. Psycho asks whether you are ready for the next focus interval when a break ends; if you choose to wait, it repeats a one-minute countdown and asks again. The session ends automatically at the one-hour limit. Allow Psycho notifications when prompted to use this mode.

When a session starts, Psycho shows a compact, borderless Live Activity-style 248 × 56-point activity pill above other windows at the top-right of the active screen. It prioritizes the mode title, rounded-up minutes remaining, an active indicator, and a progress track that becomes orange in the final five minutes. During Pomodoro breaks, the pill shows only the tomato and break countdown. Click the pill’s title or tomato to restore the normal 420 × 500-point dashboard; the dashboard’s collapse button returns to the compact window without ending the session. When a timer finishes normally, Psycho returns to the dashboard and shows an in-app encouragement message.

If the dashboard is closed, Psycho stays available in the menu bar for active sessions and schedules. Clicking Psycho in the Dock reopens its main window and returns it to a visible area of the screen.

Starting a session leaves allowed apps exactly as they are: Psycho does not open, reopen, hide, or activate them. It only responds to disallowed user-facing apps.

## Block Distractions with Psycho

**Block Distractions** keeps a small, per-mode list of bare website domains such as `youtube.com`. Save the list, then use **Export Rules…** to create a local JSON file for the optional browser companion in [BrowserExtensions](BrowserExtensions/README.md).

The companion supports Chrome, Edge, Firefox, and Safari through browser-specific, declarative rules. You choose whether to install and enable it; Psycho never installs an extension, reads browsing history, inspects tabs or page content, or sends website data anywhere. This is browser-enforced blocking, not an operating-system-level or device-wide internet filter.

## Psycho Schedule

**Psycho Schedule** can create daily, weekday, weekend, weekly, or custom-day plans for a saved mode. A schedule asks before beginning a session by default. You can explicitly choose automatic start for a schedule that should begin a bounded focus session without that prompt.

Schedules run only while Psycho is open. Psycho does not add a login item, background daemon, or cloud service to wake your Mac or start a session later. Schedule data stays in `~/Library/Application Support/Psycho/focus-schedules.json`, with a local backup beside it.

## Time Tracking

**Time Tracking** shows focused time by day, week, month, or year. Five-minute breaks are excluded. Sessions stopped early or recovered after an interruption remain visible with their real outcome rather than being counted as completed.

Psycho history stays only on this Mac in `~/Library/Application Support/Psycho/focus-history.json`, with a local backup and a short-lived crash-recovery marker. It contains focus-session timing and mode names only—not Calendar events, app lists, browser activity, or credentials.

## Control Psycho from Meta Muse or MCP clients

Psycho includes an opt-in, local agent-control connector. It is disabled by default. When enabled from **Agent Access**, it exposes an authenticated HTTP API and MCP endpoint on `127.0.0.1:45187` only. It can:

- list focus mode IDs and names;
- report non-sensitive session status; and
- start one configured mode for 5–720 minutes.

It cannot edit modes, reveal app allowlists or Calendar events, access browser rules, schedules, or focus history, pause restrictions, stop a session, or bypass Emergency Stop. Its bearer token is stored in the macOS Keychain rather than `config.json`.

Muse for Mac can operate Psycho’s visible interface through macOS Automation permission. For a structured remote Muse connector, use a trusted authenticated HTTPS relay or tunnel whose upstream is Psycho’s loopback endpoint—do not expose Psycho directly to the internet. Full setup, tool definitions, privacy boundaries, and troubleshooting are in [MUSE_MCP.md](MUSE_MCP.md).
