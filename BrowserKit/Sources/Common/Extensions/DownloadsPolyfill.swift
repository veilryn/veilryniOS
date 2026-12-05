// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import os
import WebKit

/// Fills in the `browser.downloads` namespace for extension web views (background pages, popups,
/// options pages). WebKit's runtime doesn't implement downloads on iOS; this bridge covers the calls
/// the popular addons make — `download()` to fetch a file into the browser's Downloads folder,
/// `search()` over what was downloaded, `onChanged`/`onCreated`/`onErased` events.
///
/// The script merges into whichever object the extension already has (`browser` or `chrome`),
/// so addons see one consistent namespace. API shape follows Mozilla's schema; the implementation
/// is Veilryn's own.
public final class WebViewPolyfill: NSObject, WKScriptMessageHandlerWithReply {
    private static let scriptName = "veilrynPolyfill"
    static let handlerName = "veilrynPolyfill"

    private struct DownloadRecord {
        let id: Int
        let url: URL
        let filename: String
        var state: String // "in_progress", "complete", "interrupted"
        var receivedBytes: Int
        var totalBytes: Int
        let startTime: Date
        var mime: String
    }

    private var records: [Int: DownloadRecord] = [:]
    /// The shared instance, for shims that need browser state (recently-closed, opening tabs).
    public static weak var activeInstance: WebViewPolyfill?
    /// The browser window bridge (opening restored tabs).
    weak var browser: ExtensionBrowserWindow?
    /// Recently-closed supplier, injected by `VeilrynExtensions` at init.
    var sessionsSource: () -> [[String: Any]] = { [] }
    private var nextID = 1
    private var tasks: [Int: URLSessionDataTask] = [:]
    private let session: URLSession
    private let queue = DispatchQueue(label: "io.github.veilryn.polyfill")
    /// Populated by the latest ExtensionBrowserWindow's DownloadManager surface.
    public weak var downloadsStore: ExtensionDownloadSink?
    private let log = os.Logger(subsystem: "io.github.veilryn.Veilryn", category: "extensions.downloads")

    override init() {
        let delegate = PolyclillSessionDelegate()
        sessionDelegate = delegate
        session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        super.init()
        delegate.parent = self
    }

    private var sessionDelegate: PolyclillSessionDelegate

    /// Shared setup for the extension web view template.
    func install(into configuration: WKWebViewConfiguration) {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let bridge: WKScriptMessageHandlerWithReply = self
        controller.addScriptMessageHandler(bridge, contentWorld: WKContentWorld.page, name: Self.handlerName)
        configuration.userContentController = controller
    }

    // MARK: The injected script

