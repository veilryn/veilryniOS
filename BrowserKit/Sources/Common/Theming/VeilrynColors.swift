// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import UIKit

/// Veilryn's monochrome palette, the same values as desktop Veilryn's `veilryn-chrome.css` (section 1).
/// Like `FXColors`, only themes should use these.
public enum VeilrynColors {
    public static let bgMain = UIColor(rgb: 0x000000)
    public static let bgPrimary = UIColor(rgb: 0x0A0A0B)
    public static let bgToolbar = UIColor(rgb: 0x101012)
    public static let bgPanel = UIColor(rgb: 0x141416)
    public static let bgElevated = UIColor(rgb: 0x1C1C1F)
    public static let border = UIColor(rgb: 0x29292E)
    public static let graphite = UIColor(rgb: 0x38383E)
    public static let graphiteHover = UIColor(rgb: 0x45454C)
    public static let textSecondary = UIColor(rgb: 0xA0A0A5)
    public static let textPrimary = UIColor(rgb: 0xE6E6E8)
    public static let accent = UIColor(rgb: 0x777980)
    public static let accentStrong = UIColor(rgb: 0xB5B6BB)
}
