// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

#if DEBUG
/// Debug builds only: appends navigation timestamps to Caches/veilryn-timing.log,
/// so a load can be timed without a debugger. Release builds compile this to nothing.
public enum VeilrynTiming {
    private static let logURL = FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("veilryn-timing.log")

    public static func mark(_ event: String, _ url: URL?) {
        guard let logURL, let data = "\(Date().timeIntervalSince1970) \(event) \(url?.host ?? "-")\n".data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logURL)
        }
    }
}
#else
public enum VeilrynTiming {
    public static func mark(_ event: String, _ url: URL?) {}
}
#endif
