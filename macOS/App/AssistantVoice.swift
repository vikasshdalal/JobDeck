import AVFoundation
import SwiftUI

struct ReplyVoice: Identifiable, Equatable {
  enum Kind: String, Codable, CaseIterable {
    case any = "All"
    case female = "Female"
    case male = "Male"
    case other = "Other"
  }
  let id: String
  let name: String
  let accent: String
  let kind: Kind
  let quality: AVSpeechSynthesisVoiceQuality
  var label: String {
    switch quality {
    case .premium: return name + " · Premium"
    case .enhanced: return name + " · Enhanced"
    default: return name
    }
  }
  static func region(_ accent: String) -> String {
    let locale = Locale(identifier: "en")
    return Locale(identifier: accent).region.flatMap {
      locale.localizedString(forRegionCode: $0.identifier)
    } ?? accent
  }
  static func installed() -> [Self] {
    let preferred = AVSpeechSynthesisVoice(language: "en-US")?.identifier
    var seen = Set<String>()
    return AVSpeechSynthesisVoice.speechVoices().compactMap { voice -> Self? in
      guard voice.language.hasPrefix("en-"), voice.voiceTraits.isEmpty,
        seen.insert(voice.identifier).inserted
      else { return nil }
      let kind: Kind = voice.gender == .male ? .male : voice.gender == .female ? .female : .other
      return Self(
        id: voice.identifier, name: voice.name, accent: voice.language, kind: kind,
        quality: voice.quality)
    }.sorted {
      if $0.quality != $1.quality { return $0.quality.rawValue > $1.quality.rawValue }
      if ($0.id == preferred) != ($1.id == preferred) { return $0.id == preferred }
      if ($0.kind == .other) != ($1.kind == .other) { return $1.kind == .other }
      if $0.accent != $1.accent {
        return $0.accent == "en-US" || ($1.accent != "en-US" && $0.accent < $1.accent)
      }
      return $0.name == $1.name ? $0.id < $1.id : $0.name < $1.name
    }
  }
}

struct SpeechProfile: Codable, Equatable {
  var kind = ReplyVoice.Kind.any
  var accent = ""
  var identifier = ""
  var pace = 1.0
  var pitch = 1.0
  var volume = 1.0
  static let key = "briefing.replyVoice"
  static func load(_ defaults: UserDefaults) -> Self {
    guard let data = defaults.data(forKey: key),
      let value = try? JSONDecoder().decode(Self.self, from: data)
    else { return Self() }
    return value
  }
  func matches(_ voices: [ReplyVoice]) -> [ReplyVoice] {
    voices.filter { (kind == .any || $0.kind == kind) && (accent.isEmpty || $0.accent == accent) }
  }
  func selected(_ voices: [ReplyVoice]) -> ReplyVoice? {
    let choices = matches(voices)
    return choices.first { $0.id == identifier } ?? choices.first
      ?? voices.first { $0.accent == accent } ?? voices.first { $0.kind == kind } ?? voices.first
  }
  func utterance(_ text: String, voices: [ReplyVoice]) -> AVSpeechUtterance {
    var line = text.replacingOccurrences(of: " · ", with: ", ")
      .replacingOccurrences(of: "\n", with: " ")
    for (unit, name) in [
      ("KB", "kilobytes"), ("MB", "megabytes"), ("GB", "gigabytes"), ("TB", "terabytes"),
    ] {
      line = line.replacingOccurrences(
        of: #"\b"# + unit + #"\b"#, with: name, options: .regularExpression)
    }
    line = line.replacingOccurrences(of: "/s", with: " per second")
      .replacingOccurrences(of: "%", with: " percent")
    let speech = AVSpeechUtterance(string: line)
    speech.voice =
      selected(voices).flatMap { AVSpeechSynthesisVoice(identifier: $0.id) }
      ?? AVSpeechSynthesisVoice(language: "en-US")
    speech.rate = AVSpeechUtteranceDefaultSpeechRate * Float(min(1.25, max(0.75, pace)))
    speech.pitchMultiplier = Float(min(1.2, max(0.8, pitch)))
    speech.volume = Float(min(1, max(0.1, volume)))
    return speech
  }
}

@MainActor final class VoiceReply: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
  private let speaker = AVSpeechSynthesizer()
  private let defaults: UserDefaults
  private var current: AVSpeechUtterance?
  @Published private(set) var talking = false
  @Published private(set) var beat = 0.0
  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange,
    utterance: AVSpeechUtterance
  ) {
    Task { @MainActor in
      guard current === utterance else { return }
      beat = min(1, 0.18 + Double(range.length) * 0.12)
    }
  }
  @Published private(set) var voices: [ReplyVoice] = []
  @Published var profile: SpeechProfile {
    didSet {
      guard profile != oldValue else { return }
      if talking { stop() }
      defaults.set(try? JSONEncoder().encode(profile), forKey: SpeechProfile.key)
    }
  }
  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    profile = SpeechProfile.load(defaults)
    super.init()
    speaker.delegate = self
  }
  func refresh() { voices = ReplyVoice.installed() }
  var focusing: () -> Bool = { false }
  var inMeeting: () -> Bool = { false }
  var discreet: Bool { focusing() || (defaults.object(forKey: "voice.quiet") as? Bool ?? true) && inMeeting() }
  private(set) var owner: UUID?
  private var completion: (() -> Void)?
  func say(_ text: String, owner: UUID? = nil, onFinish: (() -> Void)? = nil) {
    stop()
    guard !CareMonitor.isHidden, !discreet else { return }
    guard !text.isEmpty else { return }
    if voices.isEmpty { refresh() }
    let utterance = profile.utterance(text, voices: voices)
    if text.range(of: "[ऀ-ॿ]", options: .regularExpression) != nil {
      guard let hindi = AVSpeechSynthesisVoice(language: "hi-IN"), hindi.language.hasPrefix("hi")
      else { return }
      utterance.voice = hindi
    }
    self.owner = owner
    completion = onFinish
    current = utterance
    talking = true
    speaker.speak(utterance)
  }
  func stop() {
    owner = nil
    completion = nil
    current = nil
    talking = false
    speaker.stopSpeaking(at: .immediate)
  }
  nonisolated private func finished(_ utterance: AVSpeechUtterance, completed: Bool = false) {
    Task { @MainActor in
      if current === utterance {
        current = nil
        owner = nil
        talking = false
        let next = completion
        completion = nil
        if completed { next?() }
      }
    }
  }
  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
  ) { finished(utterance, completed: true) }
  nonisolated func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
  ) { finished(utterance) }
}

