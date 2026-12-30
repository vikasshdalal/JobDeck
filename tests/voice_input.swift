import AVFoundation
import Speech

// Input is a synthetic 48 kHz mono file. No physical microphone or audio output.
@main struct VoiceCheck {
  @MainActor static func main() async throws {
    if CommandLine.arguments.dropFirst(2).first == "--command" {
      guard #available(macOS 26, *) else { throw Engine.failure("On-device recognition unavailable.") }
      try await recognize()
      return
    }
    let voices = ReplyVoice.installed()
    let profile = SpeechProfile()
    if CommandLine.arguments.dropFirst().first == "--recap-only" {
      let now = Date()
      let range = Calendar.current.dateInterval(of: .day, for: now)!
      let day = HorizonDay(now: now, plan: DayPlan(meetings: [], allDay: 0, range: range),
                           start: 9, end: 17, tasks: [])
      let counts = HorizonCounts(unread: 3, due: 2, issues: 1, deadlines: 0)
      let report = HorizonReport(day: day, counts: counts, load: HorizonLoad(Readout(), trace: []), quotas: [])
      await render(profile.utterance(report.recap, voices: voices))
      return
    }
    let selected = profile.selected(voices)
    var examples = [profile]
    if let contrast = voices.first(where: {
      $0.kind != .other && $0.kind != selected?.kind && $0.accent != selected?.accent
    }) {
      examples.append(
        SpeechProfile(
          kind: contrast.kind, accent: contrast.accent, identifier: contrast.id, pace: 0.9,
          pitch: 1.05, volume: 0.75))
    }
    let key = UUID().uuidString
    let defaults = UserDefaults(suiteName: key)!
    defer { defaults.removePersistentDomain(forName: key) }
    let reply = VoiceReply(defaults: defaults)
    for example in examples {
      reply.profile = example
      precondition(VoiceReply(defaults: defaults).profile == example)
      let utterance = example.utterance(
        "You have a little time before your next meeting.", voices: voices)
      if let match = example.selected(voices) {
        precondition(utterance.voice?.identifier == match.id)
        print("Rendering", match.name, match.accent, match.kind.rawValue)
      }
      precondition(utterance.rate == AVSpeechUtteranceDefaultSpeechRate * Float(example.pace))
      precondition(
        utterance.pitchMultiplier == Float(example.pitch)
          && utterance.volume == Float(example.volume))
      await render(utterance)
    }
    var report=LaunchReport()
    report.readings[.mail] = .personal(.inbox,enabled:true,loading:false,note:nil,count:3)
    report.unread=3
    await render(profile.utterance(report.narration(.mail),voices:voices))
    await render(profile.utterance(report.summary(now:.now),voices:voices))
    let removed = SpeechProfile(identifier: "not-an-installed-voice")
    precondition(removed.selected(voices) == selected)
    precondition(removed.selected([]) == nil)
    guard #available(macOS 26, *) else { return }
    try await recognize()
  }

  @MainActor static func render(_ utterance: AVSpeechUtterance) async {
    let speaker = AVSpeechSynthesizer()
    let counts = AsyncStream<Int>.makeStream()
    speaker.write(utterance) { buffer in
      let frames = Int((buffer as? AVAudioPCMBuffer)?.frameLength ?? 0)
      if frames == 0 { counts.continuation.finish() } else { counts.continuation.yield(frames) }
    }
    var rendered = 0
    let deadline = Task {
      try? await Task.sleep(for: .seconds(8))
      counts.continuation.finish()
    }
    for await count in counts.stream {
      rendered += count
      // Some Mac voices have a one-frame trailer and no empty buffer.
      if rendered >= 4096 { break }
    }
    deadline.cancel()
    speaker.stopSpeaking(at: .immediate)
    precondition(rendered > 0)
    print("Rendered", rendered, "frames of spoken reply in memory")
  }
  @available(macOS 26, *)
  @MainActor static func recognize() async throws {
    let file = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[1]))
    let tracks = try await file.loadTracks(withMediaType: .audio)
    let reader = try AVAssetReader(asset: file)
    let output = AVAssetReaderTrackOutput(
      track: tracks[0], outputSettings: QuestionMicrophone.format.settings)
    reader.add(output)
    guard reader.startReading() else { throw reader.error! }
    var frames = [AVAudioPCMBuffer]()
    while let sample = output.copyNextSampleBuffer() {
      guard let pcm = QuestionMicrophone.decode(sample) else { fatalError("PCM conversion failed") }
      frames.append(pcm)
    }
    precondition(!frames.isEmpty)
    var submissions = [String]()
    let cancelled = SpokenQuestion { _ in fatalError("Cancelled question submitted") }
    cancelled.receive("open", listening: true) { fatalError("Unexpected stop") }
    cancelled.cancel()
    precondition(cancelled.drain() == nil)
    for index in 0...3 {
      let local = LocalDictation(locale: Locale(identifier: "en_US"))
      let question = SpokenQuestion { submissions.append($0) }
      var stopping = false
      var transcript = ""
      var done = false
      let input = try await local.begin(
        update: {
          transcript = $0
          question.receive($0, listening: !stopping) { stopping = true }
        },
        ended: { error in
          if let error { fatalError(error.localizedDescription) }
          question.drain()?()
          precondition(question.drain() == nil)
          done = true
        })
      if index == 0 {
        input(frames[0])
        local.cancel()
        continue
      }
      for frame in frames {
        input(frame)
        if index == 1 { try await Task.sleep(for: .seconds(Double(frame.frameLength) / 16000)) }
      }
      if index == 1 {
        for _ in 0..<250 where !stopping { try await Task.sleep(for: .milliseconds(20)) }
        precondition(stopping, "Question did not stop after pause")
      }
      stopping = true
      try await local.finish()
      for _ in 0..<100 where !done { try await Task.sleep(for: .milliseconds(20)) }
      print("Run", index, done, transcript)
      if CommandLine.arguments.last == "wake" {
        let question = Conversation.wake(transcript, phrase: "Hello Orbit")
        precondition(question?.lowercased().contains("memory") == true)
      }
      if CommandLine.arguments[2] == "--command" {
        let expected = DayCommand.parse(CommandLine.arguments[3])
        precondition(done && submissions.count == index && submissions.last == transcript)
        precondition(expected != nil && expected == DayCommand.parse(transcript), "Unexpected command intent")
        print("Intent match", true)
        local.cancel()
        continue
      }
      precondition(
        done && submissions.count == index && submissions.last == transcript
          && transcript.lowercased().contains(CommandLine.arguments[2])
          && transcript.lowercased().contains(CommandLine.arguments[3]))
      local.cancel()
    }
  }
}
