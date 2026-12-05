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
- **Extensions:** a WebExtensions runtime on WebKit, aiming at full Chrome/Firefox WebExtension coverage (design below).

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

## Branding (stage 3)

- Name `Veilryn` everywhere: `AppName.shortName`, the English values in `Shared/Strings.swift`, every localized
  `.strings`/`.stringsdict` value (keys untouched) and the Info.plist permission prompts. Mozilla service names
  (Firefox Account, Sync, Suggest, Relay, Monitor, Focus) keep their names, since those are Mozilla's.
- Bundle IDs: `io.github.veilryn.Veilryn` for the Fennec (debug) and Firefox (release) configurations,
  `io.github.veilryn.VeilrynBeta` for beta and staging. App groups and keychain groups in all entitlements match.
  Extension IDs are `$(MOZ_BUNDLE_ID).<Extension>`.
- Mozilla's Apple team (`43AQ936H96`) and its CI provisioning profiles are removed from the project, so the
  owner's team in `Local.xcconfig` applies.
- URL schemes: public `veilryn://`; internal `veilryn-dev` (debug), `veilryn-internal` (release), `veilryn-beta`.
- Art: the Veilryn mark (`branding/source/veilryn-logo.png` from the desktop repo, 512 px) replaces the fox in the
  homepage header, launch screen, onboarding loader and welcome card, share and credential-provider extensions;
  a vector `VEILRYN` wordmark (light weight, wide tracking, as on desktop) replaces the Firefox wordmark. The app
  icon is Veilryn's Icon Composer icon. The alternate (Firefox) app icon picker and its quick action are removed.
- Onboarding: Terms of Use and telemetry screens are gone (stage 2); the sync sign-in cards are disabled.
- **Dark by default:** the app theme is dark (not following the system) and Night Mode, Firefox's Dark Reader
  4.9.89 page darkening, is on for websites; both can be changed in Settings. The launch screen is black.
- **Desktop look:** `BrowserKit/.../Theming/VeilrynColors.swift` holds desktop Veilryn's palette (from
  `veilryn-chrome.css`: black #000/#0A0A0B, panels #141416/#1C1C1F, border #29292E, graphite #38383E, text
  #E6E6E8/#A0A0A5, accent #777980/#B5B6BB). The app runs the Nova design, so `NovaDarkTheme`'s tokens are mapped to
  it (primary buttons silver with dark text, secondary graphite). Onboarding has a flat black gradient instead of
  Firefox's illustrated background, smaller corner radii, fox-free monochrome toolbar and theme icons (vector
  PDFs drawn for Veilryn), and the launch loader fades instead of spinning.
- **Futuristic details from the old Swift app (`swift-app` branch):** Chakra Petch (SIL OFL, bundled in
  `BrowserKit/Sources/Common/Fonts`, registered per process) is the UI font everywhere through
  `DynamicFontHelper.fontForWeight` and `DynamicFont` (italics stay on the system font); the address field is
  chamfered (top-right/bottom-left cut) with a graphite hairline and a faint silver glow (`LocationContainer`);
  the homepage has `VeilrynBackdropView` (silver bloom, fading 32-pt grid, slow scan line, no motion with Reduce
  Motion) and a breathing glow on the logo; the wordmark is Chakra Petch Light. The fox mascot images are the
  Veilryn mark.
