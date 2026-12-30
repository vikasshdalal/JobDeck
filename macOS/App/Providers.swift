import SwiftUI
import UserNotifications

// Provider secrets stay in memory. No automatic redirects or shared cookies.
final class ProviderHTTP: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
  static func fetch(_ url: URL, headers: [String: String] = [:], form: [String: String]? = nil)
    async throws -> (Data, Int)
  {
    guard url.scheme == "https",
      ["haveibeenpwned.com", "graph.microsoft.com", "login.microsoftonline.com"].contains(url.host)
    else { throw URLError(.badURL) }
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
    request.setValue("Jobdeck-Mac/5.1", forHTTPHeaderField: "User-Agent")
    for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
    if let form {
      var fields = URLComponents()
      fields.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
      request.httpMethod = "POST"
      request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
      request.httpBody = fields.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        .data(using: .utf8)
    }
    let session = URLSession(
      configuration: .ephemeral, delegate: ProviderHTTP(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse, data.count < 4_000_000 else {
      throw URLError(.badServerResponse)
    }
    return (data, http.statusCode)
  }
  static func breachURL(_ email: String) -> URL? {
    let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
    guard email.count <= 254,
      email.split(separator: "@", omittingEmptySubsequences: false).count == 2,
      !email.hasPrefix("@"), !email.hasSuffix("@"),
      !email.contains(where: { $0.isWhitespace }),
      let encoded = email.addingPercentEncoding(withAllowedCharacters: safe)
    else { return nil }
    return URL(
      string: "https://haveibeenpwned.com/api/v3/breachedaccount/" + encoded
        + "?truncateResponse=true")
  }
  static func count(_ response: (Data, Int)) throws -> Int {
    if response.1 == 404 { return 0 }
    guard response.1 == 200 else { throw URLError(.badServerResponse) }
    struct Breach: Decodable { let Name: String }
    return try JSONDecoder().decode([Breach].self, from: response.0).count
  }
}

@MainActor final class ProviderChecks: ObservableObject {
  @Published var breach = "No active provider session"
  @Published var watching = false
  @Published var cloud = "No remote check this session"
  @Published var checking = false
  @Published var signInExpiry: Date?
  @Published var code: String?
  private var task: Task<Void, Never>?
  private var drive: Task<Void, Never>?
  private var generation = 0
  private var ticket = 0

  func stop() {
    generation += 1
    task?.cancel()
    task = nil
    watching = false
    breach = "Monitoring stopped"
  }
  func watch(_ email: String, _ key: String, model: Dashboard) {
    guard model.controls.allowed(.providers) else { breach = "Provider checks disabled in Policies."; return }
    guard let url = ProviderHTTP.breachURL(email), !key.isEmpty else {
      breach = "Check the address and key."
      return
    }
    stop()
    let run = generation
    watching = true
    task = Task {
      var prior: Int?
      while !Task.isCancelled && run == generation {
        if !model.sentinel.state.paused {
          do {
            model.controls.note("Account check · address and subscription key","Have I Been Pwned")
            breach = "Checking Have I Been Pwned…"
            let answer = try await ProviderHTTP.fetch(url, headers: ["hibp-api-key": key])
            let amount = try ProviderHTTP.count(answer)
            guard run == generation else { return }
            breach =
              "\(amount) known breach matches · " + Date().formatted() + " · next check in 24 hours"
            if prior != amount {
              model.pulse.log("Identity", "Breach provider · \(amount) matches", amount > 0)
              if amount > 0 {
                if let review = ReviewTopic.all.first(where: { $0.id == "breaches" }) {
                  model.sentinel.review(review, followUp: true)
                }
                if model.sentinel.state.alerts {
                  let note = UNMutableNotificationContent()
                  note.title = "Jobdeck · Identity"
                  note.body = "A breach match needs review. Open Nexus → Identity."
                  try? await UNUserNotificationCenter.current().add(
                    .init(identifier: "jobdeck.identity", content: note, trigger: nil))
                }
              }
            }
            prior = amount
          } catch {
            guard run == generation else { return }
            watching = false
            breach = "Check failed · verify the subscription key and network. No conclusion."
            return
          }
          try? await Task.sleep(for: .seconds(86400))
        } else {
          try? await Task.sleep(for: .seconds(60))
        }
      }
    }
  }
  func cancel() {
    ticket += 1
    drive?.cancel()
    drive = nil
    checking = false
    code = nil
    signInExpiry=nil
    cloud = "Remote check cancelled"
  }
  func verify(_ client: String, model: Dashboard) {
    guard model.controls.allowed(.providers) else { cloud = "Provider checks disabled in Policies."; return }
    guard UUID(uuidString: client) != nil else {
      cloud = "Enter your Microsoft public client ID."
      return
    }
    cancel()
    let current = ticket
    checking = true
    model.controls.note("Drive sign-in and shared-item review","Microsoft Graph")
    cloud = "Requesting read-only sign-in…"
    drive = Task {
      defer {
        if ticket == current {
          checking = false
          signInExpiry=nil
          code = nil
        }
      }
      do {
        let base = "https://login.microsoftonline.com/consumers/oauth2/v2.0/"
        let response = try await ProviderHTTP.fetch(
          URL(string: base + "devicecode")!,
          form: ["client_id": client, "scope": "https://graph.microsoft.com/Files.Read"])
        struct Challenge: Decodable {
          let device_code, user_code: String
          let interval, expires_in: Int
        }
        let challenge = try JSONDecoder().decode(Challenge.self, from: response.0)
        guard ticket == current else { return }
        code = challenge.user_code
        cloud =
          "Sign in to your OneDrive Personal account at Microsoft. Confirm only the read permission you expect."
        var delay = max(5, challenge.interval)
        let end = Date().addingTimeInterval(Double(min(challenge.expires_in, 900)))
        signInExpiry=end
        while Date() < end {
          try await Task.sleep(for: .seconds(delay))
          let login = try await ProviderHTTP.fetch(
            URL(string: base + "token")!,
            form: [
              "client_id": client, "device_code": challenge.device_code,
              "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
            ])
          guard ticket == current else { return }
          struct Result: Decodable { let access_token, error: String? }
          let result = try JSONDecoder().decode(Result.self, from: login.0)
          if result.error == "authorization_pending" { continue }
          if result.error == "slow_down" {
            delay += 5
            continue
          }
          guard let token = result.access_token else { throw URLError(.userAuthenticationRequired) }
          code = nil
          cloud = "Checking remote file metadata…"
          let summary = try await Self.checkDrive(token: token)
          guard ticket == current else { return }
          cloud = summary + " · " + Date().formatted()
          model.pulse.log("Identity", "OneDrive · " + summary)
          return
        }
        cloud = "Sign-in expired."
      } catch {
        if ticket == current {
          cloud =
            "Remote verification unavailable. Check app registration, sign-in and the Developer folder."
        }
      }
    }
  }
  nonisolated static func checkDrive(token: String) async throws -> String {
    struct Entry: Decodable {
      struct Share: Decodable { let scope: String? }
      struct Folder: Decodable { let childCount: Int? }
      let name, id: String?
      let size: Int64?
      let file: Ignore?
      let folder: Folder?
      let link: Share?
    }
    struct Ignore: Decodable {}
    struct Page: Decodable { let value: [Entry] }
    let base = "https://graph.microsoft.com/v1.0/me/drive/"
    func list(_ path: String) async throws -> [Entry] {
      guard let url = URL(string: base + path) else { throw URLError(.badURL) }
      let response = try await ProviderHTTP.fetch(
        url, headers: ["Authorization": "Bearer " + token])
      guard response.1 == 200 else { throw URLError(.badServerResponse) }
      return try JSONDecoder().decode(Page.self, from: response.0).value
    }
    let permissions = try? await list("root:/Developer:/permissions")
    let links =
      permissions.map { String($0.filter { $0.link?.scope == "anonymous" }.count) } ?? "unknown"
    let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Developer")
    var queue = [("root:/Developer:/children", folder)]
    var checked = 0
    var matched = 0
    var sensitive = 0
    var requests = 0
    while !queue.isEmpty && checked < 100 && requests < 25 {
      try Task.checkCancellation()
      let (path, local) = queue.removeFirst()
      let children = try await list(path + "?$select=id,name,size,file,folder&$top=100")
      requests += 1
      for entry in children {
        guard checked < 100, let name = entry.name, name != ".", name != "..", !name.contains("/"),
          !name.isEmpty
        else { continue }
        let url = local.appendingPathComponent(name)
        if entry.folder != nil, let id = entry.id,
          id.range(of: "^[a-zA-Z0-9!_.-]+$", options: .regularExpression) != nil,
          url.resolvingSymlinksInPath().path == url.path
        {
          queue.append(("items/" + id + "/children", url))
        } else if entry.file != nil, let bytes = entry.size {
          checked += 1
          if let info = try? url.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
          ]),
            info.isRegularFile == true, info.isSymbolicLink != true,
            info.fileSize.map(Int64.init) == bytes
          {
            matched += 1
          }
          if [".env", "auth.token", "id_rsa", "id_ed25519", "credentials.json", "queue.sqlite3"]
            .contains(name) || ["pem", "p12", "key", "pfx"].contains(url.pathExtension)
          {
            sensitive += 1
          }
        }
      }
    }
    return
      "Remote sample · \(matched)/\(checked) same-size local files · \(sensitive) sensitive names · visible anonymous folder links \(links)"
  }
}
struct BreachPanel: View {
  @ObservedObject var provider: ProviderChecks
  let model: Dashboard
  @State private var email = ""
  @State private var key = ""
  var body: some View {
    Panel("Have I Been Pwned · email monitoring") {
      Text(
        "Optional. Start sends this email and your HIBP subscription key to Have I Been Pwned now and daily while this session runs. Credentials stay in memory. Sentinel alerts apply. Never enter a password."
      ).foregroundStyle(steel)
      Text(provider.breach).foregroundStyle(ice)
      if provider.watching {
        Button("Stop checking") { provider.stop() }
      } else {
        HStack {
          TextField("Email address", text: $email)
          SecureField("HIBP API key", text: $key)
          Button("Start daily checks") {
            provider.watch(email, key, model: model)
            key = ""
            email = ""
          }.disabled(
            ProviderHTTP.breachURL(email) == nil || key.isEmpty || model.sentinel.state.paused)
        }
      }
    }
  }
}
struct DrivePanel: View {
  @ObservedObject var provider: ProviderChecks
  let model: Dashboard
  @State var client = ""
  var body: some View {
    Panel("Verify OneDrive Personal") {
      Text(
        "Optional Microsoft Graph sign-in with your own public client ID and delegated Files.Read. Checks a sample of up to 100 remote files in Developer and visible sharing links. No downloads or changes. A sample cannot certify the whole backup."
      ).foregroundStyle(steel)
      Text(provider.cloud).foregroundStyle(ice)
      if let code = provider.code {
        HStack {
          Text(code).font(.title.monospaced()).textSelection(.enabled)
          Link(
            "Open Microsoft sign-in", destination: URL(string: "https://microsoft.com/devicelogin")!
          )
        }
      }
      if provider.checking {
        Button("Cancel") { provider.cancel() }
      } else {
        HStack {
          TextField("Microsoft application client ID", text: $client)
          Button("Start read-only check") { provider.verify(client, model: model) }.disabled(
            client.isEmpty)
        }
      }
    }
  }
}
