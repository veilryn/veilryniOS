# Extensions on Veilryn for iOS: research

Researched 2026-12-04. Goal: run Chrome and Firefox extensions in Veilryn for iOS at least as well as Orion does.

## Summary

- **Orion reimplemented the WebExtensions API itself** on top of WebKit, since 2022. Its code is proprietary and
  Kagi publishes no technical write-up; what's known comes from its help pages and release notes (below).
- **Apple now ships that runtime in WebKit.** iOS 18.4 added `WKWebExtension`, `WKWebExtensionContext` and
  `WKWebExtensionController` for any app that embeds `WKWebView`. Safari uses the same WebKit extension code.
  It loads an unpacked folder or a ZIP with a `manifest.json`, so Chrome and Firefox packages work after unwrapping.
- **Tested in our build:** a Manifest V3 extension loaded through Apple's runtime in the iPhone 17 simulator
  (iOS 27.2 SDK). Its content script ran, `storage.local` worked, and `runtime.sendMessage` reached its background
  script and got a reply. A background **service worker** failed to start (see Findings), so packages need a small
  rewrite at install.
- **Recommendation: build on `WKWebExtension`, plus a Veilryn compatibility layer.** That gets most of the API from
  WebKit natively and leaves the effort for the parts no WKWebView browser gets for free: the install pipeline,
  the tab/window bridge, the permission UI and polyfills for missing APIs. Orion's own route, a JavaScript runtime
  written from scratch, is still possible but is years of work Apple has now done.
- **Decided (2026-12-04):** keep the iOS 15 deployment target; extensions are available on iOS 18.4 and later only
  (`@available(iOS 18.4, *)`). Code: `BrowserKit/Sources/Common/Extensions/VeilrynExtensions.swift`.

## How Orion does it

