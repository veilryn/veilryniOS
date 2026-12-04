// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import WebKit

extension WKUserContentController {
    /// Replaces the scripts whose source starts with `marker`, keeping every other script.
    /// WebKit can only remove all scripts at once, so the others are added back.
    @MainActor
    func replaceUserScripts(marked marker: String, with scripts: [WKUserScript]) {
        let current = userScripts
        let others = current.filter { !$0.source.hasPrefix(marker) }
        guard others.count != current.count || !scripts.isEmpty else { return }
        removeAllUserScripts()
        // WebKit keeps web extensions' content scripts through removeAllUserScripts; re-adding them would duplicate them.
        let kept = Set(userScripts.map(ObjectIdentifier.init))
        others.filter { !kept.contains(ObjectIdentifier($0)) }.forEach(addUserScript)
        scripts.forEach(addUserScript)
    }
}
