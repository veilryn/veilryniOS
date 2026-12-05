// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import Common

/// Lands extension-initiated downloads (`browser.downloads` polyfill) in the folder the
/// Downloads panel already reads: `Documents/Downloads`.
final class AppExtensionDownloadSink: ExtensionDownloadSink {
    static func registerIfNeeded() {
        guard #available(iOS 18.4, *) else { return }
        WebViewPolyfill.activeInstance?.downloadsStore = AppExtensionDownloadSink()
    }

    func saveDownloadedFile(data: Data, suggestedName: String, completion: @escaping (URL?) -> Void) {
        let downloads: URL
        do {
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: false)
            downloads = documents.appendingPathComponent("Downloads", isDirectory: true)
            try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        } catch {
            completion(nil)
            return
        }
        // Unique name per write; never overwrite an existing file.
        let base = (suggestedName as NSString).deletingPathExtension
        let ext = (suggestedName as NSString).pathExtension
        var target = downloads.appendingPathComponent(suggestedName)
        var counter = 1
        while FileManager.default.fileExists(atPath: target.path) {
            target = downloads.appendingPathComponent(ext.isEmpty ? "\(base)-\(counter)"
                                                                    : "\(base)-\(counter).\(ext)")
            counter += 1
        }
        do {
            try data.write(to: target, options: .atomic)
            completion(target)
        } catch {
            completion(nil)
        }
    }
}
