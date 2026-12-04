# Plan: replace the Shard's three dots with Veilryn's all-in-one panel

For: Claude Haiku 5.5. Follow the steps in order. Don't improvise or "improve" the code.
Time needed: about 30 minutes, mostly builds.

**Tested 2026-12-03:** the files in `veilryn/docs/all-in-one-menu/` were applied to this repository and the app
built. In the iPhone 17 simulator, on google.com, the new button opened the panel, the old menu's items appeared in
it, and Settings opened from the footer. The changes were then removed again so you can apply them. **Not tapped:**
the other buttons and switches, the ring, "Forget this site", the homepage, private tabs, unit tests (section 3
covers them). One caption was shortened after the test.

## 0. Rules (read first)

- Work in `~/veilryniOS`. Read `CLAUDE.md` and `veilryn/docs/ios-plan.md`.
- **Commit only if the owner asks.** Never push. Commits are `Veilryn <veilryn@users.noreply.github.com>`, UTC dates.
- The working tree already holds uncommitted "Shard bottom bar" work. **Never** run `git checkout .`,
  `git reset`, `git stash` or `git clean`. To undo your own step, undo only the files that step names.
- No network requests the user didn't cause. Don't add packages.
- Never use the "Aquire" font (non-commercial licence). Veilryn's font is `VeilrynFont` (Chakra Petch).
- A control that can't work yet is shown **disabled with the reason**. Never fake a feature.

## 1. What you are building

The desktop panel (`veilryn` repo: `privacy/modules/VeilrynPanel.sys.mjs`, `privacy/panel/panel.css`), as an iOS
bottom sheet. Its button is the desktop's ring-and-V icon, where the three dots are now.

| Panel section (top to bottom) | Contents | Where the old menu item went |
|---|---|---|
| Close (X), "make default" banner | banner only until dismissed | same banner |
| Ring (8 protections) | trackers blocked on this tab, site name; tap = site protections | old "Protections" header |
| This site | Desktop Site and Website Dark Mode switches; Ad blocking, Clean links, Consent (disabled) | old rows |
| Filter preset | Basic / Balanced / Strict / Custom (disabled until the blocker is ported) | new |
| Page (hidden on the homepage) | Bookmark, Find in Page, Summarize, Zoom, Translate, Reader, Shortcuts, Save as PDF, Print, Share, Report Broken Site: whichever Firefox offers for the page | old rows and "More" (no "More" now) |
| Library | Bookmarks, History, Downloads, Passwords | old bottom row |
| Site data | Permissions, Canvas, Consent choices, Dark mode settings (disabled); Forget this site… (works) | new |
| Footer | **Reset site** (asks first; clears desktop mode and the ad-blocking allow-list for the site, then reloads), **Settings** | Settings, see note |

**Note on Settings:** the privacy commit (`0aa3731`) removed the menu's account section, and the Settings row was in
that same section. So today the menu has **no way to open Settings**. The panel's footer brings it back.

### How it works (why so little code changes)

