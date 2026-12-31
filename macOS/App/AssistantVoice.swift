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
  // Optional for settings saved before local neural voices were introduced.
  var useNeural: Bool?
  var neuralVoice: NeuralVoice?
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
    let line = SpeechText.readable(text)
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
  private var worker: NeuralWorker?
  private var renderTask: Task<Void, Never>?
  private var releaseTask: Task<Void, Never>?
  private var player: AVAudioPlayer?
  private var generation = UUID()
  @Published private(set) var neuralAvailable = NeuralWorker.available
  @Published private(set) var fallback = ""
  var usesNeural: Bool { profile.useNeural != false && neuralAvailable }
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
      if !usesNeural { releaseWorker() }
      fallback = ""
      defaults.set(try? JSONEncoder().encode(profile), forKey: SpeechProfile.key)
    }
  }
  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    profile = SpeechProfile.load(defaults)
    super.init()
    speaker.delegate = self
  }
  func refresh() {
    voices = ReplyVoice.installed()
    neuralAvailable = NeuralWorker.available
  }
  var focusing: () -> Bool = { false }
  var inMeeting: () -> Bool = { false }
  var discreet: Bool {
    focusing() || (defaults.object(forKey: "voice.quiet") as? Bool ?? true) && inMeeting()
  }
  private(set) var owner: UUID?
  private var completion: (() -> Void)?
  func say(_ text: String, owner: UUID? = nil, preferSystem: Bool = false, onFinish: (() -> Void)? = nil) {
    stop()
    guard !CareMonitor.isHidden, !discreet else { return }
    guard !text.isEmpty else { return }
    if voices.isEmpty { refresh() }
    fallback = ""
    self.owner = owner
    completion = onFinish
    talking = true
    let hindi = text.range(of: "[ऀ-ॿ]", options: .regularExpression) != nil
    if usesNeural && !preferSystem && !hindi {
      let lines = SpeechText.segments(SpeechText.conversational(text))
      if !lines.isEmpty && lines.allSatisfy({ $0.count <= 600 }) {
        startNeural(lines)
        return
      }
    }
    systemVoice(text, hindi: hindi)
  }
  private func systemVoice(_ text: String, hindi: Bool = false) {
    let utterance = profile.utterance(text, voices: voices)
    if hindi {
      guard let voice = AVSpeechSynthesisVoice(language: "hi-IN"), voice.language.hasPrefix("hi")
      else {
        stop()
        return
      }
      utterance.voice = voice
    }
    current = utterance
    speaker.speak(utterance)
  }
  private func releaseWorker() {
    releaseTask?.cancel()
    releaseTask = nil
    worker?.stop()
    worker = nil
  }
  private func startNeural(_ lines: [String]) {
    releaseTask?.cancel()
    let id = generation
    let voice = profile.neuralVoice ?? .heart
    let pace = profile.pace
    renderTask = Task { [weak self] in
      guard let self, generation == id else { return }
      var index = 0
      do {
        if worker?.running != true {
          guard let script = NeuralWorker.script else { throw CocoaError(.fileNoSuchFile) }
          worker = try NeuralWorker(script: script)
        }
        guard let worker else { throw CocoaError(.fileNoSuchFile) }
        var buffered = try await worker.render(lines[0], voice: voice, speed: pace)
        while index < lines.count {
          guard generation == id, !Task.isCancelled else { return }
          guard !CareMonitor.isHidden, !discreet else {
            stop()
            return
          }
          let audio = try AVAudioPlayer(data: buffered)
          audio.volume = Float(min(1, max(0.1, profile.volume)))
          audio.isMeteringEnabled = true
          player = audio
          guard audio.play() else { throw CocoaError(.fileReadUnknown) }
          index += 1
          let nextLine = index < lines.count ? lines[index] : nil
          let next = nextLine.map { line in
            Task { try await worker.render(line, voice: voice, speed: pace) }
          }
          while audio.isPlaying {
            guard generation == id, !Task.isCancelled else { return }
            guard !CareMonitor.isHidden, !discreet else {
              stop()
              return
            }
            audio.updateMeters()
            beat = min(1, Double(pow(10, audio.averagePower(forChannel: 0) / 32)) * 1.8)
            try await Task.sleep(for: .milliseconds(45))
          }
          guard generation == id else { return }
          player = nil
          beat = 0
          if let next { buffered = try await next.value }
        }
        guard generation == id else { return }
        releaseTask = Task { [weak self] in
          try? await Task.sleep(for: .seconds(90))
          guard !Task.isCancelled else { return }
          self?.releaseWorker()
        }
        renderTask = nil
        owner = nil
        talking = false
        let done = completion
        completion = nil
        done?()
      } catch {
        guard generation == id, !Task.isCancelled else { return }
        player?.stop()
        player = nil
        renderTask = nil
        releaseWorker()
        guard !CareMonitor.isHidden, !discreet else {
          stop()
          return
        }
        fallback = "Neural playback unavailable. Using your Apple voice."
        systemVoice(lines.dropFirst(index).joined(separator: " "))
      }
    }
  }
  func stop() {
    generation = UUID()
    if renderTask != nil {
      renderTask?.cancel()
      renderTask = nil
      releaseWorker()
    }
    player?.stop()
    player = nil
    beat = 0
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
      Picker(
        "Speech engine",
        selection: Binding(get: { reply.usesNeural }, set: { reply.profile.useNeural = $0 })
      ) {
        Text("Kokoro · Neural").tag(true).disabled(!reply.neuralAvailable)
        Text("Apple voices").tag(false)
      }.pickerStyle(.segmented).labelsHidden()
      if reply.usesNeural {
        Picker(
          "English voice",
          selection: Binding(
            get: { profile.neuralVoice ?? .heart }, set: { reply.profile.neuralVoice = $0 })
        ) {
          ForEach(NeuralVoice.allCases, id: \.self) { voice in Text(voice.label).tag(voice) }
        }
        Label("On this Mac · English neural speech", systemImage: "waveform").foregroundStyle(
          mintLight)
        if !reply.fallback.isEmpty { Text(reply.fallback).foregroundStyle(gold) }
      } else {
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
            Text("Saved voice unavailable. Using the closest installed voice.").foregroundStyle(
              gold)
          }
        } else {
          Text("Using the default English voice.").foregroundStyle(steel)
        }
      }
      Divider()
      adjustment("Speed", $reply.profile.pace, 0.75...1.25)
      if !reply.usesNeural { adjustment("Pitch", $reply.profile.pitch, 0.8...1.2) }
      adjustment("Volume", $reply.profile.volume, 0.1...1.0)
      HStack {
        Button {
          if reply.talking {
            reply.stop()
          } else {
            reply.say(
              "Good morning. You’ve got about twenty minutes before your next meeting. Would you like a quick update?"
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
        reply.usesNeural
          ? "Hindi replies use an installed Apple voice. Your Apple voice settings are kept for fallback."
          : (reply.neuralAvailable
            ? "Choose an installed accent or add Enhanced voices in System Settings → Accessibility."
            : "Using macOS speech. Install the optional Kokoro pack using the voice setup guide, then reopen this panel.")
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
