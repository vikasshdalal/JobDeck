import AVFoundation
import Speech
import SwiftUI

// Use the input device directly. An AVAudioEngine aggregate may negotiate
// a channel layout that a mono USB microphone cannot supply.
final class QuestionMicrophone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
  static let format = AVAudioFormat(
    commonFormat: .pcmFormatInt16, sampleRate: 16000,
    channels: 1, interleaved: true)!
  private let session = AVCaptureSession()
  private let queue = DispatchQueue(label: "local.jobdeck.voice")
  private let samples = DispatchQueue(label: "local.jobdeck.voice.samples")
  private var lastMeter = 0.0
  private var peak = 0
  var consume: (AVAudioPCMBuffer) -> Void = { _ in }
  var meter: (Double) -> Void = { _ in }
  var failed: (String) -> Void = { _ in }

  func start(_ device: AVCaptureDevice, ready: @escaping () -> Void) {
    queue.async { [self] in
      do {
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureAudioDataOutput()
        guard session.canAddInput(input) else { throw CocoaError(.fileReadUnknown) }
        session.addInput(input)
        guard session.canAddOutput(output) else { throw CocoaError(.fileReadUnknown) }
        session.addOutput(output)
        output.audioSettings = Self.format.settings
        output.setSampleBufferDelegate(self, queue: samples)
        session.startRunning()
        guard session.isRunning else { throw CocoaError(.fileReadUnknown) }
        ready()
      } catch {
        failed("Could not open \(device.localizedName). Check Sound → Input and try again.")
      }
    }
  }
  func stop() {
    queue.async { [self] in
      session.stopRunning()
      for output in session.outputs {
        (output as? AVCaptureAudioDataOutput)?.setSampleBufferDelegate(nil, queue: nil)
      }
    }
  }

  static func decode(_ sample: CMSampleBuffer) -> AVAudioPCMBuffer? {
    let count = CMSampleBufferGetNumSamples(sample)
    guard count > 0, let desc = CMSampleBufferGetFormatDescription(sample),
      let source = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee,
      source.mFormatID == kAudioFormatLinearPCM, source.mChannelsPerFrame == 1,
      source.mSampleRate == format.sampleRate, source.mBitsPerChannel == 16,
      let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))
    else { return nil }
    pcm.frameLength = pcm.frameCapacity
    guard
      CMSampleBufferCopyPCMDataIntoAudioBufferList(
        sample, at: 0, frameCount: Int32(count),
        into: pcm.mutableAudioBufferList) == noErr
    else { return nil }
    return pcm
  }
  func captureOutput(
    _ output: AVCaptureOutput, didOutput sample: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard let pcm = Self.decode(sample), let data = pcm.int16ChannelData?[0] else {
      failed("Unsupported microphone format. Choose another input in Sound settings.")
      return
    }
    consume(pcm)
    for i in 0..<Int(pcm.frameLength) { peak = max(peak, abs(Int(data[i]))) }
    let now = ProcessInfo.processInfo.systemUptime
    if now - lastMeter >= 0.1 {
      meter(min(1, Double(peak) / 8192))
      lastMeter = now
      peak = 0
    }
  }
}

