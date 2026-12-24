import AppKit

/// Ties it together: hear, plan, act, reply.
@MainActor
final class Assistant: ObservableObject {
    enum State: String { case off = "Microphone off", waiting = "Say “Jarvis”", listening = "Listening…", thinking = "Thinking…", speaking = "Speaking" }
    struct Line: Identifiable { let id = UUID(); let mine: Bool; let text: String }

    /// Goes up when the window should open.
    @Published var showWindow = 0
    @Published var state = State.off { didSet { if state != oldValue { quieten() } } }
    /// Replaced in tests.
    var playing: () -> Bool = { OtherSound.playing }
    private var askedAt: Date?   // When a question was left open while something was playing.
    @Published var lines: [Line] = [] { didSet { if lines.count > 200 { lines.removeFirst(lines.count - 200) } } }
    @Published var hearing = ""
    @Published var level: Float = 0
    @Published var problem: String?
    @Published var micOn = false
    /// From the end of a request until its answer has been spoken in full. Shows the popup.
    @Published private(set) var working = false
    @Published private(set) var pending: (() async -> String)?

    private var expecting: ((String) async -> Outcome?)?

    /// True from the first "Jarvis" until it goes quiet or the user says goodbye.
    /// While true, every sentence is a command and the name isn't needed.
    private var talking = false
    private static let patience: TimeInterval = 20

    let brain = Brain()
    private(set) lazy var actions = Actions(brain: brain)
    private let listener = Listener()
    private let speaker = Speaker()

    func start() {
        OtherSound.turnBackUp()   // In case it stopped while a video was turned down.
        actions.watchApps()
        actions.builder.onType = { [weak self] in self?.submit($0) }
        actions.alarms.onRing = { [weak self] in self?.reply($0, listenAfter: true) }
        actions.alarms.load()
        actions.onShow = { [weak self] in self?.showWindow += 1 }
        listener.onNamed = { [weak self] in self?.called = true }
        listener.onWake = { [weak self] in self?.dropOldQuestion(); self?.called = true; self?.talking = true; self?.state = .listening; Chime.play(); self?.brain.warmUp() }
        listener.onCalled = { [weak self] in self?.called = true; self?.answerCall() }
        listener.onPause = { [weak self] in if let self, self.setupStep == nil, !self.ignores($0) { self.working = true; if !self.actions.builder.active || Builder.asks($0) { self.brain.prepare($0) } } }
        listener.onPartial = { [weak self] in self?.hearing = $0 }
        listener.onCommand = { [weak self] in self?.heard($0, $1) }
        listener.onTimeout = { [weak self] in
            self?.working = false; self?.called = false
            if let self, self.setupStep != nil { self.askSetup(); return }
            self?.pending = nil; self?.expecting = nil; NSSound(named: "Bottle")?.play(); self?.rest() }
        listener.onLevel = { [weak self] in if let self, self.state == .listening || self.level != 0 { self.level = self.state == .listening ? $0 : 0 } }
        listener.onError = { [weak self] in self?.problem = $0; self?.working = false; self?.micOn = false; self?.state = .off }
        problem = Brain.problem
        voiceSet = VoicePrint.shared.enrolled
        Task.detached { _ = VoicePrint.shared.embed((0..<16000).map { sin(Float($0) * 0.1) * 0.1 }) }   // Load the voice model now, not on the first command.
        turnMicOn()
    }

    /// The microphone can stall while the Mac sleeps, so restart it.
    func wokeUp() {
        actions.alarms.check()
        guard micOn, state == .waiting || state == .listening else { return }
        listener.pause(releaseMic: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.micOn, self.state == .waiting || self.state == .listening { self.rest() } }
    }

