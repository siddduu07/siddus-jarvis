import AVFoundation
import Speech

/// Speaks replies aloud.
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private var done: (() -> Void)?
    private let voice: AVSpeechSynthesisVoice? = {
        // Best installed British voice, preferring Daniel. Better ones can be
        // downloaded in System Settings > Accessibility > Spoken Content.
        let british = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-GB" }
        return british.max { a, b in
            (a.quality.rawValue, a.name.hasPrefix("Daniel") ? 1 : 0) < (b.quality.rawValue, b.name.hasPrefix("Daniel") ? 1 : 0)
        } ?? AVSpeechSynthesisVoice(language: "en-US")
    }()

    override init() { super.init(); synth.delegate = self }

    func say(_ text: String, then: @escaping () -> Void) {
        stop()
        done = then
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = 0.52
        synth.speak(u)
    }
    /// Silences current speech; its completion still runs, once.
    func stop() {
        let d = done; done = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        d?()
    }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        DispatchQueue.main.async { let d = self.done; self.done = nil; d?() }
    }
}

enum WakeWord {
    /// Jarvis, and the ways speech recognition may spell it.
    private static let pattern = #"\b(jarvis|jervis|javis|jarvish|jarvus|travis)\b[\s,.!?]*"#

    /// What follows the first "Jarvis" anywhere in the text, or nil when it wasn't said.
    static func command(in text: String) -> String? { rest(of: text, after: pattern) }
    /// The same, but only when the text starts with the name, so "search for Jarvis" stays whole.
    static func leading(in text: String) -> String? { rest(of: text, after: #"^\W*((hey|hi|ok|okay|hello)\W+)?"# + pattern) }

    private static func rest(of text: String, after p: String) -> String? {
        guard let r = text.range(of: p, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return String(text[r.upperBound...]).trimmingCharacters(in: .whitespaces)
    }
}

/// Listens on the microphone. Everything except the audio tap runs on the main queue.
/// Speech is recognised on this Mac; audio is never sent anywhere.
final class Listener {
    enum Mode { case off, waiting, capturing }

    var onWake: () -> Void = {}
    var onPartial: (String) -> Void = { _ in }
    /// The command, and the sound of it being said.
    var onCommand: (String, [Float]) -> Void = { _, _ in }
    /// Just the name was said, with nothing after it.
    var onCalled: () -> Void = {}
    /// The name was said at the start of a sentence while already listening.
    var onNamed: () -> Void = {}
    /// A short gap: a chance to start thinking before it's certain the command is over.
    var onPause: (String) -> Void = { _ in }
    var onTimeout: () -> Void = {}
    var onLevel: (Float) -> Void = { _ in }
    var onError: (String) -> Void = { _ in }

    /// Names worth listening for: the wake word and the apps on this Mac.
    static let hints: [String] = ["Jarvis", "Hey Jarvis", "open the browser", "YouTube"] + NepaliDate.months + ["Dashain", "Tihar", "Nepali date", "Bikram Sambat", "Kathmandu"] + Actions.installedApps().map { $0.deletingPathExtension().lastPathComponent }.prefix(75)

    private(set) var mode = Mode.off
    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let sink = Sink()
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var command = ""
    private var lastText = ""
    private var wokeHere = false
    private let recorder = Recorder()
    private var speechStart: Date?
    private var timer: Timer?
    private var early: Timer?
    private var observer: NSObjectProtocol?

    /// Hands microphone buffers to whichever recognition request is current.
    private final class Sink {
        private let lock = NSLock()
        private var request: SFSpeechAudioBufferRecognitionRequest?
        func set(_ r: SFSpeechAudioBufferRecognitionRequest?) {
            lock.lock(); let old = request; request = r; lock.unlock()
            old?.endAudio()
        }
        func append(_ b: AVAudioPCMBuffer) { lock.lock(); request?.append(b); lock.unlock() }
    }

    static func requestAccess(_ result: @escaping (String?) -> Void) {
        SFSpeechRecognizer.requestAuthorization { s in
            guard s == .authorized else {
                DispatchQueue.main.async { result("Speech Recognition is turned off for Jarvis. Turn it on in System Settings > Privacy & Security.") }
                return
            }
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async {
                    result(ok ? nil : "The microphone is turned off for Jarvis. Turn it on in System Settings > Privacy & Security.")
                }
            }
        }
    }

    /// Wait for the wake word.
    func wait() { begin(.waiting) }
    /// Take the next thing said as a command, without needing the wake word.
    func capture(patience: TimeInterval = 7) { begin(.capturing); if mode == .capturing { arm(patience) } }

    /// Stop recognising. Releasing the mic also turns off the menu-bar indicator.
    func pause(releaseMic: Bool = false) {
        mode = .off
        generation += 1
        timer?.invalidate(); early?.invalidate()
        sink.set(nil)
        task?.cancel(); task = nil
        if releaseMic { stopEngine() }
    }

    private func begin(_ m: Mode) {
        pause()
        guard startEngine() else { return }
        mode = m
        command = ""; lastText = ""
        speechStart = nil
        recorder.clear()
        startTask()
    }

    private func startTask() {
        wokeHere = false
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            pause(releaseMic: true)
            onError("On-device speech recognition isn't available. Turn on Dictation in System Settings > Keyboard, then reopen Jarvis.")
            return
        }
        generation += 1
        let gen = generation
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = true
        req.contextualStrings = Self.hints
        sink.set(req)
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let ended = error != nil || (result?.isFinal ?? false)
            DispatchQueue.main.async {
                guard let self, self.generation == gen else { return }
                if let text, !text.isEmpty { self.heard(text) }
                guard ended, self.generation == gen, self.mode != .off else { return }
                if self.mode == .capturing, !self.command.isEmpty { self.finish(); return }
                // The recogniser ended by itself (it does after silence): start a new one.
                self.generation += 1
                let g = self.generation
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    if self.generation == g, self.mode != .off { self.lastText = ""; self.startTask() }
                }
            }
        }
    }

    private func heard(_ text: String) {
        guard text != lastText else { return }
        lastText = text
        if mode == .capturing, speechStart == nil { speechStart = Date() }
        if mode == .waiting {
            guard let rest = WakeWord.command(in: text) else {
                arm(2)   // Talk that isn't for us: forget it once it goes quiet.
                return
            }
            mode = .capturing
            command = rest
            wokeHere = true
            speechStart = Date()
            onWake()
        } else {
            // Text from before the name was said is only there if it was said in this same stretch of listening.
            let named = wokeHere ? WakeWord.command(in: text) : WakeWord.leading(in: text)
            if named != nil { onNamed() }
            command = named ?? text
        }
        onPartial(command)
        // A video never pauses for breath, so don't wait for silence for ever.
        if !command.isEmpty, let s = speechStart, Date().timeIntervalSince(s) > 15, MainActor.assumeIsolated({ OtherSound.playing }) { finish(); return }
        arm(command.isEmpty ? 7 : MainActor.assumeIsolated { Pace.wait(after: command) })
        early?.invalidate()
        if command.isEmpty, wokeHere {
            early = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: false) { [weak self] _ in
                guard let self, self.mode == .capturing, self.command.isEmpty else { return }
                self.onCalled()
            }
        }
        guard !command.isEmpty else { return }
        early = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            guard let self, self.mode == .capturing, !self.command.isEmpty else { return }
            self.onPause(self.command)
        }
    }

    private func arm(_ seconds: TimeInterval) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            guard let self else { return }
            if self.mode == .waiting { self.wait() }
            else if self.mode == .capturing { self.finish() }
        }
    }

    private func finish() {
        let c = command
        pause()
        // Text arrives a moment after the words, so reach back a little further.
        let sound = recorder.last(Date().timeIntervalSince(speechStart ?? Date()) + 1.3)
        if c.isEmpty { onTimeout() } else { onCommand(c, sound) }
    }

    private func startEngine() -> Bool {
        if engine.isRunning { return true }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { onError("I can't find a microphone."); return false }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [sink, recorder, weak self] buffer, _ in
            sink.append(buffer)
            recorder.append(buffer)
            guard let d = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += d[i] * d[i] }
            let level = min(1, sqrt(sum / Float(buffer.frameLength)) * 12)
            DispatchQueue.main.async { self?.onLevel(level) }
        }
        do { engine.prepare(); try engine.start() } catch {
            input.removeTap(onBus: 0)
            onError("The microphone didn't start: \(error.localizedDescription)")
            return false
        }
        if observer == nil {
            // Headphones plugged in or out: the audio format changes, so start over.
            observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                guard let self else { return }
                let m = self.mode
                self.stopEngine()
                if m == .waiting { self.wait() } else if m == .capturing { self.capture() }
            }
        }
        return true
    }
    private func stopEngine() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        onLevel(0)
    }
}