struct AssistantVoiceSettings: View {
  @ObservedObject var reply: VoiceReply
  @Environment(\.dismiss) private var dismiss
  private var profile: SpeechProfile { reply.profile }
  private var accents: [String] {
    Set(reply.voices.map(\.accent)).sorted { ReplyVoice.region($0) < ReplyVoice.region($1) }
  }
  private var choices: [ReplyVoice] { profile.matches(reply.voices) }
  private var kind: Binding<ReplyVoice.Kind> {
    Binding(
      get: { profile.kind },
      set: { value in
        var p = profile
        p.kind = value
        p.identifier = ""
        if p.matches(reply.voices).isEmpty { p.accent = "" }
        reply.profile = p
      })
  }
  private var accent: Binding<String> {
    Binding(
      get: { accents.contains(profile.accent) ? profile.accent : "" },
      set: { value in
        var p = profile
        p.accent = value
        p.identifier = ""
        if p.matches(reply.voices).isEmpty { p.kind = .any }
        reply.profile = p
      })
  }
  private func adjustment(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>)
    -> some View
  {
    HStack {
      Text(name).foregroundStyle(steel).frame(width: 64, alignment: .leading)
      Slider(value: value, in: range, step: 0.05).accessibilityLabel(name)
      Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
        .monospacedDigit().frame(width: 46, alignment: .trailing)
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Label("Assistant voice", systemImage: "waveform").font(.title2.bold()).foregroundStyle(ice)
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
      Picker("Voice type", selection: kind) {
        ForEach(ReplyVoice.Kind.allCases, id: \.self) { k in
          Text(k.rawValue).tag(k).disabled(k != .any && !reply.voices.contains { $0.kind == k })
        }
      }.pickerStyle(.segmented).labelsHidden()
      Picker("English accent", selection: accent) {
        Text("All regions").tag("")
        ForEach(accents, id: \.self) { code in Text(ReplyVoice.region(code)).tag(code) }
      }
      Picker(
        "Voice",
        selection: Binding(
          get: {
            choices.contains { $0.id == profile.identifier } ? profile.identifier : ""
          }, set: { reply.profile.identifier = $0 })
      ) {
        Text("Automatic").tag("")
        ForEach(choices) { voice in
          Text(voice.label + " · " + ReplyVoice.region(voice.accent)).tag(voice.id)
        }
      }
      if let selected = profile.selected(reply.voices) {
        Label(
          selected.label + " · " + ReplyVoice.region(selected.accent),
          systemImage: "speaker.wave.2.fill"
        )
        .font(.callout.bold()).foregroundStyle(mintLight)
        if (!profile.identifier.isEmpty && selected.id != profile.identifier) || choices.isEmpty {
          Text("Saved voice unavailable. Using the closest installed voice.").foregroundStyle(gold)
        }
      } else {
        Text("Using the default English voice.").foregroundStyle(steel)
      }
      Divider()
      adjustment("Speed", $reply.profile.pace, 0.75...1.25)
      adjustment("Pitch", $reply.profile.pitch, 0.8...1.2)
      adjustment("Volume", $reply.profile.volume, 0.1...1.0)
      HStack {
        Button {
          if reply.talking {
            reply.stop()
          } else {
            reply.say(
              "Hi, I’m your Jobdeck assistant. Here’s how I’ll sound when you ask about your day, your Mac, or your next appointment."
            )
          }
        } label: {
          Label(
            reply.talking ? "Stop preview" : "Preview voice",
            systemImage: reply.talking ? "stop.fill" : "play.fill")
        }.buttonStyle(ControlStyle(tint: ice))
        Spacer()
        Button("Reset") { reply.profile = SpeechProfile() }
      }
      Text(
        "Uses English voices on this Mac. Add Enhanced or Premium voices in System Settings → Accessibility, then reopen this panel. Speech input stays in US English."
      )
      .font(.caption).foregroundStyle(steel).fixedSize(horizontal: false, vertical: true)
    }.padding(20).frame(width: 406).preferredColorScheme(.dark).tint(ice)
      .onAppear {
        reply.stop()
        reply.refresh()
      }
      .onDisappear { reply.stop() }
  }
}