    func toggleMic() {
        if micOn { if state == .listening { working = false }; micOn = false; talking = false; listener.pause(releaseMic: true); hearing = ""; if state != .thinking, state != .speaking { state = .off } }
        else { turnMicOn() }
    }
    private func turnMicOn() {
        Listener.requestAccess { [weak self] err in
            guard let self else { return }
            if let err { self.problem = err; return }
            self.problem = Brain.problem
            self.micOn = true
            NSSound(named: "Hero")?.play()   // "I'm on": only once the microphone really is.
            if self.state == .off { self.rest() }
            // Once per version: ask for everything Jarvis can use, so commands don't stop to ask later.
            if UserDefaults.standard.integer(forKey: "askedAccess") < 2 {
                UserDefaults.standard.set(2, forKey: "askedAccess")
                Task { await Access.askForMissing() }
            }
        }
    }

    /// Clicking the orb: hush if speaking, otherwise listen right away.
    func tapOrb() {
        switch state {
        case .speaking: speaker.stop()
        case .waiting, .listening: working = false; talking = true; called = true; state = .listening; hearing = ""; listener.capture(patience: Self.patience)
        case .off: toggleMic()
        case .thinking: break
        }
    }

    // MARK: Only my voice

    static let setupPhrases = ["Jarvis, what's the weather like today?", "Remind me to call my family tomorrow evening.", "Jarvis, open YouTube and turn the volume up.",
                               "Set an alarm for seven in the morning, please.", "This is my voice, and Jarvis should only listen to me."]
    @Published private(set) var setupStep: Int?
    @Published private(set) var voiceSet = false
    @Published private(set) var notice = ""
    @Published var onlyMyVoice = UserDefaults.standard.object(forKey: "onlyMyVoice") as? Bool ?? true { didSet { UserDefaults.standard.set(onlyMyVoice, forKey: "onlyMyVoice") } }
    private var clips: [[Float]] = []
    private var strangers = 0
    /// The last thing ignored, in case it was the owner after all. Kept in memory only.
    @Published private(set) var missed: (text: String, sound: [Float])?
    private var called = false   // Someone has just said "Jarvis", and what follows hasn't been heard yet.
    static let refusal = "You are not my lord. I only listen to my lord Siddu."
    /// Speak up only when a clearly different voice is talking to Jarvis, not for a TV or people chatting nearby.
    nonisolated static func refuses(_ text: String, owner: Bool?, called: Bool) -> Bool {
        owner == false && (called || text.range(of: #"\bjarvis\b"#, options: [.regularExpression, .caseInsensitive]) != nil)
    }

    func startVoiceSetup() {
        guard VoicePrint.shared.available else { notice = "The voice model is missing. Run build.sh again."; return }
        guard micOn else { notice = "Turn the microphone on first."; return }
        speaker.stop(); clips = []; notice = ""; setupStep = 0; pending = nil
        askSetup()
    }
    func cancelVoiceSetup() { setupStep = nil; clips = []; rest() }
    func forgetVoice() { VoicePrint.shared.forget(); voiceSet = false }
    private func askSetup() { state = .listening; hearing = ""; Chime.play(); listener.capture(patience: 30) }

    private func setupHeard(_ sound: [Float]) {
        guard let step = setupStep else { return }
        guard VoicePrint.shared.hasEnoughSpeech(sound) else { notice = "That was too short. Please read the whole line."; askSetup(); return }
        notice = ""
        clips.append(sound)
        if step + 1 < Self.setupPhrases.count { setupStep = step + 1; askSetup(); return }
        let ok = VoicePrint.shared.enroll(clips)
        setupStep = nil; clips = []; voiceSet = VoicePrint.shared.enrolled
        if ok { onlyMyVoice = true }
        reply(ok ? "Thank you. From now on I'll only listen to you." : "Those recordings sounded too different from each other. Please try again somewhere quieter.")
    }

    /// Something was said aloud: act on it only if it's the owner's voice.
    func heard(_ text: String, _ sound: [Float]) {
        if setupStep != nil { setupHeard(sound); return }
        if ignores(text) { waitForName(); return }
        let anyone = !onlyMyVoice || !voiceSet || actions.alarms.ringing != nil && Self.stopsAlarm(text)   // Anyone may stop an alarm.
        let match = anyone ? nil : VoicePrint.shared.match(sound), owner = anyone ? true : match?.ok, wasCalled = called
        called = false
        if owner == true { strangers = 0; notice = ""; missed = nil; submit(text); return }
        strangers += 1
        working = false
        missed = match == nil ? nil : (text, sound)
        notice = match.map { "I ignored “\(text)”: the voice matched \(Int(max(0, $0.score) * 100))%, and I need \(Int(($0.bar * 100).rounded(.up)))%." } ?? "I ignored that: there was too little speech to tell who it was."
        if Self.refuses(text, owner: owner, called: wasCalled) {
            // The owner may be in the middle of something, so keep that open.
            let busy = pending != nil || actions.builder.active
            if !busy { talking = false }
            // Close, but not close enough: may well be the owner, so ask again.
            if let match, !match.clearlyOther { talking = true; reply("I'm not sure that was you. Please say it again.", listenAfter: true); return }
            reply(Self.refusal, listenAfter: busy)
            return
        }
        // Keep the conversation open for the owner, but don't let a TV hold it open for ever.
        if talking, strangers < 3 || pending != nil && strangers < 5 { state = .listening; hearing = ""; listener.capture(patience: Self.patience) }
        else { strangers = 0; pending = nil; rest() }
    }

    /// While a video or music is playing, only what starts with "Jarvis" is for Jarvis.
    private func ignores(_ text: String) -> Bool {
        if called || !playing() { return false }
        return !(actions.alarms.ringing != nil && (Self.stopsAlarm(text) || text.localizedCaseInsensitiveContains("snooze")))
    }
    /// Stops taking every sentence as a command. A question Jarvis has asked stays open for a minute.
    private func waitForName() {
        if pending != nil || expecting != nil, askedAt == nil { askedAt = Date() }
        rest()
    }
    private func dropOldQuestion() {
        if let t = askedAt, Date().timeIntervalSince(t) > 60 { pending = nil; expecting = nil }
        askedAt = nil
    }
    /// Turns other sound down while listening, once the ping has been heard, and back up straight after.
    private func quieten() {
        guard state == .listening, actions.alarms.ringing == nil else { OtherSound.turnBackUp(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in if self?.state == .listening { OtherSound.turnDown() } }
    }

    /// The owner was turned away by mistake: learn from it, then do what was asked.
    func thatWasMe() {
        guard let m = missed else { return }
        missed = nil; notice = ""; strangers = 0
        guard VoicePrint.shared.learn(m.sound) else { reply("That sounded nothing like the voice I know. Please set up your voice again."); return }
        submit(m.text)
    }

    private func rest() {
        talking = false
        working = false
        // Keep listening for "stop" while an alarm rings.
        if micOn, actions.alarms.ringing != nil { hearing = ""; state = .listening; listener.capture(patience: Self.patience); return }
        hearing = ""
        if micOn { state = .waiting; listener.wait() } else { state = .off }
    }

    func submit(_ raw: String) {
        let text = (WakeWord.leading(in: raw).flatMap { $0.isEmpty ? nil : $0 } ?? raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, state != .thinking else { if state != .thinking { working = false }; return }
        speaker.stop()
        listener.pause()
        hearing = ""
        lines.append(Line(mine: true, text: text))
        state = .thinking
        working = true
        Task { let (r, ask) = await handle(text); reply(r, listenAfter: ask) }
    }

    /// Returns what to say, and whether it is waiting for an answer.
    func handle(_ text: String) async -> (String, Bool) {
        if actions.alarms.ringing != nil {
            if text.range(of: #"\bsnooze\b|\bfive more minutes\b"#, options: [.regularExpression, .caseInsensitive]) != nil { actions.alarms.snooze(); return ("Snoozed for nine minutes.", false) }
            if Self.stopsAlarm(text) { actions.alarms.stop(); return ("Alarm off.", false) }
        }
        if let action = pending {
            pending = nil
            if Self.isYes(text) { return (await action(), false) }
            if Self.isNo(text) { return ("Very well, cancelled.", false) }
            // Anything else drops the pending action and is treated as a new command.
        }
        // While a website is being built, what's said is about the page, unless it's clearly something else.
        if let o = await actions.builder.hear(text) {
            pending = o.confirm; expecting = nil
            brain.remember(user: text, reply: o.reply)
            return (o.reply, pending != nil || actions.builder.active)
        }
        let answer = expecting
        expecting = nil
        if let answer, !Self.isNo(text), let o = await answer(text) {
            pending = o.confirm; expecting = o.follow
            brain.remember(user: text, reply: o.reply)
            return (o.reply, pending != nil || expecting != nil)
        }
        if answer != nil, Self.isNo(text) { return ("Very well, I'll leave it.", false) }
        if Self.isGoodbye(text) || Self.isNo(text) { talking = false; return ("Very well. Say Jarvis when you need me.", false) }
        if text.range(of: #"^\W*(learn|set ?up|remember|train) my voice(?: again)?\W*$|^\W*only listen to me\W*$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            showWindow += 1
            Task { try? await Task.sleep(for: .seconds(4)); startVoiceSetup() }
            return ("Read each line in my window after the sound.", false)
        }
        let building = actions.builder.openQuestion != nil
        do {
            var replies: [String] = []
            for part in Brain.split(text) {
                let o = await actions.run(try await brain.plan(part), said: part)
                replies.append(o.reply)
                if let c = o.confirm { pending = c; break }
                if let f = o.follow { expecting = f; break }
            }
            var r = replies.joined(separator: " ")
            if building, pending == nil, expecting == nil, let q = actions.builder.openQuestion { r += " Now, back to your website. " + q }
            brain.remember(user: text, reply: r)
            return (r, pending != nil || expecting != nil || actions.builder.active)
        } catch {
            return (await brain.chat(text), false)
        }
    }

    nonisolated static func isYes(_ s: String) -> Bool {
        s.range(of: #"^\W*(yes|yeah|yep|yup|confirm|do it|go ahead|send it|sure)\b(?!.*\b(no|not|don't|wait|stop|cancel)\b)"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
    nonisolated static func stopsAlarm(_ s: String) -> Bool {
        s.range(of: #"^\W*(ok(ay)?\W+)?(stop|turn (it )?off|off|dismiss|quiet|enough|i'?m (up|awake)|thank(s| you)|ok(ay)?|shut up)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
    nonisolated static func isGoodbye(_ s: String) -> Bool {
        s.range(of: #"^\W*((ok|okay|no|alright|great|thanks|thank you)\W+)*(that's all|that’s all|that is all|that will be all|that'll be all|goodbye|good ?bye|bye|bye bye|stop listening|go to sleep|we're done|i'm done|see you)(\W+(for now|thanks|thank you|jarvis|now|later))*\W*$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
    nonisolated static func isNo(_ s: String) -> Bool {
        s.range(of: #"^\W*(no|nope|cancel|stop|never ?mind|don't|forget it)( (thanks|thank you|it|that|please|send it|do it))*\W*$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// "Jarvis" on its own. When a command follows in the same breath, that's answered instead.
    private func answerCall() {
        guard setupStep == nil else { return }
        listener.pause()   // So it doesn't hear itself.
        state = .speaking
        speaker.say("Yes, my lord.") { [weak self] in
            guard let self, self.state == .speaking else { return }
            if self.micOn { self.state = .listening; self.listener.capture(patience: Self.patience) } else { self.rest() }
        }
    }

    private func reply(_ text: String, listenAfter: Bool = false) {
        lines.append(Line(mine: false, text: text))
        listener.pause()   // So Jarvis never hears itself.
        state = .speaking
        // A question needs an answer, and a video mustn't be the one to give it.
        let needsName = (pending != nil || expecting != nil) && setupStep == nil && playing()
        speaker.say(needsName ? text + " Say Jarvis first, then your answer." : text) { [weak self] in
            self?.working = false
            guard let self, self.state == .speaking else { return }
            if self.micOn, self.actions.alarms.ringing == nil, self.playing() { self.waitForName() }
            else if listenAfter || self.talking, self.micOn { self.state = .listening; self.listener.capture(patience: Self.patience) } else { self.rest() }
        }
    }
}
