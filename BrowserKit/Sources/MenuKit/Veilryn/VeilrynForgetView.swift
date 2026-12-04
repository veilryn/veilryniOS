// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import SwiftUI
import WebKit

/// Forget this site: removes what WebKit stores for one website. Everything happens on the device.
struct VeilrynForgetItem: Identifiable {
    let id: String
    let label: String
    let note: String
    let types: Set<String>

    static var all: [VeilrynForgetItem] {
        var items = [
            VeilrynForgetItem(id: "cookies", label: "Cookies",
                              note: "Including ones it set while embedded. You may be signed out.",
                              types: [WKWebsiteDataTypeCookies]),
            VeilrynForgetItem(id: "storage", label: "Site storage and service workers",
                              note: "Local and session storage, IndexedDB, service workers",
                              types: [WKWebsiteDataTypeLocalStorage, WKWebsiteDataTypeSessionStorage,
                                      WKWebsiteDataTypeIndexedDBDatabases, WKWebsiteDataTypeWebSQLDatabases,
                                      WKWebsiteDataTypeServiceWorkerRegistrations]),
            VeilrynForgetItem(id: "cache", label: "Cached website data",
                              note: "Network, image, script and style caches",
                              types: [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache,
                                      WKWebsiteDataTypeFetchCache, WKWebsiteDataTypeOfflineWebApplicationCache])
        ]
        if #available(iOS 17.0, *) {
            items.append(VeilrynForgetItem(id: "media", label: "DRM licences and device ID key",
                                           note: "Protected media licences, camera and microphone IDs",
                                           types: [WKWebsiteDataTypeMediaKeys, WKWebsiteDataTypeHashSalt]))
        }
        return items
    }
}

struct VeilrynForgetView: View {
    let host: String?
    let label: String
    let dataStore: () -> WKWebsiteDataStore?
    let onBack: () -> Void

    @State private var selected = Set(VeilrynForgetItem.all.map(\.id))
    @State private var status = "Only what this website stored is removed."
    @State private var confirming = false
    @State private var running = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(action: onBack) {
                    Image(systemName: "chevron.backward")
                        .foregroundColor(VeilPanel.text)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Back to the menu")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Forget this site").font(VeilPanel.font(16, .semibold)).foregroundColor(VeilPanel.text)
                    Text(label).font(VeilPanel.font(12)).foregroundColor(VeilPanel.muted).lineLimit(1)
                }
            }
            ForEach(VeilrynForgetItem.all) { item in
                Button {
                    if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: selected.contains(item.id) ? "checkmark.square.fill" : "square")
                            .foregroundColor(VeilPanel.text)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.label).font(VeilPanel.font(13, .medium)).foregroundColor(VeilPanel.text)
                            Text(item.note).font(VeilPanel.font(11)).foregroundColor(VeilPanel.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(selected.contains(item.id) ? .isSelected : [])
            }
            Text(status).font(VeilPanel.font(12)).foregroundColor(VeilPanel.muted)
            Button { confirming = true } label: {
                Text(running ? "Forgetting…" : "Forget")
                    .font(VeilPanel.font(13, .semibold))
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.white, in: CutCornerShape.button)
            }
            .buttonStyle(VeilPressStyle())
            .disabled(selected.isEmpty || running || host == nil)
            .opacity(selected.isEmpty ? 0.45 : 1)
        }
        .padding(.horizontal, 16)
        .confirmationDialog("Forget \(label)?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Forget", role: .destructive) { forget() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can't be undone, and you may be signed out.")
        }
    }

    private func forget() {
        guard let host = host?.lowercased(), let store = dataStore() else { return }
        let types = Set(VeilrynForgetItem.all.filter { selected.contains($0.id) }.flatMap(\.types))
        running = true
        // WebKit keeps records per registrable domain ("wikipedia.org" for "en.wikipedia.org").
        store.fetchDataRecords(ofTypes: types) { records in
            let matching = records.filter {
                let domain = $0.displayName.lowercased()
                return host == domain || host.hasSuffix("." + domain)
            }
            store.removeData(ofTypes: types, for: matching) {
                running = false
                status = matching.isEmpty
                    ? "\(label) had nothing of these kinds stored."
                    : "Forgot the selected data. Reload the page to start fresh."
            }
        }
    }
}
