# Psycho Development Guide

## Project purpose

Psycho is a native macOS focus-session app for focused study or work. It allows only the apps needed for a session and responds to disallowed app launches or activations.

## AI-assisted development

This project is developed with AI assistance. Treat `SPEC.md` as the product source of truth and keep it, `README.md`, and implementation behavior aligned whenever a feature changes.

## Engineering rules

- Write code, comments, documentation, and user-facing copy in English.
- Use Swift, SwiftUI, AppKit, Foundation, EventKit, and the system Network and Security frameworks only; do not add external dependencies without an explicit requirement.
- Keep the app focused. Modes, per-mode app allowlists, and per-mode domain-only distraction lists are persisted in `~/Library/Application Support/Psycho/config.json`. Psycho schedules and focus-time history stay in separate local Application Support files. Do not add accounts, analytics, cloud synchronization, or unrelated network services. The approved agent-control connector must remain local-only, authenticated, and narrowly scoped.
- Keep the Application Support configuration readable and back it up as `~/Library/Application Support/Psycho/config.backup.json`. Keep schedules in `focus-schedules.json` with `focus-schedules.backup.json`, and focus history in `focus-history.json` with `focus-history.backup.json`; an in-progress local marker may be used only for crash recovery. The repository `config.json` is a generic template only: never mirror personal settings into it or commit personal names, paths, tokens, notes, or credentials.
- Preserve the mode manager's draft behavior: only an explicit save may modify persistent mode configuration.
- Browser blocking is an opt-in, browser-specific companion. It may export and enforce bare domain rules, but must never inspect browser history, tabs, page content, full URLs, credentials, or tokens; never add a public local service; and never claim operating-system-level web filtering. Do not auto-install or silently enable browser extensions.
- Psycho schedules may support daily, weekday, weekend, weekly, and custom-day recurrence, with an explicit prompt by default and an opt-in automatic-start choice. They run only while Psycho is running; do not add a login item, background daemon, notification service, or wake scheduling.
- Time tracking must remain local, count focused intervals rather than breaks, preserve early-stopped/interrupted outcomes honestly, and never include Calendar event data, application lists, website data, or connector credentials.
- Preserve the fixed 420 × 500-point dashboard when idle, the 248 × 56-point title-and-minutes window during an active session, and the menu-bar countdown.
- Preserve the automatic five-minute break resume behavior and the Emergency Stop path.
- Keep Calendar access opt-in and read-only. Calendar event data may be displayed for the current day in memory, but must never be written to `config.json`, logs, or any network service, including the agent connector.
- Safari, Music, Calendar, Notes, and Reminders are the only Apple apps eligible for focus-mode restrictions. Keep Finder, other core macOS processes, and background agents excluded.
- Keep agent control disabled by default. Bind its listener to loopback only, store its token in the macOS Keychain, and never commit or log connector credentials. Agents may list modes, inspect session status, and request a bounded session start; they must not edit modes, access Calendar data, allowlists, distraction rules, schedules, or time-tracking history, pause restrictions, or bypass Emergency Stop.
- Build the deliverable with `zsh Scripts/build-app.sh`.
- After a successful build for a requested app change, install the rebuilt `Psycho.app` at `/Applications/Psycho.app` so it is ready to test.

## Safety rules

- Never call `forceTerminate()`.
- Never modify macOS security settings or require root privileges.
- Do not restrict system processes or background agents.
- Keep Emergency Stop and automatic restriction cleanup functional.
- Document that this is post-launch monitoring, not operating-system-level app blocking.
- Document that browser companions are optional and browser-enforced, not a device-wide network filter.

## Public repository hygiene

- Do not commit `.build/`, generated `.app` bundles, `.DS_Store`, IDE user settings, logs, credentials, tokens, or personal paths.
- Before publishing, review `git status --short`, `git diff --check`, and the staged diff.
