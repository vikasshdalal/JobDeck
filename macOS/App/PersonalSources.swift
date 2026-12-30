import AppKit
import PDFKit
import ScreenCaptureKit
import Vision

// Text stays in the current session. Neither the index nor the suggestions
// are sent to a service, saved to activity history or added to model training.
struct PersonalText: Identifiable {
  enum Kind: String {
    case document = "Document"
    case note = "Note"
    case mail = "Mail"
  }
  let id = UUID()
  let name: String
  let body: String
  let kind: Kind
  var file: URL? = nil
  var replied:Bool? = nil

  private static let stop = Set(
    "a an to the of are in and or on from for at do is my which what when how where did does that i me about file files document documents please show search find this it can you have tell need"
      .split(separator: " ").map(String.init))
  private static let groups = [
    ["contract", "agreement", "contracts"], ["invoice", "invoices", "receipt", "billing", "bill"],
    ["trip", "travel", "flight", "itinerary"],
    ["due", "deadline", "deadlines", "renew", "renewal", "expires"],
    ["meeting", "meetings", "agenda"], ["budget", "spending", "cost", "costs"],
    ["followup", "follow", "promise", "commitment"], ["project", "projects"],
  ]
  static func words(_ s: String) -> Set<String> {
    var result = Set<String>()
    for word in Conversation.words(s.folding(options: [.diacriticInsensitive], locale: .current))
    where !stop.contains(word) && word.count > 1 {
      result.insert(groups.first(where: { $0.contains(word) })?.first ?? word)
    }
    return result
  }
  struct Hit: Identifiable {
    let source: PersonalText
    let excerpt: String
    let score: Int
    var id: UUID { source.id }
  }
  static func rank(_ query: String, in sources: [Self]) -> [Hit] {
    let terms = words(query)
    guard !terms.isEmpty else { return [] }
    return sources.compactMap { source -> Hit? in
      let nameScore = words(source.name).intersection(terms).count
      var best = -1
      var excerpt = ""
      for chunk in source.body.split(whereSeparator: \.isNewline) {
        var part = chunk
        while !part.isEmpty {
          let line = String(part.prefix(320))
          let score =
            words(line).intersection(terms).count * 4
            + (line.localizedCaseInsensitiveContains(query) ? 3 : 0)
          if score > best {
            best = score
            excerpt = line
          }
          part = part.dropFirst(280)
        }
      }
      let total = max(best, 0) + nameScore * 3
      guard total > 0 else { return nil }
      return Hit(source: source, excerpt: excerpt, score: total)
    }.sorted { $0.score > $1.score }
  }
  static func load(_ urls: [URL]) -> [Self] {
    let fm = FileManager.default
    var result = [Self]()
    var scanned = 0
    var budget = 2_000_000
    let keys: Set<URLResourceKey> = [
      .isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey, .isDirectoryKey, .isUbiquitousItemKey,
      .ubiquitousItemDownloadingStatusKey,
    ]
    func read(_ url: URL) {
      scanned += 1
      guard ["md", "txt", "pdf", "markdown", "rtf"].contains(url.pathExtension.lowercased()),
        let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true,
        v.isSymbolicLink != true,
        (v.fileSize ?? Int.max) <= 6_000_000,
        v.isUbiquitousItem != true || v.ubiquitousItemDownloadingStatus == .current
      else { return }
      let limit = min(40000, budget)
      let raw: String
      switch url.pathExtension.lowercased() {
      case "pdf":
        guard let pdf = PDFDocument(url: url), !pdf.isLocked else { return }
        raw = (0..<min(40, pdf.pageCount)).compactMap { pdf.page(at: $0)?.string }.joined(
          separator: "\n")
      case "rtf":
        guard let data = try? Data(contentsOf: url),
          let r = NSAttributedString(rtf: data, documentAttributes: nil)
        else { return }
        raw = r.string
      default:
        guard let s = try? String(contentsOf: url, encoding: .utf8) else { return }
        raw = s
      }
      let value = String(raw.prefix(limit))
      guard !value.isEmpty else { return }
      budget -= value.count
      result.append(Self(name: url.lastPathComponent, body: value, kind: .document, file: url))
    }
    for url in urls where result.count < 150 && budget > 0 && scanned < 1500 {
      guard let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
        v.isSymbolicLink != true
      else { continue }
      if v.isDirectory == true,
        let e = fm.enumerator(
          at: url, includingPropertiesForKeys: Array(keys),
          options: [.skipsHiddenFiles, .skipsPackageDescendants])
      {
        for case let item as URL in e {
          if scanned >= 1500 || result.count >= 150 || budget <= 0 { break }
          read(item)
        }
      } else {
        read(url)
      }
    }
    return result
  }