- The old menu's items still come from `MainMenuConfigurationUtility`. The new controller asks it for the
  **expanded** list and the panel draws whatever it returns. Each button runs that item's own `action`, so every
  behaviour (and Firefox's feature flags) is kept without rewriting it.
- `MainMenuViewController` keeps its name, `init` and Redux wiring, so `MainMenuCoordinator` and its tests don't change.
- The views live in the `MenuKit` package, which picks up new files by folder: **no Xcode project file edits.**

## 2. Steps

Set up once per terminal:

```bash
cd ~/veilryniOS
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
git status --short > /tmp/before.txt
```

### Step 1: check that nothing moved

```bash
grep -c "let menuIcon = StandardImageIdentifiers.Large.moreHorizontalRound" firefox-ios/Client/Frontend/Browser/Toolbars/Redux/BrowserActionsBuilder.swift
```

Expected: `1`. Then:

```bash
git status --short firefox-ios/Client/Frontend/Browser/MainMenu BrowserKit/Sources/MenuKit
```

Expected: no output. If either check fails, stop and tell the owner what differs.

### Step 2: add the panel views to MenuKit

```bash
mkdir -p BrowserKit/Sources/MenuKit/Veilryn
cp veilryn/docs/all-in-one-menu/VeilrynPanelShapes.swift veilryn/docs/all-in-one-menu/VeilrynPanelModel.swift veilryn/docs/all-in-one-menu/VeilrynPanelView.swift veilryn/docs/all-in-one-menu/VeilrynForgetView.swift BrowserKit/Sources/MenuKit/Veilryn/
```

What they are: `Shapes` (cut-corner shape, colours, font), `Model` (what the panel shows and its callbacks),
`View` (the panel), `ForgetView` (Forget this site, using `WKWebsiteDataStore`).

### Step 3: switch the menu controller to the panel

```bash
cp veilryn/docs/all-in-one-menu/MainMenuViewController.swift firefox-ios/Client/Frontend/Browser/MainMenu/Views/MainMenuViewController.swift
```

This replaces the whole file on purpose (747 lines become about 200).

### Step 4: add the button icon

```bash
mkdir -p firefox-ios/Client/Assets/Images.xcassets/veilrynPanelButton.imageset
cp veilryn/docs/all-in-one-menu/veilrynPanelButton.svg firefox-ios/Client/Assets/Images.xcassets/veilrynPanelButton.imageset/veilrynPanelButton.svg
cp veilryn/docs/all-in-one-menu/veilrynPanelButton.Contents.json firefox-ios/Client/Assets/Images.xcassets/veilrynPanelButton.imageset/Contents.json
```

### Step 5: put the icon where the three dots are

In `firefox-ios/Client/Frontend/Browser/Toolbars/Redux/BrowserActionsBuilder.swift`, change this one line:

```swift
        let menuIcon = StandardImageIdentifiers.Large.moreHorizontalRound
```

to:

```swift
        let menuIcon = "veilrynPanelButton"
```

Change nothing else there. The button's action and accessibility identifier stay the same.

### Step 6: build (run in the background; first time can take 10 minutes)

```bash
cd ~/veilryniOS/firefox-ios && xcodebuild -project Client.xcodeproj -scheme Fennec -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath /tmp/veilryn-dd -skipMacroValidation -skipPackagePluginValidation CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build > /tmp/veilryn-build.log 2>&1; echo EXIT $?; grep -E "error:|BUILD (SUCCEEDED|FAILED)" /tmp/veilryn-build.log | sort -u | head -20
```

Expected: `EXIT 0` and `BUILD SUCCEEDED`. Don't pass `-configuration`.

If it fails:

| Error mentions | Do this |
|---|---|
| `cannot find 'VeilrynPanelStore' in scope` | Step 2 files are in the wrong folder |
| `cannot find 'VeilrynColors'` / `VeilrynFont` | The Shard/theming work is missing: tell the owner |
| a type or member in `MainMenuViewController.swift` | Upstream names changed: read the real declaration, fix only that line, report it |

### Step 7: run it

```bash
xcrun simctl boot "iPhone 17" 2>/dev/null; xcrun simctl terminate booted io.github.veilryn.Veilryn 2>/dev/null; xcrun simctl install booted /tmp/veilryn-dd/Build/Products/Debug-iphonesimulator/Client.app && xcrun simctl launch booted io.github.veilryn.Veilryn
```

Use the simulator tools (`attach`, `screenshot`, `tap`). The app takes several seconds to launch and the panel a
second to open: take a second screenshot before deciding a tap failed.

## 3. Checklist (do every line, note pass or fail)

On a website (for example `en.wikipedia.org`):

- [ ] The Shard shows the ring-and-V icon, not three dots; Back, Forward, address, Reload and Tabs unchanged.
- [ ] Tapping it opens the panel; the site name is under the ring; swiping up reaches the footer.
- [ ] Close (X) closes it. Swiping it down closes it, and it opens again afterwards.
- [ ] Tapping the ring opens Firefox's site protections sheet.
- [ ] Desktop Site: tap, panel closes, page reloads; reopen: the switch reads On.
- [ ] Website Dark Mode: tap toggles the page's darkness; reopen: the switch matches.
- [ ] Bookmark Page shows a toast; reopen: it reads Edit Bookmark.
- [ ] Find in Page, Page Zoom, Share, Print, Save as PDF each open their usual UI.
- [ ] Add to Shortcuts, then reopen: it reads Remove from Shortcuts.
- [ ] Bookmarks, History, Downloads, Passwords each open (Passwords may ask for the device passcode).
- [ ] Settings (footer) opens Settings.
- [ ] Forget this site: pick all, Forget, confirm; a result message appears. Back arrow returns to the menu.
- [ ] The default-browser banner's X removes it, and it stays gone after reopening.

On the homepage (new tab):

- [ ] Panel opens; ring says "Start page"; no "Page" section; Library works; Forget this site is greyed out.

In a private tab:

- [ ] Panel opens and Forget this site doesn't crash.

## 4. Optional: existing unit tests (slow; background)

```bash
cd ~/veilryniOS/firefox-ios && xcodebuild test -project Client.xcodeproj -scheme Fennec -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath /tmp/veilryn-dd -skipMacroValidation -skipPackagePluginValidation CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= -only-testing:ClientTests/MainMenuViewControllerTests -only-testing:ClientTests/MainMenuCoordinatorTests > /tmp/veilryn-test.log 2>&1; echo EXIT $?; grep -E "error:|Test Suite .*(passed|failed)|TEST (SUCCEEDED|FAILED)" /tmp/veilryn-test.log | tail -20
```

If the test target doesn't build for reasons outside the menu (earlier Veilryn changes), report it; don't fix it here.

## 5. Document it

Add this bullet to `veilryn/docs/ios-plan.md`, in the Branding section after the Shard bullet:

```markdown
- **All-in-one panel:** the Shard's menu button (ring-and-V icon) opens Veilryn's panel
  (`BrowserKit/Sources/MenuKit/Veilryn/`), modelled on desktop. `MainMenuViewController` feeds it from Redux; page
  and library buttons are `MainMenuConfigurationUtility`'s expanded items. Settings is in the footer. Disabled until
  built: ad blocking and filter presets (stage 4), link cleaning, consent, permissions, canvas, dark mode settings,
  reset site.
```

## 6. Done means

The build succeeds, every checklist line is marked, the doc bullet is added, and nothing is committed. Report to the
owner: what passed, what failed, anything not tested. `git status --short` should differ from `/tmp/before.txt` only
by: `BrowserKit/Sources/MenuKit/Veilryn/`, the `veilrynPanelButton.imageset` folder, `MainMenuViewController.swift`,
`BrowserActionsBuilder.swift` (and `ios-plan.md` was already listed).

## 7. Not in this plan (don't start these)

- Real ad blocking, presets, picker/zapper/logger: port the blocker from branch `swift-app` (ios-plan stage 4).
- Permissions, canvas, consent, link cleaning, reset site, desktop's two-column side panels.
- Deleting the now-unused MenuKit table views (keep upstream merges small).
- Mozilla's own ad blocker flag is hard-coded on in `NimbusFeatureFlagLayer.swift`: a separate task.
