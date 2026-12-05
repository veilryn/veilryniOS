# Veilryn for iOS

A fork of Mozilla's firefox-ios (tag firefox-v161.1). Plan, rules and status: veilryn/docs/ios-plan.md.
Veilryn's owner rules there override anything below. In short: commit only when asked, as
`Veilryn <veilryn@users.noreply.github.com>` with UTC dates, never the owner's name or email; never push;
no telemetry or network requests the user didn't cause; never handle Apple ID credentials or commit a Team ID;
build with DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer, never change xcode-select;
don't run bootstrap.sh as it is (see the plan).

## Current status (2026-12-04, session on extensions parity)

Branch `claude/ios-ad-blocking`, tree ahead of HEAD `d9f6a39a78` with uncommitted work:

- **Done, uncommitted:** AMO signature verification for store installs (`StoreSignatures.swift`, pinned
  AMO intermediate, full JAR digest chain, six tests incl. a real uBO xpi fixture); `browser.tabs.*`
  breadth in `TabAdapter` (zoom/mute/snapshot/duplicate/selection); `browser.downloads.*` polyfill
  (`DownloadsPolyfill.swift`, injected into the extension web view template, unit-tested); findings from
  Orion 1.5.8's on-device data appended to `veilryn/docs/ios-extensions-research.md`; parity status
  section there. All 16 extension tests pass; Fennec builds.
- **Verified on simulator:** uBlock Origin Lite (MV3, Chrome-signed) and Dark Reader (MV2, AMO) install,
  persist storage, show live badges, and run their popups interactively.
- **Not done:** `sessions`/`webNavigation` shims; e2e downloads from a real addon; Tab playback
  observers for exact audio state; nothing committed yet.

Mozilla's instructions for this codebase:

@AGENTS.md
