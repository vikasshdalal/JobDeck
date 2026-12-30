import SwiftUI

struct RedactedText {
  enum Kind: String, CaseIterable {
    case email = "Email"
    case phone = "Phone"
    case address = "Address"
    case account = "Account"
    case card = "Card"
    case token = "Token"
    case key = "Key"
    case path = "Path"
    var pattern: String {
      switch self {
      case .email: return #"[\p{L}\p{N}._%+\-]{1,256}@[\p{L}\p{N}.\-]{1,253}\.[\p{L}]{2,63}"#
      case .phone:
        return
          #"(?<!\d)(?:\+?\d{1,3}[ .-]?)?\(?\d{2,4}\)?[ .-]?\d{3,4}[ .-]?\d{3,4}(?:\h*(?:ext\.?|x)\h*\d{1,6})?(?!\d)"#
      case .address:
        return
          #"(?m)\b\d{1,6}[A-Z]?\h+[\p{L}\d.'’# \-]{1,80}\h(?:st(?:reet)?|r(?:oa)?d|ave(?:nue)?|dr(?:ive)?|ln|lane|ct|court|cres(?:cent)?|pl(?:ace)?|way|blvd|boulevard|pkwy|parkway|terrace|circle|trail|highway)\b[^\r\n]*"#
      case .account:
        return
          #"\b(?:(?:bank\h+)?account|acct|iban|routing|a/c|sort\h+code|transit)(?:\h+(?:no\.?|number|id))?\h*[:=#-]?\h*[A-Z0-9][A-Z0-9 .-]{3,64}|\b[A-Z]{2}\d{2}(?:\h?[A-Z0-9]){11,30}\b"#
      case .card: return #"(?<!\d)\d(?:[ -]?\d){12,18}(?!\d)"#
      case .token:
        return
          #"(?:\b(?:bearer|(?:access|refresh|auth)[ _-]?token|token|api[ _-]?key|password|secret|authorization|cookie)["']?\h*(?::|=|\h)\h*[^\r\n]+|\b(?:sk-[a-z0-9_-]{10,}|gh[pousr]_[a-z0-9_]{10,}|github_pat_[a-z0-9_]{10,}|AKIA[A-Z0-9]{16}|eyJ[\w-]+\.[\w-]+\.[\w-]+))"#
      case .key:
        return
          #"-----BEGIN [A-Z0-9 ]{0,32}PRIVATE KEY(?: BLOCK)?-----[\s\S]*?(?:-----END [A-Z0-9 ]{0,32}PRIVATE KEY(?: BLOCK)?-----|\z)"#
      case .path:
        return
          #"(?:file://|/(?:Users|Volumes|home|private|var|tmp|opt|Applications|Library|etc|usr)/|~/|[A-Z]:[\\/]|\\\\[^\\\r\n]+\\)[^\r\n]*"#
      }
    }
  }
  let preview: String
  let counts: [Kind: Int]
  static let limit = 32768
  static func inspect(_ input: String) -> Self? {
    guard !input.isEmpty, input.utf8.count <= limit else { return nil }
    let text = input.precomposedStringWithCompatibilityMapping.replacingOccurrences(
      of: #"[\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF]"#, with: "", options: .regularExpression
    )
    let source = text as NSString
    var counts = [Kind: Int]()
    var hits = [(NSRange, Kind)]()
    for kind in Kind.allCases {
      guard let re = try? NSRegularExpression(pattern: kind.pattern, options: .caseInsensitive)
      else { return nil }
      for match in re.matches(in: text, range: NSRange(location: 0, length: source.length)) {
        let range = source.rangeOfComposedCharacterSequences(for: match.range)
        hits.append((range, kind))
      }
    }
    // Union overlapping spans before replacement. Never leak the tail of a longer match.
    hits.sort {
      $0.0.location == $1.0.location ? $0.0.length > $1.0.length : $0.0.location < $1.0.location
    }
    var spans = [(NSRange, Kind)]()
    for hit in hits {
      if let prior = spans.last, NSMaxRange(prior.0) > hit.0.location {
        spans[spans.count - 1] = (NSUnionRange(prior.0, hit.0), prior.1)
      } else {
        spans.append(hit)
      }
    }
    var result = ""
    var cursor = 0
    for (span, kind) in spans {
      result += source.substring(with: NSRange(location: cursor, length: span.location - cursor))
      result += "[" + kind.rawValue.uppercased() + "]"
      cursor = NSMaxRange(span)
      counts[kind, default: 0] += 1
    }
    result += source.substring(from: cursor)
    return Self(preview: result, counts: counts)
  }
}

struct RedactionView: View {
  @ObservedObject var care: CareMonitor
  #if JOBDECK_SCREENSHOTS
    @State private var review = RedactedText.inspect(
      "Request 42\nContact design@example.org for the schedule.\nVisit 14 Sample Avenue\nAccount number 0000 1234\nThe handoff begins at noon."
    )
  #else
    @State private var review: RedactedText?
  #endif
  @State private var checked = false
  @State private var status = ""
  func clear() {
    review = nil
    checked = false
    status = ""
  }
  func inspect(_ input: String?) {
    clear()
    guard !care.covered, let input, let result = RedactedText.inspect(input) else {
      status = "Use plain text up to 32 KiB. No preview or copy is available."
      return
    }
    review = result
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Panel("Redaction  /  On this Mac") {
        Text("Check text before sharing").font(.title2.bold())
        Text(
          "Copy text, then choose Paste and check. Only the preview is retained in this view. Jobdeck does not log, train on or send the text."
        ).foregroundStyle(steel)
        HStack {
          Button("Paste and check") {
            guard !care.covered else { return }
            inspect(NSPasteboard.general.string(forType: .string))
          }
          Button("Try example") {
            inspect(
              "Sample request\nContact team@example.org for a receipt.\nShip to 14 Example Street, Unit 2\nAccount number 0000 1234"
            )
          }
          Button("Clear") { clear() }
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140))]) {
          ForEach(RedactedText.Kind.allCases, id: \.self) { k in
            HStack {
              Text(k.rawValue)
              Spacer()
              Text(review.map { String($0.counts[k, default: 0]) } ?? "—").foregroundStyle(ice)
            }.padding(12).background(ice.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
          }
        }
      }
      Panel("Preview  /  Check every line") {
        Text(
          "Patterns can miss personal information, especially names and international formats. Overlapping matches are combined. Whole lines may be masked."
        ).foregroundStyle(gold)
        if let result = review {
          Text(verbatim: result.preview).font(.system(.body, design: .monospaced)).frame(
            maxWidth: .infinity, alignment: .leading
          ).padding().background(space)
          Toggle("I reviewed this exact preview", isOn: $checked)
          Button("Copy reviewed preview") {
            guard checked, !care.covered, !result.preview.isEmpty else { return }
            let board = NSPasteboard.general
            board.clearContents()
            status =
              board.setString(result.preview, forType: .string)
              ? "Copied the preview." : "Copy failed."
          }.disabled(!checked || result.preview.isEmpty)
        }
        Text(
          "System clipboard sharing and history may retain copies. Clear removes this view only."
        ).font(.caption).foregroundStyle(steel)
        if !status.isEmpty { Text(status).foregroundStyle(ice) }
      }
    }.buttonStyle(ControlStyle(tint: ice)).onReceive(care.$covered) { if $0 { clear() } }
      .onDisappear { clear() }
  }
}