@available(macOS 26, *)
@MainActor final class LocalDictation {
  let transcriber: SpeechTranscriber
  let analyzer: SpeechAnalyzer
  private let stream = AsyncStream<AnalyzerInput>.makeStream()
  private var results: Task<Void, Never>?
  init(locale: Locale) {
    let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
    transcriber = module
    analyzer = SpeechAnalyzer(modules: [module])
  }
  func begin(update: @escaping (String) -> Void, ended: @escaping (Error?) -> Void) async throws
    -> (AVAudioPCMBuffer) -> Void
  {
    try await analyzer.prepareToAnalyze(in: QuestionMicrophone.format)
    let continuation = stream.continuation
    let module = transcriber
    results = Task {
      var final = ""
      do {
        for try await part in module.results {
          guard !Task.isCancelled else { return }
          let words = String(part.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
          let combined = [final, words].filter { !$0.isEmpty }.joined(separator: " ")
          if !combined.isEmpty { update(combined) }
          if part.isFinal { final = combined }
        }
        if !Task.isCancelled { ended(nil) }
      } catch { if !Task.isCancelled { ended(error) } }
    }
    do { try await analyzer.start(inputSequence: stream.stream) } catch {
      cancel()
      throw error
    }
    return { pcm in continuation.yield(AnalyzerInput(buffer: pcm)) }
  }
  func finish() async throws {
    stream.continuation.finish()
    try await analyzer.finalizeAndFinishThroughEndOfInput()
  }
  func cancel() {
    results?.cancel()
    stream.continuation.finish()
    Task { [analyzer] in await analyzer.cancelAndFinishNow() }
  }
}

// Only the latest phrase may end a session. Final corrections can still arrive
// between stopping the microphone and draining the recognition stream.
@MainActor final class SpokenQuestion {
  private(set) var words = ""
  private var timer: Task<Void, Never>?
  private var submit: ((String) -> Void)?
  init(submit: @escaping (String) -> Void) { self.submit = submit }
  func receive(_ text: String, listening: Bool, finish: @escaping () -> Void) {
    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard submit != nil, !clean.isEmpty, clean != words else { return }
    words = clean
    timer?.cancel()
    guard listening else { return }
    timer = Task {
      do { try await Task.sleep(for: .milliseconds(1550)) } catch { return }
      finish()
    }
  }
  func cancel() {
    timer?.cancel()
    timer = nil
    submit = nil
  }
  func drain() -> (() -> Void)? {
    defer { cancel() }
    guard let submit, !words.isEmpty else { return nil }
    let text = words
    return { submit(text) }
  }
}

@MainActor final class VoiceInput: ObservableObject {
  @Published private(set) var active = false
  @Published private(set) var recording = false
  @Published private(set) var level = 0.0
  @Published private(set) var status = ""
  private var microphone: QuestionMicrophone?
  private var recognizer: SFSpeechRecognizer?
  private var task: SFSpeechRecognitionTask?
  private var finishAudio: (() -> Void)?
  private var abort: (() -> Void)?
  private var token = UUID()
  private var phrase: SpokenQuestion?
  private var receivedAudio = false
  private var hasSignal = false

