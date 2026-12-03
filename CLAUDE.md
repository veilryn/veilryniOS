# Veilryn for iOS

A fork of Mozilla's firefox-ios (tag firefox-v161.1). Plan, rules and status: veilryn/docs/ios-plan.md.
Veilryn's owner rules there override anything below. In short: commit only when asked, as
`Veilryn <veilryn@users.noreply.github.com>` with UTC dates, never the owner's name or email; never push;
no telemetry or network requests the user didn't cause; never handle Apple ID credentials or commit a Team ID;
build with DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer, never change xcode-select;
don't run bootstrap.sh as it is (see the plan).

Mozilla's instructions for this codebase:

@AGENTS.md
