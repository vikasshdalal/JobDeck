import SwiftUI

enum Dialogue {
  static let sections = ["My day", "Memory", "Jobs", "WhatsApp quota", "Security"]
  static func interrupt(_ text: String, phrase: String) -> String? {
    let parts = text.split { !$0.isLetter && !$0.isNumber }
    let key = Conversation.words(phrase)
    guard (2...5).contains(key.count) else { return nil }
    for part in parts.reversed() where part.lowercased() == key[0] {
      if let rest = Conversation.wake(String(text[part.startIndex...]), phrase: phrase) {
        return rest
      }
    }
    return nil
  }
  static func topic(_ raw: String) -> String? {
    let q = raw.lowercased()
    let tokens = Set(Conversation.words(q))
    guard
      q.range(of: "[ऀ-ॿ]", options: .regularExpression) != nil
        || !tokens.isDisjoint(with: [
          "kitna", "kitni", "kitne", "bacha", "bachi", "batao", "dikhao", "aaj", "hai", "hain",
          "mera", "meri", "kya",
        ])
    else { return nil }
    for (topic, keys) in [
      ("whatsapp quota", ["व्हाट्सएप", "व्हाट्सऐप", "व्हाट्सएप्प", "कोटा", "whatsapp", "quota", "whats app"]),
      ("memory", ["मेमोरी", "रैम", "memory", "ram"]),
      ("calendar", ["कैलेंडर", "मीटिंग", "अपॉइंटमेंट", "meeting", "calendar", "appointment"]),
      ("disk", ["स्टोरेज", "डिस्क", "storage", "disk"]),
      ("cpu", ["सीपीयू", "cpu"]), ("unread mail", ["ईमेल", "मेल", "mail", "inbox"]),
      ("security", ["सुरक्षा", "security"]), ("jobs", ["जॉब", "jobs"]),
      ("my day", ["दिन", "din", "day"]),
    ] where keys.contains(where: { q.contains($0) }) { return topic }
    return nil
  }
  @MainActor static func hindi(_ topic: String, model: Dashboard) -> LiveAnswer? {
    let value: String
    let stats = model.pulse.reading
    switch topic {
    case "memory":
      value =
        "मैक की कुल मेमोरी \(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) जीबी है।"
        + (stats.memory.map { " \(Int($0.rounded())) प्रतिशत इस्तेमाल में है।" } ?? "")
    case "whatsapp quota":
      let rows = (1...2).compactMap { slot in
        model.communications.account[slot]?.today.map {
          "अकाउंट \(slot) में \($0.limit) में से \($0.remaining) प्रयास बाकी हैं।"
        }
      }
      value = rows.isEmpty ? "कोटा उपलब्ध नहीं है।" : rows.joined(separator: " ")
    case "calendar":
      value = model.day.plan.map { "आज \($0.pending(.now)) मीटिंग बाकी हैं।" } ?? "कैलेंडर उपलब्ध नहीं है।"
    case "unread mail":
      value = model.day.unread.map { "\($0) ईमेल अभी पढ़ने बाकी हैं।" } ?? "ईमेल की गिनती उपलब्ध नहीं है।"
    case "disk":
      value = stats.free.map { "डिस्क में \(capacity($0)) जगह खाली है।" } ?? "डिस्क की जानकारी उपलब्ध नहीं है।"
    case "cpu":
      value = stats.cpu.map { "सीपीयू का उपयोग \(Int($0.rounded())) प्रतिशत है।" } ?? "सीपीयू की जानकारी उपलब्ध नहीं है।"
    case "jobs":
      value =
        model.refreshed == nil
        ? "जॉब की जानकारी उपलब्ध नहीं है।" : "\(model.active.filter(\.running).count) जॉब चल रहे हैं।"
    default: return nil
    }
    return LiveAnswer(value, topic)
  }
  static func style(_ text: String, preference: Personality, concise: Bool) -> String {
    if text.range(of: "[ऀ-ॿ]", options: .regularExpression) != nil { return text }
    guard concise else { return preference.style(text) }
    // Keep decimal numbers intact and leave the full response on screen.
    guard text.count > 120, let cut = text.range(of: ". ") else { return text }
    return String(text[..<cut.lowerBound]) + "."
  }
}

struct BriefingCursor {
  var index: Int?
  mutating func step(_ q: String) -> String? {
    switch Conversation.words(q).joined(separator: " ") {
    case "start briefing", "start my briefing", "begin briefing", "walk me through my day":
      index = 0
    case "next", "next section", "continue briefing", "resume briefing", "resume my briefing":
      guard let n = index else { return nil }
      index = n + 1
    case "previous section", "back one section":
      guard let n = index else { return nil }
      index = max(0, n - 1)
    case "repeat section":
      guard index != nil else { return nil }
    case "end briefing", "stop briefing":
      index = nil
      return ""
    default: return nil
    }
    guard let index, Dialogue.sections.indices.contains(index) else {
      self.index = nil
      return ""
    }
    return Dialogue.sections[index]
  }
}

struct DialogueSettings: View {
  @AppStorage(ReplyPause.key) var pause = ReplyPause.normal
  @AppStorage("voice.locale") var locale = "en-US"
  @AppStorage("voice.continuous") var continuous = false
  @AppStorage("voice.interrupt") var interrupt = false
  @AppStorage("voice.adapt") var adaptive = true
  @AppStorage("voice.quiet") var quiet = true
  var body: some View {
    Picker("Recognition", selection: $locale) {
      Text("English · US").tag("en-US")
      Text("English · India / Hinglish").tag("en-IN")
      Text("हिन्दी / Hinglish").tag("hi-IN")
    }
    Picker("Pause before replying", selection: $pause) {
      Text("Quick · 0.6 s").tag(ReplyPause.quick)
      Text("Natural · 0.9 s").tag(ReplyPause.normal)
      Text("Relaxed · 1.5 s").tag(ReplyPause.relaxed)
    }.pickerStyle(.segmented)
    Toggle("Allow follow-ups for 25 seconds after each hands-free answer", isOn: $continuous)
    Toggle("Listen for the wake phrase during hands-free playback", isOn: $interrupt)
    Text(
      "Headphones help prevent echoes. Say the wake phrase and your new question to interrupt. Dictation requires a supported on-device language."
    ).foregroundStyle(steel)
    Toggle(
      "Shorten spoken answers during meetings, before events and under pressure", isOn: $adaptive)
    Toggle("Whisper mode · visual answers during calendar meetings", isOn: $quiet)
  }
}