- **Bottom bar, the "Shard"** (picked from three prototypes: Command Deck, Shard, Light Rail): one floating
  chamfered island (`ToolbarKit/.../VeilrynShardView.swift`) with a graphite hairline and a silver light sweeping
  around its edge (static with Reduce Motion). It holds back, forward, the address, reload, menu and tabs: the
  address toolbar always gets the navigation and browser actions (`AddressToolbarContainerLens`), the separate
  navigation row is hidden (`BrowserViewController`), no blurred band is drawn behind it, and it stays above the
  home indicator (`BrowserViewControllerLayoutManager`). While typing, only the field and Cancel remain. The share
  button moved out of the address field (it's in the menu); there is no separate new-tab button (tab tray).
  Minimized on scroll, the island hides and the small address pill remains.
- **All-in-one panel:** the Shard's menu button (ring-and-V icon) opens Veilryn's panel
  (`BrowserKit/Sources/MenuKit/Veilryn/`), modelled on desktop. `MainMenuViewController` feeds it from Redux; page
  and library buttons are `MainMenuConfigurationUtility`'s expanded items. Settings is in the footer. Disabled until
  built: ad blocking and filter presets (stage 4), link cleaning, consent, permissions, canvas, dark mode settings,
  reset site is done (clears desktop mode and the ad-blocking allow-list for the site). Plan and checklist: `veilryn/docs/all-in-one-menu-plan.md`.
- **Launch screen gotcha:** iOS caches a launch screen's images per bundle ID and keeps them across reinstalls, so
  the launch image was renamed (`veilrynLaunchLogo`). To check a launch-screen change, reboot the simulator first.
- Still to do: multicolour assets in Firefox colours (e.g. the purple shield on the homepage), the light theme,
  the synced-tabs panel; "Firefox" in comments, identifiers and file names (not user-visible).

## Privacy changes (stage 2)

Goal: the app makes no network requests of its own. The only traffic is what the user causes: pages they open
and searches they run. Changes are kill switches at the source, marked `Veilryn:` in comments, so upstream
merges stay small.

- **Telemetry:** Glean is never initialized (`TelemetryWrapper.setup`), so nothing is recorded or uploaded; no
  installation ping, usage-reporting ping or ads context ID (`AppLaunchUtil`). `glean_parser` still runs at build
  time because generated metrics code is referenced throughout; removing Glean from the build is later work.
- **Crash reports:** Sentry is never started (`BrowserKit/.../SentryWrapper.swift`); MetricKit payloads aren't
  observed.
- **Ad attribution:** SKAdNetwork postbacks are a no-op (`ConversionValueUpdater.swift`).
- **Nimbus:** runs locally only (`Experiments.swift`): experiments are never fetched and Mozilla's bundled
  `initial_experiments.json` isn't applied, so every feature uses the defaults compiled from
  `nimbus-features/*.yaml`. (`NimbusDisabled` isn't an option: feature strings and the onboarding cards' JEXL
  conditions need a Nimbus instance.) The debug-only Experiments screen can still fetch.
- **Feature defaults turned off** in `nimbus-features/` (all channels): Firefox Suggest, trending searches,
  translations (model downloads), hosted summarizer and its App Attest, Quick Answers, VPN, Relay, Terms of
  Service and Terms of Use prompts, Report Broken Site, Wayback Machine, Google Lens, microsurveys, "Sent from
  Firefox", wallpaper engagement.
- **Mozilla's ad blocker is off in code**, not in the YAML: `checkAdBlockerFeature()` and
  `checkAdBlockerBadgeFeature()` in `NimbusFeatureFlagLayer.swift` return false (`Veilryn:`), which hides the
  Browsing setting and the menu badge. The tab blocker uses its Remote Settings list (`ASAdBlockerListFetcher`)
  only when the flag and `PrefsKeys.BlockAds` are both on. Known gap: the safelist and
  clear-data paths (`ContentBlocker+Safelist.swift`, `Clearables.swift`) still call `reloadAdBlockerList()`,
  which can sync Mozilla's list even with the flag off. Not yet guarded.
- **Remote Settings:** no periodic sync (`Profile.remoteSettingsService`); collections such as the search
  configuration use the dumps bundled in application-services.
- **Background fetches removed** from `AppDelegate`: Merino stories, wallpaper metadata, Firefox Suggest ingest.
  The breach list isn't downloaded from Mozilla Monitor.
- **User-facing defaults:** search suggestions, Firefox Suggest (sponsored and not), trending searches, stories
  and sponsored shortcuts are off; the user can turn them on. DuckDuckGo is the default search engine, as on
  desktop.
- **Firefox Account / Sync:** the account row is gone from the main menu and Settings. The Rust account manager
  still starts but makes no requests without an account. Remaining entry points (onboarding sync card, synced
  tabs panel) go with the de-brand stage.
- **Settings:** the data-collection toggles are removed, since nothing is collected.

- **App group:** the Fennec entitlements (app, extensions, credential provider) now use
  `group.io.github.veilryn.Veilryn`, matching the bundle ID. With Mozilla's group the shared container was nil, so
  Nimbus, the onboarding cards and tab storage failed.

Verified 2026-12-03 on a fresh install: 25 s at launch and onboarding, then 90 s of homepage use and a search.
The app process opened no connections except its localhost web server and, during the search, duckduckgo.com
(the site the user opened). Page loads themselves run in WebKit's networking process.

Verify with a fresh install: launch with `SIMCTL_CHILD_CFNETWORK_DIAGNOSTICS=3` and poll the app process's sockets
from the Mac (`lsof -nP -a -p <pid> -i`); the simulator app's process is named `Client`. Hostnames in unified
logs are hashed, so match remote IPs against the resolved Mozilla hosts.

## Plan

1. **Fork building and branded** (done 2026-12-03): the Fennec scheme builds and launches in the iPhone 17 simulator
   as "Veilryn" (`io.github.veilryn.Veilryn`, Veilryn icon). Inside it's still Firefox; first-run onboarding asks to
   accept Mozilla's Terms of Use and has telemetry and crash reports on by default.
2. **De-Mozilla for privacy:** remove Glean telemetry, Sentry crash reporting, Nimbus experiments and its remote
   settings fetches, sponsored content (Unified Ads / Merino tiles, Pocket), default search suggestions and any
   other background requests. Decide with the owner what happens to Firefox Account / Sync.
3. **De-brand** (done 2026-12-03, see Branding): strings, logos, onboarding, release configurations, URL
   schemes; dark by default.
4. **Port the blocker** from `swift-app`, wired into firefox-ios's tab and WKWebView configuration code, with the
   Veilryn panel at the address bar's shield.
5. **Extensions runtime**, in stages. Superseded in part by `ios-extensions-research.md`
   (2026-12-04), which recommends building on WebKit's own `WKWebExtension` runtime (iOS 18.4+) instead:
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
   - Veilryn's implementation is its own, built from the public WebExtension schemas and Apple's
     runtime, deliberately restructured from any incumbent's approach.