    /// Runs in every extension frame before page code. Adds `downloads` under the API object, adds
    /// promise wrappers and event targets, leaves WebKit's own namespaces untouched.
    static let script = """
    (() => {
      if (!window.webkit?.messageHandlers?.veilrynPolyfill) return;
      const api = (self.browser instanceof Object && !(self.browser instanceof Element)) ? self.browser
                : (self.chrome instanceof Object ? self.chrome : (self.browser = {}));
      if (api.downloads) return;
      const bridge = window.webkit.messageHandlers.veilrynPolyfill;
      const call = (method, args) => bridge.postMessage({ method, args }).then(r => {
        if (r && r.__err) throw new Error(r.__err);
        return r && '__value' in r ? r.__value : undefined;
      });
      const listeners = { onChanged: [], onCreated: [], onErased: [] };
      const mkEvent = name => ({
        addListener: fn => listeners[name].push(fn),
        removeListener: fn => { const i = listeners[name].indexOf(fn); if (i >= 0) listeners[name].splice(i, 1); },
        hasListener: fn => listeners[name].includes(fn),
      });
      api.downloads = {
        download(options, callback) {
          const p = call('download', options);
          if (callback) p.then(id => callback(id), e => {});
          return p;
        },
        search(query, callback) {
          const p = call('search', query || {});
          if (callback) p.then(items => callback(items), e => {});
          return p;
        },
        pause: (id) => call('pause', id),
        resume: (id) => call('resume', id),
        cancel: (id) => call('cancel', id),
        erase: (id) => call('erase', id),
        open: () => Promise.resolve(),   // no file viewer on iOS
        show: () => Promise.resolve(),
        showDefaultFolder: () => {},
        getFileIcon: (id) => Promise.reject(new Error('icons unsupported')),
        removeFile: (id) => call('erase', id),
        onCreated: mkEvent('onCreated'),
        onChanged: mkEvent('onChanged'),
        onErased: mkEvent('onErased'),
        // Danger constants Firefox extensions compare against.
        state: { in_progress: 'in_progress', interrupted: 'interrupted', complete: 'complete' },
      };
      bridge.subscribe?.(() => {}); // eslint-noop; messages come one-way from native
      // Native pushes events via the same bridge as a {__event: name, payload} message loop.
      bridge.addEventListener ||= null;
      window.__veilrynDownloadsEvent = (name, payload) =>
        (listeners[name] || []).forEach(fn => { try { fn(payload); } catch (_) {} });

      // --- sessions: recently closed tabs (native ring buffer) ---
      if (!api.sessions) {
        api.sessions = {
          getRecentlyClosed(filters, callback) {
            const p = call('sessionsGetRecentlyClosed', filters || {}).then(list =>
              (list || []).map(e => ({ tab: { url: e.url, title: e.title, sessionId: 'c-' + e.url } })));
            if (callback) p.then(items => callback(items), () => callback([]));
            return p;
          },
          restore(sessionId, callback) {
            const p = call('sessionsGetRecentlyClosed', {}).then(list => {
              const hit = (list || []).find(e => 'c-' + e.url === sessionId);
              if (!hit) throw new Error('no such session');
              return call('tabsCreate', { url: hit.url, active: true }).then(id => ({ tab: hit }));
            });
            if (callback) p.then(v => callback(v), () => {});
            return p;
          },
          MAX_SESSION_RESULTS: 25,
        };
      }

      // --- webNavigation: commit/complete events driven by page lifecycles ---
      if (!api.webNavigation) {
        const navListeners = {};
        const navEvent = name => {
          navListeners[name] = [];
          return {
            addListener: fn => navListeners[name].push(fn),
            removeListener: fn => { const i = navListeners[name].indexOf(fn); if (i >= 0) navListeners[name].splice(i, 1); },
            hasListener: fn => navListeners[name].includes(fn),
          };
        };
        api.webNavigation = {
          onBeforeNavigate: navEvent('onBeforeNavigate'),
          onCommitted: navEvent('onCommitted'),
          onDOMContentLoaded: navEvent('onDOMContentLoaded'),
          onCompleted: navEvent('onCompleted'),
          onErrorOccurred: navEvent('onErrorOccurred'),
          onHistoryStateUpdated: navEvent('onHistoryStateUpdated'),
          getFrame: () => Promise.resolve(null),
          getAllFrames: () => Promise.resolve(null),
        };
        let lastURL = location.href;
        const dispatchNav = (name, details) =>
          (navListeners[name] || []).forEach(fn => { try { fn(details); } catch (_) {} });
        // Watch this frame's own lifecycle; tab-level events arrive via the same push channel.
        const fire = ev => dispatchNav(ev, {
          frameId: 0, parentFrameId: -1,
          tabId: bridge.tabId ?? 0,
          url: location.href, timeStamp: Date.now(),
          transitionType: 'link', transitionQualifiers: [],
        });
        document.addEventListener('DOMContentLoaded', () => fire('onDOMContentLoaded'), true);
        window.addEventListener('load', () => fire('onCompleted'), true);
        const mo = new MutationObserver(() => {
          if (location.href !== lastURL) { lastURL = location.href; fire('onCommitted'); fire('onHistoryStateUpdated'); }
        });
        mo.observe(document.documentElement, { subtree: true, childList: true });
        window.__veilrynNavPush = (name, details) => dispatchNav(name, details);
      }
    })();
    """

    // MARK: WKScriptMessageHandlerWithReply

