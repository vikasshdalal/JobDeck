import AVFoundation
import Foundation

enum NeuralVoice: String, Codable, CaseIterable {
  case heart = "af_heart"
  case bella = "af_bella"
  case michael = "am_michael"
  case fenrir = "am_fenrir"
  case emma = "bf_emma"
  case isabella = "bf_isabella"
  case george = "bm_george"
  case fable = "bm_fable"
  var label: String {
    let name = rawValue.dropFirst(3).capitalized
    let region = rawValue.first == "a" ? "US" : "UK"
    let kind = rawValue.dropFirst().first == "f" ? "Female" : "Male"
    return "\(name) · \(region) · \(kind)"
  }
}

enum SpeechText {
  static func readable(_ text: String) -> String {
    var line = text.replacingOccurrences(of: " · ", with: ", ")
      .replacingOccurrences(of: " → ", with: ", then ")
      .replacingOccurrences(of: #"[ \t]*\n+"#, with: ". ", options: .regularExpression)
      .replacingOccurrences(of: #"([.?!])\."#, with: "$1", options: .regularExpression)
    for (unit, name) in [
      ("KB", "kilobytes"), ("MB", "megabytes"), ("GB", "gigabytes"), ("TB", "terabytes"),
      ("GHz", "gigahertz"), ("MHz", "megahertz"), ("ms", "milliseconds"), ("°C", "degrees Celsius"),
      ("°F", "degrees Fahrenheit"),
    ] {
      line = line.replacingOccurrences(
        of: #"(\d)\s*"# + unit + #"\b"#, with: "$1 " + name, options: .regularExpression)
    }
    return line.replacingOccurrences(
      of: #"(bytes)/s\b"#, with: "$1 per second", options: .regularExpression
    )
    .replacingOccurrences(of: "%", with: " percent")
    .replacingOccurrences(of: "\u{202f}", with: " ")
    .replacingOccurrences(of: "\u{a0}", with: " ")
    .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func conversational(_ text: String) -> String {
    var line = readable(text)
    for (word, spoken) in [
      ("CPU", "C P U"), ("GPU", "G P U"), ("AI", "ay eye"), ("Wi-Fi", "Wi Fi"),
      ("Jobdeck", "Job Deck"),
    ] {
      line = line.replacingOccurrences(
        of: #"\b"# + word + #"\b"#, with: spoken, options: .regularExpression)
    }
    // Speak clock times explicitly, leaving durations and decimal readings intact.
    let pattern = #"\b(1[0-2]|0?[1-9]):([0-5][0-9])\s*([AaPp])\.?[Mm](?=\s|$|[,.!?])"#
    if let regex = try? NSRegularExpression(pattern: pattern) {
      let original = line as NSString
      for m in regex.matches(in: line, range: NSRange(location: 0, length: original.length))
        .reversed()
      {
        let hour = Int(original.substring(with: m.range(at: 1))) ?? 0
        let minute = Int(original.substring(with: m.range(at: 2))) ?? 0
        let suffix = original.substring(with: m.range(at: 3)).uppercased() == "A" ? "ay" : "P"
        let mins = minute == 0 ? "" : (minute < 10 ? " oh \(minute)" : " \(minute)")
        if let r = Range(m.range, in: line) {
          line.replaceSubrange(r, with: "\(hour)\(mins) \(suffix) M")
        }
      }
    }
    return line
  }

  static func segments(_ line: String) -> [String] {
    // Short first buffer for fast onset, then synthesize the next phrase during playback.
    var chunks = [String]()
    var active = ""
    for part in line.split(whereSeparator: { $0.isWhitespace }) {
      let limit = chunks.isEmpty ? 150 : 270
      if !active.isEmpty && active.count + part.count + 1 > limit {
        chunks.append(active)
        active = ""
      }
      if !active.isEmpty { active += " " }
      active += part
      if active.count >= 50 && ".!?".contains(active.last ?? " ") {
        chunks.append(active)
        active = ""
      }
    }
    if !active.isEmpty { chunks.append(active) }
    return chunks
  }
}

// Only the signed helper resource and the versioned local pack are used.
// A serial pipe carries JSON requests and bounded, length-prefixed WAV replies.
final class NeuralWorker: @unchecked Sendable {
  struct Request: Encodable { let text: String, voice: String, speed: Double }
  static let root = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".local/share/mac-job-dashboard/voices/kokoro-1")
  static var script: URL? { Bundle.main.url(forResource: "neural_voice", withExtension: "py") }
  static var available: Bool {
    let fm = FileManager.default
    guard script != nil, DeepClean.direct(root),
      let attrs = try? fm.attributesOfItem(atPath: root.path),
      (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
      ((attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0o777) & 0o077 == 0
    else { return false }
    return fm.isExecutableFile(atPath: root.appendingPathComponent("runtime/bin/python").path)
      && ["voices-v1.0.bin", "kokoro-v1.0.onnx"].allSatisfy {
        fm.isReadableFile(atPath: root.appendingPathComponent($0).path)
      }
  }
  private let process = Process()
  private let input = Pipe(), output = Pipe()
  private let queue = DispatchQueue(label: "local.jobdeck.voice", qos: .userInitiated)
  var running: Bool { process.isRunning }
  init(script: URL) throws {
    process.executableURL = Self.root.appendingPathComponent("runtime/bin/python")
    process.arguments = ["-I", "-B", "-u", script.path]
    process.environment = [
      "PATH": "/usr/bin:/bin", "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
      "LANG": "en_US.UTF-8",
    ]
    process.currentDirectoryURL = Self.root
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
  }
  func stop() { if process.isRunning { process.terminate() } }
  deinit { stop() }
  private func read(_ count: Int) throws -> Data {
    var bytes = Data()
    while bytes.count < count {
      guard let block = try output.fileHandleForReading.read(upToCount: count - bytes.count),
        !block.isEmpty
      else { throw CocoaError(.fileReadCorruptFile) }
      bytes.append(block)
    }
    return bytes
  }
  func render(_ text: String, voice: NeuralVoice, speed: Double) async throws -> Data {
    let request = Request(text: text, voice: voice.rawValue, speed: min(1.25, max(0.75, speed)))
    return try await withCheckedThrowingContinuation { continuation in
      queue.async { [self] in
        let timeout = DispatchWorkItem { [weak self] in self?.stop() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 12, execute: timeout)
        defer { timeout.cancel() }
        do {
          var json = try JSONEncoder().encode(request)
          guard json.count < 16384, running else { throw CocoaError(.fileReadCorruptFile) }
          json.append(10)
          try input.fileHandleForWriting.write(contentsOf: json)
          let count = try read(4).reduce(0) { ($0 << 8) + Int($1) }
          guard (45...5_000_000).contains(count) else { throw CocoaError(.fileReadCorruptFile) }
          let data = try read(count)
          guard data.starts(with: Data("RIFF".utf8)) else { throw CocoaError(.fileReadCorruptFile) }
          continuation.resume(returning: data)
        } catch { continuation.resume(throwing: error) }
      }
    }
  }
}
