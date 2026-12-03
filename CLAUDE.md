# Veilryn for iOS
Privacy browser for iPhone, sibling of the Veilryn desktop browser (github.com/veilryn/veilryn).
Apple requires WebKit on iOS, so this is a Swift/SwiftUI app around WKWebView, not a Gecko port.
Built with xtool (SwiftPM), no Xcode.

## Build and run
- Build + install + launch on the connected iPhone: `xtool dev`. List devices: `xtool devices`.
- No device? Ask me to run `usbipd attach --wsl --busid <id>` in Windows, or try `sudo usbmuxd`.
- You can't see the phone: ask me what's on screen, or for a screenshot.

## Rules
- Never handle Apple ID passwords, 2FA codes or API keys; never run `xtool setup` or `xtool auth`. Ask me.
- Bundle ID prefix: io.github.veilryn
- Commit only when I ask, as `Veilryn <veilryn@users.noreply.github.com>` with UTC dates. Never my personal name or email. Never push.
- Privacy first: no analytics, telemetry, crash reporting or third-party SDKs. No network requests the user didn't cause.
