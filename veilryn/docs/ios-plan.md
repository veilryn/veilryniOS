# Veilryn for iOS: plan and handoff

Written for the Claude Code sessions that work on this repository. The desktop browser lives in
`github.com/veilryn/veilryn` (its `docs/macos-plan.md` is the model for this file). Conversations don't carry over,
so this file holds what the next session needs to know. Veilryn's own files live under `veilryn/`; everything else
is Mozilla's firefox-ios.

## Rules for this project (from the owner; they still apply)

- **Publishing identity.** Commits are made as `Veilryn <veilryn@users.noreply.github.com>`, with UTC dates. Set
  `GIT_AUTHOR_*` and `GIT_COMMITTER_*` for each commit. Never use the owner's personal name, email or account in
  commits, files, metadata, signing certificates or Apple team settings. (Mozilla's commits in the history keep
  their own authors.)
- Commit only when asked. Never push: the owner pushes and publishes.
- **Apple account.** iOS builds use a separate Apple account that the owner chose for Veilryn. Never handle Apple ID
  passwords, 2FA codes, API keys or certificates, and never sign in to Xcode accounts: the owner does that. A Team
  ID goes only in `firefox-ios/Client/Configuration/Local.xcconfig` (ignored by Git), never in a committed file.
  Ask before anything that needs the Apple Developer account.
- Simulator builds use ad-hoc signing and need no account.
- **Update-signing keys** (desktop): never generate them, and never copy or overwrite the keys in the desktop
  repository. iOS updates come from the App Store or TestFlight.
- **Privacy first:** no analytics, telemetry, crash reporting or third-party SDKs in what Veilryn ships. No network
  requests the user didn't cause. Mozilla's telemetry and remote services in firefox-ios are removed before any
  release (see the plan below).
- Bundle ID prefix: `io.github.veilryn`.
- Mozilla's `AGENTS.md` conventions apply to code in their tree (few comments, tests for new code).

## Decisions

- **2026-12-03: fork firefox-ios** (reverses the 2026-12-02 decision to build our own app). The repository is a full
  fork: `main` is firefox-ios at tag `firefox-v161.1` (commit `d64497a`, Mozilla's history included) with Veilryn's
  commits on top. Mozilla's repository is the `upstream` remote; new releases are merged from their tags. The own
  Swift app, including ad-blocking stages 1 and 2, is kept on the `swift-app` branch. Publishing the new `main`
  replaces the old one on GitHub (a force-push, done by the owner).
- **WebKit.** Outside the EU, App Store browsers must use WebKit; firefox-ios is WKWebView-based.
- **Ad and tracker blocking:** port Veilryn's own engine from `swift-app` (`Veilryn/Blocking/`: uBO's list catalog,
  parser, WKContentRuleList compiler, scriptlets, procedural filters, per-site injection index) into the fork,
  replacing firefox-ios's Disconnect-based tracking protection.
- **Extensions, like Orion:** a WebExtensions runtime on WebKit (design below).

## Build on a Mac

Xcode 27.2 is at `/Applications/Xcode.app`. Use `DEVELOPER_DIR` and don't change `xcode-select`.

```bash
cd firefox-ios
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project Client.xcodeproj -scheme Fennec \
  -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath <dir> \
  -skipMacroValidation -skipPackagePluginValidation CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build
```

- Don't run `bootstrap.sh` as it is: it pipes an unpinned script from application-services' `main` into bash and
  installs git hooks. Instead, `firefox-ios/bin/nimbus-fml.sh` (ignored by Git) is copied from application-services
  tag `v163.0` (`components/nimbus/ios/scripts/nimbus-fml.sh`), the version `MozillaRustComponents` uses.
- Build-time downloads (on the Mac, not in the app): Swift packages, the prebuilt `MozillaRustComponents.xcframework`
  (Mozilla CI, checksum-pinned), `nimbus-fml` for application-services 163 (archive.mozilla.org, SHA-256 checked),
  and `glean_parser ~=22.0` from PyPI into `firefox-ios/.venv`. These go away as Glean and Nimbus are removed.
- The Fennec scheme builds the **Debug** configuration (based on `Fennec.xcconfig`). Don't pass
  `-configuration Fennec`: Swift packages then build into another folder and `ActionExtension` can't find
  `ActionExtensionKit`.
