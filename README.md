# Psycho

A native macOS focus app. Allow only the apps you need, hide and quit everything else. The name came from Apple Music randomly playing "Psycho" by Mia Rodriguez while I was stuck on naming.

Manage Modes lets you create, edit, delete, and reorder the modes shown on the dashboard.

Mode settings are stored locally in `~/Library/Application Support/Psycho/config.json`, with a backup beside it. Psycho does not save configuration files to Documents.

Safari, Music, Calendar, Notes, and Reminders are available in Manage Modes. Like third-party apps, each is hidden and asked to quit during a session unless it is included in the active mode’s allowed-app list. Core macOS processes and background agents remain available.

When a session starts, Psycho’s compact 248 × 56-point window stays above other windows at the top-right of the active screen. Click its mode title to restore the normal 420 × 500-point dashboard; the dashboard’s collapse button returns to the compact window without ending the session.

## Control Psycho from Meta Muse or MCP clients

Psycho includes an opt-in, local agent-control connector. It is disabled by default. When enabled from **Agent Access**, it exposes an authenticated HTTP API and MCP endpoint on `127.0.0.1:45187` only. It can:

- list focus mode IDs and names;
- report non-sensitive session status; and
- start one configured mode for 5–720 minutes.

It cannot edit modes, reveal app allowlists or Calendar events, pause restrictions, stop a session, or bypass Emergency Stop. Its bearer token is stored in the macOS Keychain rather than `config.json`.

Muse for Mac can operate Psycho’s visible interface through macOS Automation permission. For a structured remote Muse connector, use a trusted authenticated HTTPS relay or tunnel whose upstream is Psycho’s loopback endpoint—do not expose Psycho directly to the internet. Full setup, tool definitions, privacy boundaries, and troubleshooting are in [MUSE_MCP.md](MUSE_MCP.md).