From Kagi's [iOS extension page](https://help.kagi.com/orion/browser-extensions/ios-ipados-extensions.html),
[technical page](https://help.kagi.com/orion/misc/technical.html) and
[iOS release notes](https://cdn.kagi.com/updates/orion-iOS-release-notes.html):

- **Engine:** WebKit, as every iOS browser must use. Kagi says it ported the WebExtension APIs onto WebKit. It
  doesn't say how; the release notes imply background pages, options pages and content scripts with their own
  `chrome` object. Orion's iOS extensions date from 2022, before Apple's API existed, so they're Orion's own code.
- **Installing:** a Settings switch turns extensions on (still called beta). Extensions install with one tap from
  the Chrome Web Store and Firefox Add-ons pages, from a file, or from a curated list (added October 2025).
- **APIs:** Kagi aims for every API Apple allows on iOS and links a spreadsheet of supported APIs. The release notes
  mention `storage` (including `session`), `tabs`, `windows`, `runtime` (messaging, ports, `onInstalled`), `i18n`,
  `action` / `browserAction`, `scripting`, `contextMenus`, `cookies`, `downloads`, `history`, `sessions`,
  `notifications`, partial `webNavigation`, and partial `webRequest` (frame loads only, no redirects or header
  changes).
- **Not supported:** Safari extensions. Kagi says Apple's Safari extension APIs are closed to other browsers.
- **Rough edges in 2025–26, from Orion's own bug lists:** background `fetch` failing, `storage.onChanged` not
  firing, options pages failing on iPad, private tabs reported as not incognito, Chrome Web Store installs breaking
  after store changes, 1Password not working.

## Ways Veilryn could do it

### A. Apple's `WKWebExtension` runtime (iOS 18.4+)

What WebKit provides, from the iOS SDK headers and WebKit's source:

- **Loading:** `WKWebExtension(resourceBaseURL:)` takes a folder or a ZIP. It exposes the manifest, its errors,
  icons, requested and optional permissions, host patterns, and whether the package has background content,
  content scripts, an options page, a new-tab page, commands, or declarativeNetRequest rules.
- **Per-extension state:** `WKWebExtensionContext` holds granted and denied permissions (with optional expiry),
  the `webkit-extension://` base URL, `inspectable` for Web Inspector, `hasAccessToPrivateData` for private tabs,
  and `unsupportedAPIs` to hide functions from an extension.
- **Wiring:** one `WKWebExtensionController` is set as `webViewConfiguration.webExtensionController` on every tab,
  before the web view is created. Its configuration can be persistent, with its own data store.
- **API namespaces implemented in WebKit:** action, alarms, bookmarks, commands, cookies, declarativeNetRequest,
  devtools, i18n, menus/contextMenus, notifications, offscreen, permissions, runtime (messaging and ports),
  scripting, sidePanel/sidebarAction, storage, tabs, webNavigation, webRequest, windows
  ([WebKit source](https://github.com/WebKit/WebKit/tree/main/Source/WebKit/WebProcess/Extensions/Interfaces)).
  `webRequest` is listed, but WebKit can't block requests this way; blocking goes through declarativeNetRequest.
- **What the app must provide:**
  - Objects for its tabs (`WKWebExtensionTab`: web view, URL, title, window, select, close, reload, mute, zoom,
    reader mode…) and windows (`WKWebExtensionWindow`), and the events: `didOpenTab`, `didCloseTab`,
    `didActivateTab`, `didChangeTabProperties`, `didOpenWindow`…
  - A delegate that opens tabs and windows, shows the options page and the action popup, asks the user for
    permissions and site access, and handles native messaging.

**Spike result (iPhone 17 simulator, iOS 27.2):**

| Check | Result |
|---|---|
| Load an unpacked MV3 package | Works |
| Content script on a matching page | Runs |
| `chrome.storage.local` set/get from a content script | Works |
| `runtime.sendMessage` to a `background.scripts` (event page) background | Reply received |
| Same with a `background.service_worker` background | Fails: "TypeError: undefined is not an object", no reply |
| `sendMessage` before the app registered its tab with the controller | Fails: "Tab not found" |

Most Chrome MV3 extensions declare a service worker. The fix at install is to rewrite
`"service_worker": "x.js"` to `"scripts": ["x.js"]` when the script isn't a module; Safari accepts that form for
MV3. It may also be a setup problem on our side (for example, a non-persistent controller), and is worth one more
look before relying on the rewrite.

Strengths: native speed; Apple maintains the core API surface, and it improves with each iOS release;
declarativeNetRequest compiles to WebKit content rules like the blocker; extension pages are isolated by WebKit.
Weaknesses: iOS 18.4 minimum; gaps or bugs in WebKit can only be worked around, not fixed; no blocking
`webRequest` (true of every iOS browser).

### B. Our own runtime (Orion's route; the current `ios-plan.md` design)

A JavaScript `browser` / `chrome` implementation injected with `WKUserScript` into per-extension
`WKContentWorld`s, extension pages served by a `WKURLSchemeHandler`, and every call bridged to Swift through
`WKScriptMessageHandlerWithReply`.

Strengths: works on iOS 15; full control, so any API can be added or fixed.
Weaknesses: we'd re-implement what WebKit now ships (tabs, runtime messaging, ports, storage, scripting, DNR,
action popups); hard parts like extension-page isolation and `web_accessible_resources` are already solved in
WebKit; a long maintenance burden as Chrome evolves. Orion's bug lists show the cost.

### C. Hybrid: `WKWebExtension` core + Veilryn layer (recommended)

Use A as the engine and add what makes it better than Orion:

1. **Install pipeline:** Chrome Web Store (`.crx`: strip the CRX3 header to get the ZIP), Firefox Add-ons (`.xpi`
   is a ZIP), or a file. Validate, then rewrite the manifest where needed (service worker → event page,
   Firefox `browser_specific_settings`, MV2 `browser_action` → `action` if WebKit needs it), and unpack to
   `Application Support/Extensions/<id>/`. Downloads happen only when the user installs; updates only on request
   or with an off-by-default switch, as with filter lists.
2. **Compatibility shims:** for APIs WebKit lacks (for example `downloads`, `history`, `sessions`, `identity`),
   either polyfill them in JavaScript added to the package at install, or hide them with `unsupportedAPIs` so
   extensions take their fallback paths. Which ones matter should come from testing popular extensions.
3. **Tab/window bridge:** adapt firefox-ios's `Tab` and `TabManager` to `WKWebExtensionTab` / `WKWebExtensionWindow`
   and send the controller tab events. Private tabs need their own `WKUserContentController`, and extensions see
   them only if the user allows it.
4. **UI in the Veilryn panel:** extension buttons and popups (sheets), per-site access ("on this site / on click /
   everywhere"), permission prompts, an Extensions screen (install, enable, permissions, options, remove).
5. **Veilryn's own features stay native:** the ad blocker, clean links and consent don't need to become extensions.
   uBlock Origin itself can't run fully on any iOS browser (no blocking `webRequest`); Veilryn's blocker already
   covers it.

### D. Safari Web Extensions

Not possible. They run only in Safari, and Kagi confirms other browsers can't host them.

### E. A different browser engine

Apple allows non-WebKit engines only in the EU, through BrowserEngineKit, with special entitlements. A Gecko build
could in principle run Firefox's real extension system, but it's EU-only, an enormous project, and outside
Veilryn's firefox-ios base. I didn't verify Apple's current terms for this; it isn't a practical route.

## App Store

Apple's guideline 2.5.2 forbids downloading code that changes an app's features after review. Orion ships Chrome and
Firefox extensions on the App Store, so in practice Apple has accepted extensions in a browser. I found no Apple
statement that guarantees it, so App Review remains a risk to plan for (for example, keep extensions off by default).

## Privacy notes

- Installing from a store is a request the user causes; nothing should be fetched in the background.
- Extensions make their own network requests. The Extensions screen should say so, and an extension's site access
  should start at "when clicked" unless the user widens it.
- Extension storage goes in its own data store, removable per extension.

## Suggested stages

1. Decide the iOS minimum (18.4 vs keep 15 with extensions on 18.4+).
2. Controller + tab/window bridge + one hard-coded test extension in the app.
3. Install from file and from the Chrome Web Store / Firefox Add-ons pages, with the manifest rewriter.
   Done 2026-12-04 (`ExtensionPackage.swift`): CRX2/3 and ZIP unpacking, `service_worker` → `scripts`, and
   `persistent: false` (iOS refuses persistent backgrounds, and MV2 is persistent by default). Dark Reader (Firefox)
   and uBlock Origin Lite (Chrome, module service worker) install and load.
4. Panel UI: action buttons, popups, permissions, Extensions screen.
5. Compatibility testing against popular extensions (Dark Reader, Bitwarden, 1Password, SponsorBlock, Violentmonkey,
   Return YouTube Dislike…), adding shims where they fail.

## What other browsers learned (2026-12-04)

Orion itself wasn't decompiled. These findings come from Kagi's public API list and from open-source browsers
that use `WKWebExtension`:
- [Floorp for iOS](https://github.com/Floorp-Projects/floorp-ios): a firefox-ios fork like Veilryn, MPL-2.0.
  Its design notes are `docs/floorp-ios-wkwebextension-native-replacement-design.md` and
  `docs/app-review-notes-native-webextensions.md`.
- [Lilo](https://github.com/Alexays/Lilo): a macOS browser, MIT. It keeps a register of over 100 WebKit gaps, each
  with a test, in `docs/WEBKIT-GAPS.md`.
- [DuckDuckGo](https://github.com/duckduckgo/apple-browsers): Apache-2.0, `SharedPackages/WebExtensions`.

### Orion's API list

The list is [Kagi's sheet](https://docs.google.com/spreadsheets/d/14IgSRVop4psUTgtLZlvYJYrAArhvL3WvRlUdzdQbIoQ),
read in part. It shows Orion runs its own runtime, not WebKit's:
- **Supported on iOS but missing from WebKit:** `downloads`, `history`, `sessions` (partial), `contextualIdentities`
  and `identity`.
- **Blocking `webRequest`:** partial support.
- **`declarativeNetRequest`:** no support at all, where WebKit has it natively.
- **No support:** native messaging and `commands.onCommand`.

So Veilryn starts ahead on DNR and on page isolation. To match Orion's coverage, it needs to add the missing
namespaces itself; Lilo's `GapAPI` bridge handlers are a model for that.

### Lessons that change our design

1. **App Review.** Floorp's builds deliberately have "no arbitrary ZIP, XPI, CRX, URL or extension-store
   installation path". They ship only reviewed, patched, bundled packages, citing guideline 2.5.2. Orion ships
   store installs on the App Store. Veilryn's stage 3 follows Orion, which is a product risk to decide on
   (for example, extensions off by default with a Settings switch, as Orion does).
2. **Extension pages need their own web views.** Popups, options pages, and extension URLs opened with
   `tabs.create` must load in a web view made from `context.webViewConfiguration`. They can't load in a normal
   tab's web view, and normal URLs can't load in theirs. Floorp swaps a tab between a website web view and an
   extension web view, with its own history across the two. This is the core of stage 4.
3. **Popups and private tabs.** WebKit's `action.popupWebView` and `popupViewController` use the controller's
   persistent data store, seen on iOS 26.5. Floorp builds its own popup web view for private tabs.
4. **Backgrounds don't wake on navigation.** After idling, Dark Reader's background doesn't wake for a new page.
   Floorp calls `context.loadBackgroundContent` before each main-frame http(s) navigation: Dark Reader waits up to
   3 s and then lets the page load anyway; uBO Lite waits up to 90 s and blocks the page if not ready.
   Veilryn wakes them at each main-frame load without waiting (`pageWillLoad`).
5. **No unload and reload in the same process.** WebKit can't reliably unload and reload the same extension
   identity within one process. Floorp defers re-enable and update to the next cold launch.
   Veilryn does the same: an update or re-enable of an extension that already ran waits for the next launch (fixed 2026-12-04).
6. **Uninstall order.** Unload the context first, then fetch its data record and remove the persistent types
   (`.local` and `.synchronized`; `.session` dies with the unload). Veilryn's `remove(id:)` now does the same (fixed 2026-12-04).
7. **Private browsing.** Floorp uses one controller for normal and private tabs, with a per-extension
   `hasAccessToPrivateData` switch, off by default. It exposes two logical windows (normal and private), because
   WebKit caches `isPrivate` per window. Veilryn's simpler rule (no controller on private tabs) is safe;
   per-extension private access can come later.
8. **Permissions aren't saved by WebKit.** Store grants and denials, with their expiry dates, and restore them
   before `controller.load`. Block native messaging with `unsupportedAPIs`. Leave unimplemented tab methods out
   rather than writing no-ops, so WebKit can detect what's missing.
9. **`removeAllUserScripts` (Lilo gap 24).** On macOS it removes extension content scripts for good. On iOS 27.2 they survive, and run once: `ExtensionScriptSwapTests` checks this and will fail if WebKit changes.
10. **WebKit timing quirks.** WebKit takes a context loaded within 5 s of the controller's creation for a launch
    restore, so it fires `onStartup` instead of `onInstalled` (Lilo gap 7). Workers unload 30 s after their last
    event, even while a reply is still owed (gap 107).
11. **uBlock Origin Lite.** Floorp requires iOS 26 for it, because of how older WebKit ranks DNR `allow`
    rules. They use its Safari build, with the `safari-web-extension` scheme registered through
    `MatchPattern.registerCustomURLScheme`. Its first ruleset compile can take up to 4 minutes.
12. **Storage reliability.** Floorp's Dark Reader patch retries storage writes that fail with "unknown error"
    and reads values back after writing. Lilo also lists storage reads that miss writes still in flight.

### Orion comparison checklist

Fill in on a device: Orion can't be installed in the simulator. For each extension, record the store it came from
and, for each browser, whether it installs, its content script works, and its popup and options open.

| Extension | Store | Why it's on the list | Orion | Veilryn |
|---|---|---|---|---|
| Dark Reader | Firefox | Popup, storage, idle background | | |
| uBlock Origin Lite | Chrome | DNR, module service worker, dashboard tab | | |
| Bitwarden | Chrome | Popup-heavy, worker caching, autofill | | |
| 1Password | Chrome | Native messaging, passkeys | | |
| SponsorBlock | Firefox | YouTube content script, options page | | |
| Return YouTube Dislike | Chrome | Content script plus fetch | | |
| Violentmonkey | Firefox | `userScripts`, dashboard tab | | |
| Privacy Badger | Firefox | `webRequest` blocking, storage | | |
| Video Speed Controller | Chrome | Keyboard shortcuts, `commands` | | |
| Google Translate | Chrome | Context menu, popup | | |
| LocalCDN | Firefox | `webRequest` redirects | | |
| Grammarly | Chrome | Heavy content script, sign-in | | |

## Sources

- Kagi: [Orion iOS extensions](https://help.kagi.com/orion/browser-extensions/ios-ipados-extensions.html),
  [technical information](https://help.kagi.com/orion/misc/technical.html),
  [iOS release notes](https://cdn.kagi.com/updates/orion-iOS-release-notes.html), [Orion 1.0 blog](https://blog.kagi.com/orion)
- WebKit: iOS SDK headers `WKWebExtension*.h` (Xcode 27.2), and the
  [WebExtension interfaces](https://github.com/WebKit/WebKit/tree/main/Source/WebKit/WebProcess/Extensions/Interfaces)
  and [Cocoa implementation](https://github.com/WebKit/WebKit/tree/main/Source/WebKit/UIProcess/Extensions/Cocoa)
- Apps using `WKWebExtension`: [ChromaRSS](https://github.com/Kitatine/ChromaRSS),
  [agent-browser PR](https://github.com/griffinwork40/agent-browser/pull/37),
  [Crest issue](https://github.com/crest-browser/Crest/issues/682)
- Apple: [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)

## On-device evidence from Orion 1.5.8 (2026-12-04)

Extracted Orion's data container from an unencrypted backup of an iPhone (iOS 27.2.1) in
`~/Downloads/orion-analysis/orion-data/` (146 MB; delete after use — it contains other app data too). Two AMO-signed
MV2 extensions were installed, and Orion's own storage around them.

**What the data container shows Orion does:**

- **Its own extension store format.** `Application Support/Orion/Extensions/<sha>/<unpacked addon>/`, one folder per
  extension, with `extensions.plist` as the registry: per extension `active`, `permissions` (granted subset),
  `enabledRulesetIds`, `store_type` (`firefox`), `store_id`, `uninstall_url`, and `preferWebKitExtensionAPI` (false
  for both installed addons) — the flag implies Orion can serve its native API dialect or Apple's WebKit one
  per extension. `allow_web_extensions` also exists per site in `website_settings.plist` (site-granted, like
  Safari's per-site permission).
- **uBlock Origin 1.76.4 runs with blocking semantics** (`webRequest`, `webRequestBlocking`, `dns`, `privacy`,
  `unlimitedStorage`, `menus`, `publicSuffix` all requested; stored runtime state showed 10 live filter lists,
  lz4-compiled caches and `requestStats`). uBO's own glue (`vapi-*.js`) then reveals the **dialect Orion serves:
  extensions see `moz-extension://` origins and Firefox flavour** (uBO's detector keyed off the extension origin
  scheme classifies Orion's host as Firefox; MV2 `browser.*` with callbacks works). Orion therefore implements
  Firefox's MV2 surface — background *pages* (both addons use `background.page`, no service workers), `tabs.
  executeScript`/`insertCSS`, `browser.privacy`, `contextMenus` — apparently shimmed on top of WebKit.
- **Its own content-blocker separately from extensions.** `ContentRules/ContentRuleList-{easyList,easyPrivacy,
  adguardBaseSpecific,userFilters}` are precompiled WKContentRuleList blobs (16–28 MB each; uBO's LZ4 caches are
  separate). Orion thus splits "content blocker" (WebKit rule lists, its own UI) from "extensions" (their MV2
  runtime). `DNRContentRules/` also exists for extension-supplied declarativeNetRequest rules.
- **Chromium-style plumbing, Firefox-style API.** Extension local storage lives under
  `Local Storage/Extensions/<id>/` as a SQLite `STORAGE(KEY, OBJECT)` table; per-extension state as
  `Extension State/<id>.plist` (contextMenus entries etc.). Prefs: `AllowChromeWebExtensions` and
  `AllowFirefoxWebExtensions` toggles, store installs keep AMO signature verification (`META-INF/mozilla.rsa`
  verified against Mozilla's AMO production CA).
- **Lesson for Veilryn:** the split matches our plan — WebKit `WKContentRuleList` cache for blocker lists, own
  registry of unpacked extensions, per-site extension grants. Two deltas to adopt: (1) serve extensions a
  Firefox-compatible MV2 surface (`moz-extension://`-equivalent origin + `browser.*` callback API) since the
  biggest addons (uBO, Dark Reader) are Firefox MV2 and check their origin scheme; (2) verify AMO signatures on
  install rather than trusting package contents. Where we deliberately differ: skip `webRequestBlocking`
  fidelity beyond what WebKit allows, and prefer `preferWebKitExtensionAPI`-style dual support so WebKit-native
  extensions run unmodified.

## Compatibility status after the parity pass (2026-12-04)

Verified in the simulator against the two oracle addons (uBlock Origin Lite 1.38 MV3 from the Chrome
Web Store; Dark Reader 4.9.110 MV2 AMO-signed), on the `claude/ios-ad-blocking` branch:

- Both install through the panel, verify (AMO chain for Dark Reader), load, persist storage
  (uBO Lite: 19 `storage.local` keys incl. live rulesetConfig; DNR rule DBs compiled), and their
  action popups run interactively with live badges.
- `browser.tabs.*` breadth: the tab adapter now answers WebKit's full optional protocol — zoom,
  mute/audio-playing, size, snapshots, duplicate, selection, reader-mode stubs, pending URL — so
  `tabs.zoom/mute/captureVisibleTab/duplicate` namespaces light up for extensions. `Tab` conforms
  with coarse media state until playback observers exist.
- `browser.downloads.*`: WebKit has no implementation on iOS, so a polyfill bridge
  (`BrowserKit/Sources/Common/Extensions/DownloadsPolyfill.swift`) is injected into the shared
  extension web view template. It implements `download/search/pause/resume/cancel/erase` plus
  `onCreated/onChanged/onErased` per Mozilla's schema, over an ephemeral URLSession writing through
  the app's `ExtensionDownloadSink` (wired to the Downloads screen). Unit-tested; e2e from a
  store addon awaits an extension that calls the API.

`sessions`: `getRecentlyClosed` is backed by a native ring buffer (25, Firefox's cap) fed by real
tab closes through the extensions bridge; `restore` reopens via the tab bridge. `webNavigation`:
per-frame commit/DOMContentLoaded/completed and history-state events dispatch from page lifecycles
(extension contexts), with tab-level pushes arriving over the same bridge channel. Downloads land
in `Documents/Downloads` through `AppExtensionDownloadSink`, which the Downloads panel already
reads — extension-initiated downloads show up in the panel like app-initiated ones.

**Deliberate differences from Orion:** no `<all_urls>` silent downloads without user gesture (privacy
rule), no file-picker "open" (no file viewer on iOS), `pause/resume` best-effort via task suspend,
`webNavigation` frame granularity limited to top frames plus in-page watchers (WebKit gives no
network-layer transition events). Still absent vs Orion's matrix: `proxy`, `find` (neither has iOS
hardware hooks; addons fall back through feature detection).