- Node is needed (Homebrew `node`): some webpack outputs, such as `Client/Assets/translations-engine.worker.js`,
  aren't checked in. From the repository root: `npm ci --ignore-scripts` (exact versions and integrity hashes from
  `package-lock.json`, no install scripts), then `npm run build`.
- Extension bundle IDs must start with `MOZ_BUNDLE_ID`; `Sticker` and `CredentialProvider` were hard-coded to
  Mozilla's IDs in the Debug configuration and now use `$(MOZ_BUNDLE_ID).Sticker` / `.CredentialProvider`.
- `-skipMacroValidation` stands in for Xcode's one-time "Trust & Enable" prompt for the `ModifiedCopyMacro` package.

## Branding (done for the Fennec configuration)

- Name `Veilryn`, bundle ID `io.github.veilryn.Veilryn` (`Client/Configuration/Fennec.xcconfig`).
- Icon: Veilryn's Icon Composer icon in `Client/Assets/LiquidGlassAppIcons/AppIcon{,_Beta,_Developer}.icon`.
- Mozilla's team ID removed from `Common.xcconfig`; optional `Local.xcconfig` for the owner's.
- Still Firefox: in-app strings ("Firefox"), logos, onboarding, the alternate app icons, the `firefox://` URL
  scheme, Firefox.xcconfig/FirefoxBeta.xcconfig (release configurations), extension bundle IDs. Mozilla's
  trademark policy requires removing Firefox branding before distributing a fork.

## Plan

1. **Fork building and branded** (done 2026-12-03): the Fennec scheme builds and launches in the iPhone 17 simulator
   as "Veilryn" (`io.github.veilryn.Veilryn`, Veilryn icon). Inside it's still Firefox; first-run onboarding asks to
   accept Mozilla's Terms of Use and has telemetry and crash reports on by default.
2. **De-Mozilla for privacy:** remove Glean telemetry, Sentry crash reporting, Nimbus experiments and its remote
   settings fetches, sponsored content (Unified Ads / Merino tiles, Pocket), default search suggestions and any
   other background requests. Decide with the owner what happens to Firefox Account / Sync.
3. **De-brand:** replace Firefox strings, logos and onboarding; release configurations; URL scheme.
4. **Port the blocker** from `swift-app`, wired into firefox-ios's tab and WKWebView configuration code, with the
   Veilryn panel at the address bar's shield.
5. **Extensions runtime (Orion-style)**, in stages:
   - Packages: install `.xpi` (AMO) and `.crx` (Chrome Web Store, CRX3 header stripped) or a local file; parse
     Manifest V2 and V3; unpack to `Application Support/Extensions/<id>/`; a registry of installed extensions with
     their granted permissions. Updates only when the user asks (or an off-by-default toggle), as with filter lists.
   - Extension pages (background page, MV3 service worker emulated in a page, popup, options) load from a custom
     scheme (`veilryn-extension://<uuid>/`) served by a WKURLSchemeHandler from the package, each extension in its
     own WKWebsiteDataStore, with the manifest's CSP.
   - Content scripts and CSS: WKUserScripts in a per-extension WKContentWorld, matched against `matches`,
     `exclude_matches`, `run_at` and `all_frames`, installed per page like the blocker's injection index.
   - `browser.*` / `chrome.*` (promise and callback styles): runtime (messaging, ports, getURL), storage
     (local/session/sync-as-local), tabs, windows, i18n (`_locales`), alarms, scripting (executeScript/insertCSS via
     callAsyncJavaScript in the extension's world), webNavigation (from navigation delegates), cookies
     (WKHTTPCookieStore), contextMenus (link/page long-press menu), notifications (limited),
     declarativeNetRequest (compiled to WKContentRuleList with the blocker's compiler), action/browserAction popup
     (sheet), options_ui. `webRequest` blocking isn't possible on WebKit; observation is partial.
   - Messaging over WKScriptMessageHandlerWithReply per content world; every call checked natively against the
     extension's permissions and host permissions. API surface and argument validation generated from Mozilla's
     WebExtensions JSON schemas (`toolkit/components/extensions/schemas`, MPL-2.0, in the desktop Firefox tree).
   - UI: an Extensions screen (install, enable, permissions, remove) and extension buttons in the menu.
   - Orion's implementation is proprietary; Veilryn's is its own.
