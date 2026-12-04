/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at https://mozilla.org/MPL/2.0/. */

// Veilryn's adapter around Consent-O-Matic's engine (engine/, MIT, unmodified),
// the iOS counterpart of desktop's consent content script. Runs in Veilryn's
// isolated content world, after the engine's classes. Settings and the bundled
// rules come from the app; nothing is fetched.

(async () => {
  const bridge = window.webkit.messageHandlers.veilrynConsent;
  const isTop = window === window.top;
  const report = (state, cmp) =>
    bridge.postMessage({ type: "status", state, cmp: cmp || "", top: isTop }).catch(() => {});

  if (document.contentType !== "text/html") return;
  const settings = await bridge.postMessage({ type: "settings" });
  if (!settings || !settings.active) return;
  if (isTop) report("searching");

  const rules = JSON.parse(settings.rules);
  delete rules.$source;
  delete rules.$schema;

  // Consent-O-Matic's content.scss rule for banners it hides while working.
  const style = document.createElement("style");
  style.textContent = ".ConsentOMatic-CMP-Hider { opacity: 0 !important; }";
  document.documentElement.appendChild(style);

  ConsentEngine.debugValues = {
    clickDelay: false, skipSubmit: false, paintMatchers: false, debugClicks: false,
    alwaysForceRulesUpdate: false, skipHideMethod: false, debugLog: false, debugRules: false,
    debugTranslations: false, skipSubmitConfirmation: false, dontHideProgressDialog: false,
    skipOpenMethod: false,
  };
  ConsentEngine.generalSettings = { hideInsteadOfPIP: true };
  ConsentEngine.topFrameUrl = settings.host;
  window.consentScrollBehaviours = {};

  // Without the engine's on-page progress overlay: the panel shows the status.
  class VeilrynConsentEngine extends ConsentEngine {
    showProgressDialog() {}
    updateProgress() {}
    hideProgressDialog() {}
  }

  const engine = new VeilrynConsentEngine(rules, settings.consentTypes, async (evt) => {
    if (evt.handled) {
      // "Handled" means the steps ran; only claim success if the banner is gone.
      await new Promise((r) => setTimeout(r, 1500));
      const cmp = engine.cmps.find((c) => c.name === evt.cmpName);
      let stillShowing = true;
      try { stillShowing = !!cmp && cmp.detect() && cmp.isShowing(); } catch (e) {}
      report(stillShowing ? "needs" : "handled", evt.cmpName);
    } else if (evt.error) {
      report("error", (engine.currentCMP && engine.currentCMP.name) || [...engine.triedCMPs].pop());
    } else {
      report("none");
    }
  });
  ConsentEngine.singleton = engine;
})().catch(() => {
  window.webkit.messageHandlers.veilrynConsent
    .postMessage({ type: "status", state: "error", cmp: "", top: window === window.top }).catch(() => {});
});