  func stop(_ message: String = "") {
    token = UUID()
    phrase?.cancel()
    phrase = nil
    microphone?.stop()
    microphone = nil
    abort?()
    abort = nil
    finishAudio = nil
    task?.cancel()
    task = nil
    recognizer = nil
    recording = false
    active = false
    level = 0
    status = message
  }
  private func complete(_ error: Error?, id: UUID) {
    guard token == id else { return }
    if let submit = phrase?.drain() {
      stop(error == nil ? "Microphone off" : "Using the last recognized words")
      submit()
    } else if let error {
      let code = (error as NSError).code
      stop(
        "On-device recognition failed (\(code)). Check the selected dictation model in Keyboard settings."
      )
    } else if !hasSignal {
      stop("No sound detected. Check the microphone mute switch and Sound → Input.")
    } else {
      stop("No words recognized. Press Speak and try a shorter question.")
    }
  }
  func finish() {
    guard recording else {
      stop("Microphone off")
      return
    }
    let id = token
    microphone?.stop()
    microphone = nil
    recording = false
    level = 0
    status = "Finishing question…"
    finishAudio?()
    Task {
      try? await Task.sleep(for: .seconds(4))
      if token == id { complete(nil, id: id) }
    }
  }
  func start(update: @escaping (String) -> Void, submit: @escaping (String) -> Void) async {
    guard !active else { return }
    stop()
    let id = token
    active = true
    phrase = SpokenQuestion(submit: submit)
    receivedAudio = false
    hasSignal = false
    status = "Checking microphone access…"
    let allowed = await AVCaptureDevice.requestAccess(for: .audio)
    guard token == id else { return }
    guard allowed else {
      stop("Allow Jobdeck in Privacy & Security → Microphone.")
      return
    }
    guard let device = AVCaptureDevice.default(for: .audio) else {
      stop("No microphone available. Check Sound → Input.")
      return
    }
    let language = UserDefaults.standard.string(forKey:"voice.locale") ?? "en-US"
    status = "Preparing on-device \(language) recognition…"
    let mic = QuestionMicrophone()
    let text: (String) -> Void = { [weak self] words in
      guard let self, self.token == id, !words.isEmpty else { return }
      self.phrase?.receive(words, listening: self.recording) { [weak self] in
        guard let self, self.token == id, self.recording else { return }
        self.finish()
      }
      update(words)
    }
    let ended: (Error?) -> Void = { [weak self] error in self?.complete(error, id: id) }
    if #available(macOS 26, *), SpeechTranscriber.isAvailable,
      let locale = await SpeechTranscriber.installedLocales.first(where: {
        $0.identifier.replacingOccurrences(of:"_",with:"-") == language
      })
    {
      guard token == id else { return }
      let local = LocalDictation(locale: locale)
      do {
        mic.consume = try await local.begin(update: text, ended: ended)
      } catch {
        if token == id { complete(error, id: id) }
        return
      }
      guard token == id else {
        local.cancel()
        return
      }
      abort = { local.cancel() }
      finishAudio = { Task { do { try await local.finish() } catch { ended(error) } } }
    } else {
      guard token == id else { return }
      let permission = await withCheckedContinuation { c in
        SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
      }
      guard token == id else { return }
      guard permission == .authorized else {
        stop("Allow Jobdeck in Privacy & Security → Speech Recognition.")
        return
      }
      guard let engine = SFSpeechRecognizer(locale: Locale(identifier: language)),
        engine.supportsOnDeviceRecognition, engine.isAvailable
      else {
        stop("On-device \(language) recognition unavailable. Check Dictation in Keyboard settings.")
        return
      }
      recognizer = engine
      let request = SFSpeechAudioBufferRecognitionRequest()
      request.requiresOnDeviceRecognition = true
      request.shouldReportPartialResults = true
      mic.consume = { request.append($0) }
      finishAudio = { request.endAudio() }
      task = engine.recognitionTask(with: request) { result, error in
        Task { @MainActor in
          if let result { text(result.bestTranscription.formattedString) }
          if result?.isFinal == true || error != nil { ended(error) }
        }
      }
    }
    // The privacy prompt can dismiss just before AppKit restores focus.
    for _ in 0..<10 where !NSApp.isActive {
      try? await Task.sleep(for: .milliseconds(100))
      guard token == id else { return }
    }
    guard NSApp.isActive else {
      stop("Return to Jobdeck and press Speak.")
      return
    }
    let name = device.localizedName
    microphone = mic
    mic.failed = { [weak self] message in
      Task { @MainActor in if let self, self.token == id { self.stop(message) } }
    }
    mic.meter = { [weak self] value in
      Task { @MainActor in
        guard let self, self.token == id, self.recording else { return }
        self.receivedAudio = true
        self.level = value
        if !self.hasSignal && value > 0.012 {
          self.hasSignal = true
          self.status = "Listening locally · " + name
        }
      }
    }
    status = "Opening " + name + "…"
    mic.start(device) { [weak self] in
      Task { @MainActor in
        guard let self, self.token == id else { return }
        guard NSApp.isActive else {
          self.stop()
          return
        }
        self.recording = true
        self.status = "Listening locally · " + name
        try? await Task.sleep(for: .seconds(4))
        guard self.token == id, self.recording else { return }
        if !self.receivedAudio {
          self.stop("No audio from \(name). Check Sound → Input and try again.")
          return
        }
        if !self.hasSignal { self.status = "Waiting for sound · check mute on " + name }
        try? await Task.sleep(for: .seconds(14))
        if self.token == id && self.recording { self.finish() }
      }
    }
  }
}