  struct Lead: Identifiable {
    let source: PersonalText
    let tags: [String]
    let sentence: String
    var id: UUID { source.id }
  }
  static func leads(_ sources: [Self]) -> [Lead] {
    sources.compactMap { item in
      let lines = (item.name + "\n" + item.body).components(separatedBy: .newlines).filter {
        !$0.trimmingCharacters(in: .whitespaces).hasPrefix(">")
      }
      var tags = [String]()
      var selected = ""
      for (tag, pattern) in [
        (
          "Commitment",
          #"\b(i['’]ll|i will|we will|i promised|i owe|follow[ -]?up|action item|i need to)\b"#
        ),
        (
          "Deadline",
          #"\b(deadline|due|by (?:today|tomorrow|monday|tuesday|wednesday|thursday|friday|saturday|sunday|[0-9])|end of day|eod|expires?)\b"#
        ),
        (
          "Needs reply",
          #"\b(please (?:reply|confirm|send|review|respond)|can you|could you|awaiting your|let me know|rsvp)\b"#
        ),
        ("Important", #"\b(urgent|important|asap|critical|time.sensitive|action required)\b"#),
      ] {
        if let line = lines.first(where: {
          $0.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }) {
          if tag=="Needs reply" && item.replied==true {continue}
          tags.append(tag)
          if selected.isEmpty { selected = String(line.prefix(220)) }
        }
      }
      return tags.isEmpty ? nil : Lead(source: item, tags: tags, sentence: selected)
    }.sorted { $0.tags.count > $1.tags.count }
  }

  // Fixed script, no message text is interpolated or executed.
  @MainActor static func selectedMail() throws -> [Self] {
    guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail").isEmpty
    else {
      throw Engine.failure("Open Mail and select messages first.")
    }
    let script = NSAppleScript(
      source: """
        with timeout of 8 seconds
          tell application "Mail"
            set chosen to selection
            set bundleRows to {}
            repeat with m in chosen
              if (count of bundleRows) ≥ 20 then exit repeat
              set subjectLine to subject of m as text
              set excerpt to content of m as text
              if (length of excerpt) > 4000 then set excerpt to text 1 thru 4000 of excerpt
              set answerFlag to "unknown"
              try
                if was replied to of m then
                  set answerFlag to "replied"
                else
                  set answerFlag to "open"
                end if
              end try
              set end of bundleRows to {subjectLine, excerpt, answerFlag}
            end repeat
            return bundleRows
          end tell
        end timeout
        """)
    var error: NSDictionary?
    guard let reply = script?.executeAndReturnError(&error), error == nil else {
      throw Engine.failure("Could not read the selection. Check Automation → Mail.")
    }
    return (0..<reply.numberOfItems).compactMap { n in
      guard let row = reply.atIndex(n + 1), let name = row.atIndex(1)?.stringValue,
        let body = row.atIndex(2)?.stringValue
      else { return nil }
      let flag=row.atIndex(3)?.stringValue
      return Self(name: name, body: body, kind: .mail,replied:flag=="replied" ? true:flag=="open" ? false:nil)
    }
  }
}

enum WindowHelp {
  static func capture() async throws -> String {
    guard let app = await MainActor.run(body: { NSWorkspace.shared.frontmostApplication }),
      app.processIdentifier != ProcessInfo.processInfo.processIdentifier
    else { throw Engine.failure("Switch to the window you want to inspect during the countdown.") }
    try Task.checkCancellation()
    let windows = try await SCShareableContent.excludingDesktopWindows(
      true, onScreenWindowsOnly: true)
    guard
      let list = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
      let front = list.first(where: {
        ($0[kCGWindowOwnerPID as String] as? Int32) == app.processIdentifier
          && ($0[kCGWindowLayer as String] as? Int) == 0
      }),
      let id = front[kCGWindowNumber as String] as? UInt32,
      let window = windows.windows.first(where: {
        $0.windowID == id && $0.owningApplication?.processID == app.processIdentifier
      }),
      window.frame.width > 100, window.frame.height > 80,
      await MainActor.run(body: { NSWorkspace.shared.frontmostApplication?.processIdentifier })
        == app.processIdentifier
    else { throw Engine.failure("No visible window available. Check Screen Recording permission.") }
    let scale = min(2, 2400 / max(window.frame.width, window.frame.height))
    let config = SCStreamConfiguration()
    config.width = Int(window.frame.width * scale)
    config.height = Int(window.frame.height * scale)
    config.showsCursor = false
    try Task.checkCancellation()
    let image = try await SCScreenshotManager.captureImage(
      contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config)
    return try recognize(image)
  }
  static func recognize(_ image: CGImage) throws -> String {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(
      separator: "\n")
    guard !text.isEmpty else { throw Engine.failure("No readable text in the window.") }
    return String(text.prefix(5000))
  }
  static func suggest(_ s: String) -> String {
    let t = s.lowercased()
    for (words, advice) in [
      (
        ["no space left", "disk full", "out of space"],
        "Storage appears full. Check free space in Mac health and review large files before retrying."
      ),
      (
        ["permission denied", "not authorized", "access denied"],
        "Access was denied. Confirm the selected file or app and review its individual permission in System Settings."
      ),
      (
        ["timed out", "offline", "network connection"],
        "The service may be unreachable. Check the Network panel and retry when connected."
      ),
      (
        ["could not be read", "incorrect format", "correct format", "invalid json"],
        "The input may not match the expected format. Check the file type and version or retry with a known-good sample."
      ),
      (
        ["not found", "no such file"],
        "A file or dependency may be missing. Verify the selected folder and filename."
      ),
    ] where words.contains(where: { t.contains($0) }) { return advice }
    return
      "Review the extracted text below. Ask the local model for an interpretation if the text is safe to process."
  }
}
