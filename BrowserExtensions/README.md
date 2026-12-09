# Psycho Browser Extensions

This directory contains a source package for optional, local browser blocking.

Psycho's Block Distractions feature lets a mode contain a saved list of bare
domains. Use Psycho's Export Rules… action for that mode to create a local JSON
file, then explicitly import or generate browser rules from it. Browser
blocking is not active until you install and enable the browser-specific
component yourself.

Psycho does not inspect browsing history, browser tabs, or page content. The
extension does not use content scripts, web-request listeners, analytics, or
network requests. It never sends the export, imported domains, or mode name
anywhere. The Chromium and Firefox options page stores only the active mode
name and domain count in that browser's local extension storage.

## Supported targets

| Target | Source | Installation model |
| --- | --- | --- |
| Chrome and Edge | chromium-firefox/ | Load the unpacked extension during development, then use its Options page to import a Psycho export. |
| Firefox | chromium-firefox/ | Load temporarily from about:debugging during development. Persistent distribution requires Firefox signing. |
| Safari | safari-content-blocker/ContentBlocker.json | Generate the content-blocker rules, add them to a signed Safari Content Blocker app-extension target, build the containing app, then enable it in Safari Settings. |

The Chromium and Firefox extension uses declarative block rules. The browser
evaluates those rules itself; the extension is not told about individual web
requests. The empty static ruleset included in this package is intentional: it
keeps the packaged extension inert until a user imports a rule export, and also
provides a static ruleset declaration required by some Firefox versions.

## Rule export format

Psycho exports version 1 JSON with this shape:

~~~
{
  "version": 1,
  "modeName": "Study",
  "domains": [
    "example.com"
  ]
}
~~~

Only bare domains are accepted: no protocol, path, port, wildcard, query,
credential, or token. The generator and options page normalize case, remove
duplicates, and reject malformed entries. A rule for example.com matches that
domain and its subdomains. It blocks top-level pages and frames, rather than
intercepting or examining page content.

The example source in domains.example.json follows the same format and contains
only a placeholder domain.

## Chrome, Edge, and Firefox import

1. Load the chromium-firefox directory as an unpacked extension, or install a
   signed build when one is available.
2. Open the extension's Options page.
3. Choose the JSON file exported by Psycho, or paste its contents.
4. Select Import and block.

Import atomically replaces this extension's prior dynamic rules in that browser
profile. The Clear imported rules control removes them again. The extension
never opens a connection to Psycho, so it cannot start, stop, or follow a focus
session by itself.

## Generate static browser rules

The Foundation-only generator accepts the same Psycho export and writes two
static rule files:

~~~zsh
swift BrowserExtensions/Tools/generate_rules.swift \
  --input BrowserExtensions/domains.example.json \
  --chromium BrowserExtensions/chromium-firefox/rules/psycho-focus-rules.json \
  --safari BrowserExtensions/safari-content-blocker/ContentBlocker.json
~~~

For a Chromium or Firefox static build, run the generator before packaging or
reloading the extension. For Safari, put the generated ContentBlocker.json in
the Safari Content Blocker target before building and signing its containing
app. Review generated files before loading or distributing an extension.

## Important limits

- Browser enforcement is opt-in and applies only to browser profiles where the
  extension or Content Blocker is installed and enabled.
- Private windows may not be covered until the user explicitly enables the
  extension there.
- Unsupported browsers, native apps, and in-app web views are outside this
  package's scope.
- Safari Content Blockers are compiled browser rules, not a WebExtension
  Options page. Regenerate and rebuild the Safari target after changing a
  Psycho mode's domains.
- Browser rule quotas vary. The local importer refuses more than 5,000 domains
  in one import and reports browser rule-update errors without sending data
  anywhere.
- This is browser-level post-install enforcement, not operating-system-level
  website blocking.