    public func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any],
              let method = body["method"] as? String else {
            return replyHandler(["__err": "bad message"], nil)
        }
        let args = body["args"].map(Box.init)
        // All worker methods run off-main and return an EncodedReply through the queue.
        let replySink = ReplySink(replyHandler: replyHandler)
        queue.async { [self] in
            var result = EncodedReply()
            switch method {
            case "download": handleDownload(args?.value, &result)
            case "search": handleSearch(args?.value, &result)
            case "cancel", "pause", "resume": handleState(method, args?.value, &result)
            case "erase": handleErase(args?.value, &result)
            case "sessionsGetRecentlyClosed": handleRecentlyClosed(&result)
            case "tabsCreate": handleTabsCreate(args?.value, &result)
            default: result.error = "unknown method"
            }
            replySink.deliver(result)
        }
    }

    /// Sendable carrier for message payloads.
    private struct Box: @unchecked Sendable {
        let value: Any
        init(_ value: Any) { self.value = value }
    }

    /// JSON-encoded reply assembled off-main.
    struct EncodedReply {
        var payloadJSON: String?
        var rawValue: String?
        var error: String?
        init() {}
    }

    /// Hops an EncodedReply to the main actor and the WK reply handler.
    @MainActor
    private final class ReplySink {
        private let handler: @MainActor (Any?, String?) -> Void
        init(replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
            handler = replyHandler
        }
        nonisolated func deliver(_ reply: EncodedReply) {
            Task { @MainActor in
                if let error = reply.error {
                    handler(["__err": error], nil)
                } else if let json = reply.payloadJSON,
                          let data = json.data(using: .utf8),
                          let decoded = try? JSONSerialization.jsonObject(with: data) {
                    handler(decoded, nil)
                } else if let raw = reply.rawValue {
                    handler(["__value": raw], nil)
                } else {
                    handler(["__value": nil], nil)
                }
            }
        }
    }

    // MARK: Operations

    private func handleDownload(_ args: Any?, _ result: inout EncodedReply) {
        guard let options = args as? [String: Any],
              let urlString = options["url"] as? String,
              let url = URL(string: urlString), url.scheme != nil else {
            result.error = "invalid url"
            return
        }
        let suggested = (options["filename"] as? String) ?? url.lastPathComponent
        let sanitized = suggested.replacingOccurrences(of: "/", with: "-")
        let id = nextID
        nextID += 1
        let record = DownloadRecord(id: id, url: url, filename: sanitized, state: "in_progress",
                                    receivedBytes: 0, totalBytes: 0, startTime: Date(), mime: "")
        records[id] = record
        result.rawValue = String(id)
        pushEvent("onCreated", recordJSON(record))

        var request = URLRequest(url: url)
        request.networkServiceType = .responsiveData // user-initiated, not background
        let task = session.dataTask(with: request)
        tasks[id] = task
        task.taskDescription = "\(id)"
        task.resume()
        log.notice("download \(id) started for \(url.host ?? "", privacy: .public)")
    }

    /// Sendable pair for test completions.
    struct TestOutcome: @unchecked Sendable {
        let value: Any?
        let error: String?
    }

    /// Test seam exercising the same path as the message handler.
    func testHookHandle(method: String, args: Any?, completion: @escaping @Sendable (TestOutcome) -> Void) {
        let boxedArgs = args.map(Box.init)
        queue.async { [self] in
            var result = EncodedReply()
            switch method {
            case "search": handleSearch(boxedArgs?.value, &result)
            case "download": handleDownload(boxedArgs?.value, &result)
            case "erase": handleErase(boxedArgs?.value, &result)
            case "sessionsGetRecentlyClosed": handleRecentlyClosed(&result)
            case "tabsCreate": handleTabsCreate(boxedArgs?.value, &result)
            default: result.error = "unknown method"
            }
            let outcome: TestOutcome
            if let error = result.error {
                outcome = TestOutcome(value: nil, error: error)
            } else if let json = result.payloadJSON {
                outcome = TestOutcome(value: json, error: nil)
            } else {
                outcome = TestOutcome(value: result.rawValue ?? "", error: nil)
            }
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    private func handleSearch(_ args: Any?, _ result: inout EncodedReply) {
        var query: [String: Any] = [:]
        if let q = args as? [String: Any] { query = q }
        var items = records.values.map(recordJSON)
        if let state = query["state"] as? String {
            items = items.filter { ($0["state"] as? String) == state }
        }
        if let id = query["id"] as? Int {
            items = items.filter { ($0["id"] as? Int) == id }
        }
        if let ids = query["id"] as? [Int] {
            items = items.filter { ids.contains(($0["id"] as? Int) ?? -1) }
        }
        result.payloadJSON = encode(items)
    }

    private func handleState(_ method: String, _ args: Any?, _ result: inout EncodedReply) {
        guard let id = (args as? NSNumber)?.intValue, var record = records[id] else {
            result.error = "unknown download"
            return
        }
        switch method {
        case "pause":
            tasks[id]?.suspend()
            record.state = "in_progress"
        case "resume":
            tasks[id]?.resume()
        case "cancel":
            tasks[id]?.cancel()
            record.state = "interrupted"
        default: break
        }
        records[id] = record
        pushEvent("onChanged", ["id": id, "state": ["current": record.state]])
    }

    /// `sessions.getRecentlyClosed`: the browser's own closed-tab ring buffer.
    private func handleRecentlyClosed(_ result: inout EncodedReply) {
        var list: [[String: Any]] = []
        if let browserExtension = WebViewPolyfill.activeInstance {
            list = browserExtension.sessionsSource().map { entry in
                var trimmed = entry
                trimmed.removeValue(forKey: "host")
                return trimmed
            }
        }
        result.payloadJSON = encode(list)
    }

    /// `sessions.restore` / `windows.create` tab opener through the browser window bridge.
    private func handleTabsCreate(_ args: Any?, _ result: inout EncodedReply) {
        guard let options = args as? [String: Any],
              let urlString = options["url"] as? String,
              let url = URL(string: urlString) else {
            result.error = "invalid tab options"
            return
        }
        let opened = WebViewPolyfill.activeInstance?.browser?.extensionOpenTab(url: url, active: true)
        result.rawValue = opened != nil ? "1" : "0"
    }

    private func handleErase(_ args: Any?, _ result: inout EncodedReply) {
        guard let id = (args as? NSNumber)?.intValue else {
            result.error = "bad id"
            return
        }
        tasks[id]?.cancel()
        tasks[id] = nil
        records[id] = nil
        result.rawValue = "1"
        pushEvent("onErased", id)
    }

    // MARK: Events to JS

    private func encode(_ value: Any) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func recordJSON(_ r: DownloadRecord) -> [String: Any] {
        ["id": r.id, "url": r.url.absoluteString, "filename": r.filename, "state": r.state,
         "bytesReceived": r.receivedBytes, "totalBytes": r.totalBytes,
         "startTime": ISO8601DateFormatter().string(from: r.startTime), "mime": r.mime]
    }

    /// Delivers lifecycle events by invoking the page's dispatcher via `evaluateJavaScript`
    /// on every attached web view (registered when the polyfill script runs).
    private var attachedWebViews = NSHashTable<WKWebView>.weakObjects()

    func attach(_ webView: WKWebView) { attachedWebViews.add(webView) }

    private func pushEvent(_ name: String, _ payload: Any) {
        guard let data = try? JSONSerialization.data(withJSONObject: [["__event": name, "payload": payload]],
                                                     options: []),
              let json = String(data: data, encoding: .utf8) else { return }
        let js = "Array.isArray(window.__veilrynDownloadsDispatch) ? window.__veilrynDownloadsDispatch.push(\(json)) : 0"
        for webView in attachedWebViews.allObjects {
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    /// Payload of progress updates from the URLSession delegate.
    fileprivate func updateProgress(id: Int, received: Int, total: Int, state: String, mime: String?) {
        guard var record = records[id] else { return }
        record.receivedBytes = received
        record.totalBytes = total
        record.state = state
        if let mime { record.mime = mime }
        records[id] = record
        pushEvent("onChanged", ["id": id,
                                "state": ["current": record.state, "previous": nil],
                                "bytesReceived": ["current": received],
                                "totalBytes": ["current": total]])
    }

    fileprivate func writeFile(id: Int, data: Data, suggestedName: String) {
        let sink = downloadsStore
        let name = suggestedName
        queue.async {
            sink?.saveDownloadedFile(data: data, suggestedName: name) { _ in }
        }
        updateProgress(id: id, received: data.count, total: data.count, state: "complete", mime: nil)
    }
}

/// Only watches transfer progress; no trust decisions.
final class PolyclillSessionDelegate: NSObject, URLSessionDataDelegate {
    weak var parent: WebViewPolyfill?
    private var buffers: [Int: NSMutableData] = [:]
    private var names: [Int: String] = [:]

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let id = Int(dataTask.taskDescription ?? "") ?? 0
        buffers[id] = NSMutableData()
        if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
            let disposition = http.value(forHTTPHeaderField: "Content-Disposition") ?? ""
            let mime = http.value(forHTTPHeaderField: "Content-Type") ?? ""
            var name = ""
            if let range = disposition.range(of: "filename=") {
                name = disposition[range.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            }
            if name.isEmpty, let last = response.url?.lastPathComponent, !last.isEmpty { name = last }
            if name.isEmpty { name = "download-\(id)" }
            names[id] = name
            parent?.updateProgress(id: id, received: 0, total: Int(http.expectedContentLength), state: "in_progress", mime: mime)
        } else {
            parent?.updateProgress(id: id, received: 0, total: 0, state: "interrupted", mime: nil)
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let id = Int(dataTask.taskDescription ?? "") ?? 0
        buffers[id]?.append(data)
        parent?.updateProgress(id: id, received: buffers[id]?.length ?? 0, total: Int(dataTask.countOfBytesExpectedToReceive), state: "in_progress", mime: nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let id = Int(task.taskDescription ?? "") ?? 0
        let data = buffers[id] as Data?
        buffers[id] = nil
        if let error {
            parent?.updateProgress(id: id, received: 0, total: 0, state: "interrupted", mime: nil)
            _ = error // logged by caller when relevant
        } else if let data, let name = names[id] {
            parent?.writeFile(id: id, data: data, suggestedName: name)
        }
    }
}

/// Where completed downloads land. Implemented by the app (Downloads vault / Files integration).
public protocol ExtensionDownloadSink: AnyObject {
    func saveDownloadedFile(data: Data, suggestedName: String, completion: @escaping (URL?) -> Void)
}
