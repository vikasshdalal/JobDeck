import SwiftUI
import UniformTypeIdentifiers
import WebKit

// Jobdeck renders its bundled controls in nonpersistent WebKit views. No
// browser, file URL, localhost control server or external navigation is used.
struct LocalForms: NSViewRepresentable {
  let hub: Communications
  let slot: Int
  let pane: Pane
  let revision: UUID
  let contact: String?
  let preview: String?

  var host: String { slot == 1 ? "primary" : slot == 2 ? "second" : "queue" }
  var start: URL {
    var url = URLComponents()
    url.scheme = "jdlocal"
    url.host = host
    url.path = preview ?? pane.path
    if let contact { url.queryItems = [URLQueryItem(name: "contact", value: contact)] }
    return url.url!
  }
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> WKWebView {
    let cfg = WKWebViewConfiguration()
    cfg.websiteDataStore = .nonPersistent()
    cfg.setURLSchemeHandler(context.coordinator, forURLScheme: "jdlocal")
    if preview == nil {
      cfg.userContentController.addScriptMessageHandler(
        context.coordinator, contentWorld: .page, name: "jobdeck")
    } else {
      cfg.defaultWebpagePreferences.allowsContentJavaScript = false
    }
    let view = WKWebView(frame: .zero, configuration: cfg)
    view.navigationDelegate = context.coordinator
    view.uiDelegate = context.coordinator
    view.underPageBackgroundColor = NSColor(space)
    view.load(URLRequest(url: start))
    return view
  }
  func updateNSView(_ view: WKWebView, context: Context) {}
  static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
    view.stopLoading()
    view.configuration.userContentController.removeScriptMessageHandler(
      forName: "jobdeck", contentWorld: .page)
    view.navigationDelegate = nil
    view.uiDelegate = nil
  }

  @MainActor
  final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKURLSchemeHandler,
    WKScriptMessageHandlerWithReply
  {
    let page: LocalForms
    var hub: Communications { page.hub }
    var active: Bool { page.revision == hub.revision }
    private var started = false
    private var loads = [ObjectIdentifier: Task<Void, Never>]()
    private let token = UUID().uuidString
    init(_ page: LocalForms) { self.page = page }

    func webView(
      _ view: WKWebView, decidePolicyFor navigation: WKNavigationAction,
      decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
      guard let url = navigation.request.url, url.scheme == "jdlocal",
        navigation.targetFrame?.isMainFrame == true, active
      else {
        decisionHandler(.cancel)
        return
      }
      if !started && url == page.start {
        started = true
        decisionHandler(.allow)
        return
      }
      decisionHandler(.cancel)
      guard page.preview == nil, let host = url.host, ["primary", "second", "queue"].contains(host)
      else { return }
      let key = host == "second" ? 2 : 1
      switch url.path {
      case "/", "":
        if host == "queue" {
          hub.open(.queue)
          return
        }
        let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first {
          $0.name == "contact"
        }?.value
        hub.open(.chats, key, contact: id)
      case "/accounts": hub.open(.accounts)
      case "/away": hub.open(.away, key)
      case "/pair": hub.open(.pair, key)
      case "/schedules": hub.open(.queue)
      default:
        if page.slot == 3
          && url.path.range(of: "^/bulk-preview/[a-f0-9]{64}$", options: .regularExpression) != nil
        {
          hub.preview = url.path
          hub.revision = UUID()
        }
      }
    }

    func webView(_ view: WKWebView, start task: WKURLSchemeTask) {
      let key = ObjectIdentifier(task)
      loads[key] = Task { @MainActor in
        defer { loads[key] = nil }
        do {
          guard let url = task.request.url, url.host == page.host, active else {
            throw URLError(.unsupportedURL)
          }
          let (data, mime) = try await content(url)
          guard !Task.isCancelled else { return }
          task.didReceive(
            URLResponse(
              url: url, mimeType: mime, expectedContentLength: data.count,
              textEncodingName: mime == "image/png" ? nil : "utf-8"))
          task.didReceive(data)
          task.didFinish()
        } catch {
          if !Task.isCancelled { task.didFailWithError(error) }
        }
      }
    }
    func webView(_ view: WKWebView, stop task: WKURLSchemeTask) {
      loads.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }
    func content(_ url: URL) async throws -> (Data, String) {
      if let preview = page.preview {
        guard page.slot == 3, url == page.start,
          let response = try await hub.request(3, preview) as? [String: Any],
          let document = response["document"] as? String
        else { throw URLError(.badURL) }
        let guardTag =
          "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'\">"
        return (Data((guardTag + document).utf8), "text/html")
      }
      if url.path == "/api/pairing-qr", page.slot != 3 {
        guard let response = try await hub.request(page.slot, url.path) as? [String: Any],
          let encoded = response["png"] as? String, let png = Data(base64Encoded: encoded)
        else {
          throw URLError(.badServerResponse)
        }
        return (png, "image/png")
      }
      let file: String
      if url == page.start {
        file = page.pane.path == "/" ? "index.html" : String(page.pane.path.dropFirst()) + ".html"
      } else {
        let name = String(url.path.dropFirst())
        guard
          [
            "bridge.js", "local_api.js", "app.js", "pair.js", "accounts.js", "away.js", "style.css",
            "deck.css",
          ].contains(name)
        else { throw URLError(.fileDoesNotExist) }
        file = name
      }
      let resource = Bundle.main.resourceURL!.appendingPathComponent("Controls")
        .appendingPathComponent(page.slot == 3 ? "queue" : "account").appendingPathComponent(file)
      let mime =
        file.hasSuffix(".html")
        ? "text/html" : file.hasSuffix(".css") ? "text/css" : "application/javascript"
      return (try Data(contentsOf: resource), mime)
    }

    func userContentController(
      _ sender: WKUserContentController, didReceive message: WKScriptMessage,
      replyHandler: @escaping (Any?, String?) -> Void
    ) {
      guard active, message.frameInfo.isMainFrame,
        message.frameInfo.request.url?.scheme == "jdlocal",
        message.frameInfo.request.url?.host == page.host,
        page.preview == nil, let input = message.body as? [String: Any],
        let path = input["path"] as? String
      else {
        replyHandler(nil, "Inactive workspace.")
        return
      }
      if path == "compose" {
        guard page.pane == .chats, hub.pane == .chats, page.slot == hub.slot,
          !CareMonitor.isHidden, NSApp.isActive, hub.composer == nil,
          let key = input["contact"] as? String, !key.isEmpty, key.count <= 200
        else { replyHandler(nil, "Choose an active conversation."); return }
        hub.composer = ComposeTarget(slot: page.slot, contact: key, revision: page.revision)
        replyHandler(true, nil)
        return
      }
      if path == "copy", let value = input["text"] as? String {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        replyHandler(true, nil)
        return
      }
      if path == "export", let value = input["text"] as? String, page.pane == .chats {
        let save = NSSavePanel()
        save.nameFieldStringValue = "Captured history.json"
        save.allowedContentTypes = [.json]
        save.begin { result in
          guard result == .OK, let url = save.url else {
            replyHandler(false, nil)
            return
          }
          do {
            try Data(value.utf8).write(to: url, options: .atomic)
            try FileManager.default.setAttributes(
              [.posixPermissions: 0o600], ofItemAtPath: url.path)
            replyHandler(true, nil)
          } catch { replyHandler(nil, "Unable to save history.") }
        }
        return
      }
      guard path.hasPrefix("/api/") else {
        replyHandler(nil, "Unsupported operation.")
        return
      }
      if path == "/api/session" {
        replyHandler(["csrf": token], nil)
        return
      }
      let body = input["body"] as? String
      if body != nil && input["token"] as? String != token {
        replyHandler(nil, "Inactive session.")
        return
      }
      Task {
        do {
          if path.split(separator:"?").first == "/api/control/send_web_draft" {
            guard active, !CareMonitor.isHidden,
                  try await ReplyCheck.confirm(hub:hub,slot:page.slot,body:body),
                  active, !CareMonitor.isHidden else {
              replyHandler(nil, "Draft review cancelled or unavailable. Refresh the conversation.")
              return
            }
          }
          let value = try await hub.request(page.slot, path, body: body)
          replyHandler(value, nil)
        } catch { replyHandler(nil, error.localizedDescription) }
      }
    }
    func webView(
      _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
      initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void
    ) {
      guard active, page.pane == .chats, frame.isMainFrame else {
        completionHandler(nil)
        return
      }
      let panel = NSOpenPanel()
      panel.canChooseDirectories = false
      panel.allowsMultipleSelection = false
      panel.begin { result in completionHandler(result == .OK ? panel.urls : nil) }
    }
    func webView(
      _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage text: String,
      initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void
    ) {
      let alert = NSAlert()
      alert.messageText = "Jobdeck"
      alert.informativeText = text
      alert.addButton(withTitle: "Continue")
      alert.addButton(withTitle: "Cancel")
      completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }
    func webView(
      _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
      defaultText: String?,
      initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void
    ) {
      let alert = NSAlert()
      alert.messageText = prompt
      let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 420, height: 70))
      input.stringValue = defaultText ?? ""
      input.lineBreakMode = .byWordWrapping
      alert.accessoryView = input
      alert.addButton(withTitle: "OK")
      alert.addButton(withTitle: "Cancel")
      alert.window.initialFirstResponder = input
      completionHandler(alert.runModal() == .alertFirstButtonReturn ? input.stringValue : nil)
    }
    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
      if active { hub.formError = "The view closed. Check any pending changes before continuing." }
    }
    func webView(
      _ view: WKWebView, didFailProvisionalNavigation nav: WKNavigation!, withError error: Error
    ) {
      if active && (error as NSError).code != NSURLErrorCancelled {
        hub.formError = "Could not load the local controls."
      }
    }
  }
}
