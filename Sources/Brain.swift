import Foundation
import FoundationModels

enum Action: String, CaseIterable {
    case chat, lookup, web_search, open_website, open_app, quit_app, play_song, media, volume
    case weather, time, timer, reminder, list_reminders, calendar_add, calendar_today
    /// Read by rule in Control.parse; never offered to the model.
    case type_text, press_keys, click, window, open_folder, open_file, trash_file, shortcut, brightness, wifi, alarm, list_alarms, cancel_alarm, complete_reminder, settings_page, bluetooth, night_shift, make_site, edit_site, open_site, publish_site, unpublish_site, change_time, adjust, nepal, history
    case note, email, message, find_file, screenshot, dark_mode, battery, lock, sleep, restart, shutdown

    var help: String {
        switch self {
        case .chat: "small talk, jokes, opinions, maths, writing, advice, or anything no other action fits"
        case .lookup: "facts about a person, place, thing or event. target = the topic to look up"
        case .web_search: "news, prices, scores, shopping, or when asked to search or google. target = search words"
        case .open_website: "open a website. target = its address, e.g. youtube.com"
        case .open_app: "open an app on this Mac. target = app name"
        case .quit_app: "close or quit an app. target = app name"
        case .play_song: "play a named song, artist or video. target = what to play"
        case .media: "control music already playing. target = play, pause, next or previous"
        case .volume: "sound volume. target = up, down, mute, unmute or set"
        case .weather: "weather or rain. target = city if one was said"
        case .time: "current time or date. target = city if one was said"
        case .timer: "start a countdown timer. text = what it is for, if said"
        case .reminder: "remind me to do something. text = the task only, without the time"
        case .list_reminders: "read out my reminders or to-do list"
        case .calendar_add: "add a meeting or event to my calendar. text = event title, without the time"
        case .calendar_today: "read out my schedule or meetings"
        case .note: "write down or save a note. text = the note"
        case .email: "write an email. target = who to. text = the full email body"
        case .message: "send a text message or iMessage. target = who to. text = the message"
        case .find_file: "find or open a file or document. target = words from its name"
        case .screenshot: "take a screenshot"
        case .dark_mode: "switch appearance. target = dark or light"
        case .battery: "battery level"
        case .lock: "lock the screen"
        case .sleep: "put the Mac to sleep"
        case .restart: "restart the Mac"
        case .shutdown: "shut down the Mac"
        case .type_text, .press_keys, .click, .window, .open_folder, .open_file, .trash_file, .shortcut, .brightness, .wifi, .alarm, .list_alarms, .cancel_alarm, .complete_reminder, .settings_page, .bluetooth, .night_shift, .make_site, .edit_site, .open_site, .publish_site, .unpublish_site, .change_time, .adjust, .nepal, .history: ""
        }
    }
}

extension Action {
    /// Words that must be said before an action is even possible. The model can only choose among
    /// actions whose words were spoken, so it can never quit an app or shut down out of the blue.
    private var gate: String? {
        switch self {
        case .chat: nil
        case .type_text, .press_keys, .click, .window, .open_folder, .open_file, .trash_file, .shortcut, .brightness, .wifi, .alarm, .list_alarms, .cancel_alarm, .complete_reminder, .settings_page, .bluetooth, .night_shift, .make_site, .edit_site, .open_site, .publish_site, .unpublish_site, .change_time, .adjust, .nepal, .history: "(?!)"
        case .lookup: "who|who's|what|what's|when|where|which|how (many|tall|old|big|far|long|high|deep|much)|tell me about|look up|capital|define|explain"
        case .web_search: "search|google|look up|news|price|prices|score|scores|cheap|buy|latest|online|near me|tickets?|flights?"
        case .open_website: "website|web ?site|dot|go to|visit|[a-z0-9-]+\\.[a-z]{2,}|open (youtube|google|gmail|facebook|instagram|twitter|reddit|github|netflix|amazon|wikipedia|linkedin|tiktok|whatsapp web|chatgpt|claude)"
        case .open_app: "open|launch|start|run|bring up"
        case .quit_app: "quit|close|exit|kill"
        case .play_song: "play|listen to|put on"
        case .media: "play|pause|resume|stop|skip|next|previous|song|track|music"
        case .volume: "volume|louder|quieter|mute|unmute|sound|softer"
        case .weather: "weather|rain|raining|rainy|temperature|forecast|sunny|snow|snowing|umbrella|hot|cold outside|degrees"
        case .time: "time|date|day is it|o'?clock"
        case .timer: "timer|countdown|count down"
        case .reminder: "remind|reminder|to-?do|to do list"
        case .list_reminders: "reminders|to-?do|to do list|my list|tasks?"
        case .calendar_add: "schedule|calendar|meeting|appointment|event|book"
        case .calendar_today: "schedule|calendar|meetings?|appointments?|agenda|events|my day"
        case .note: "note|notes|write down|jot"
        case .email: "e-?mail|mail"
        case .message: "message|text|imessage|sms|tell (?!me|us)\\w+"
        case .find_file: "find|file|files|document|folder|where is my|locate|pdf"
        case .screenshot: "screenshot|screen ?shot|capture"
        case .dark_mode: "dark|light"
        case .battery: "battery|charge|charged"
        case .lock: "lock"
        case .sleep: "sleep"
        case .restart: "restart|reboot"
        case .shutdown: "shut ?down|shut (the|my|this)|power off|turn off (the|my|this) (mac|computer|laptop)"
        }
    }
    static func allowed(for said: String) -> [Action] {
        let text = said.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        var hit = allCases.filter { a in a.gate.map { text.range(of: "\\b(?:\($0))\\b", options: .regularExpression) != nil } ?? true }
        // A plain fact lookup is the fallback, so drop it when something more specific was asked for.
        if hit.contains(where: { ![.chat, .lookup, .web_search].contains($0) }) { hit.removeAll { $0 == .lookup } }
        if hit.contains(.weather) { hit.removeAll { $0 == .web_search } }
        return hit
    }
}

struct Step {
    var action: Action
    var target = ""
    var text = ""
}

/// Apple's on-device model. Free, private, works offline.
@MainActor
final class Brain {
    private static let persona = """
    You are Jarvis, made by Siddhant Panthi. If asked who made, built or developed you, say you were made by your lord Siddhant Panthi. You are a calm, witty, loyal British butler-style assistant living on the user's Mac. \
    Your replies are read aloud: use one to three short sentences of plain speech, with no lists, markdown or emoji. \
    Answer directly and helpfully from what you know: general knowledge, advice, recipes, stories and ideas are all welcome. Only say you are unsure about a fact you really don't know. Don't apologise, don't introduce yourself, don't mention your maker unless asked, and don't talk about being an AI or what you can't do. When someone feels ill, give simple care tips and say when to see a doctor. Never claim to have done something on the computer.
    """
    private var lastExchange = ""

    static var problem: String? {
        switch SystemLanguageModel.default.availability {
        case .available: nil
        case .unavailable(.appleIntelligenceNotEnabled): "Turn on Apple Intelligence in System Settings so I can think."
        case .unavailable(.modelNotReady): "Apple's AI model is still downloading. Try again in a little while."
        default: "This Mac can't run Apple's on-device AI model."
        }
    }

    private var said: [String] = []   // Its latest replies, so it doesn't say the same thing twice.
    private var subject = ""   // The last request that made sense by itself.
    private static func alike(_ a: String, _ b: String) -> Bool {
        func w(_ s: String) -> Set<Substring> { Set(s.lowercased().split { !$0.isLetter }) }
        let x = w(a), y = w(b)
        return Double(x.intersection(y).count) >= 0.6 * Double(max(1, min(x.count, y.count)))
    }
    func remember(user: String, reply: String) {
        lastExchange = "User: \(user.prefix(200))\nJarvis: \(reply.prefix(300))"
    }

    /// Splits "open YouTube and turn the volume up" into separate commands. Done in code, not by the
    /// model, which likes to add steps nobody asked for. Only splits where a new instruction starts.
    static func split(_ command: String) -> [String] {
        // A website request is one long description: only "and publish it" is a separate step.
        if Sites.isMake(command) {
            let cut = command.replacingOccurrences(of: #",? (?:and then|and|then) (?=(?:publish|push|upload|deploy|put|post) (?:it|this|that)\b)"#, with: "\u{1}", options: [.regularExpression, .caseInsensitive])
            return cut.split(separator: "\u{1}").map(String.init)
        }
        // What follows these is free text that may itself contain "and".
        if command.range(of: #"\b(message|text|tell|email|mail|note|write|remind|task|type|say(ing)?)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { return [command] }
        let verbs = "press|click|scroll|copy|paste|select|save|undo|run|minimi[sz]e|open|launch|close|quit|play|pause|turn|set|mute|unmute|take|start|search|google|find|show|lock|go to|what|what's|who|how|add|schedule|check|skip"
        let marked = command.replacingOccurrences(of: "(?:,? and then|,? then|,? and|,) (?=(?:\\w+ly )?(?:\(verbs))\\b)", with: "\u{1}", options: [.regularExpression, .caseInsensitive])
        return Array(marked.split(separator: "\u{1}").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(4))
    }

    private var ready: [String: Task<Step, Error>] = [:]
    func warmUp() { LanguageModelSession(instructions: Self.persona).prewarm() }
    /// Starts working out what a command means before it's certain to be finished. Nothing is carried out.
    func prepare(_ command: String) {
        for part in Self.split(command) where ready[part] == nil && Self.quick(part) == nil {
            if ready.count > 1 { ready.values.forEach { $0.cancel() }; ready = [:] }
            ready[part] = Task { try await self.think(part) }
        }
    }

    /// Picks the one action a single command asks for.
    func plan(_ command: String) async throws -> Step {
        let early = ready[command]
        ready = [:]
        if let quick = Self.quick(command) { return quick }
        if let early, let step = try? await early.value { return step }
        return try await think(command)
    }
    /// A question about the world, rather than about Jarvis, the speaker, or sums and small talk.
    static func isFact(_ said: String) -> Bool {
        func m(_ p: String) -> Bool { said.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
        let lead = #"^\W*(?:(?:jarvis|hey|ok|okay|so|and|well|please|can you|could you|do you know|tell me|i want to know|find out|look up)[\s,]+)*"#
        guard !m(#"\b(?:you|your|yourself|i|i'm|me(?! about)|my|mine|we|our|us|joke|poem|story|song|riddle)\b"#) || m(lead + #"(?:who|when|where|which)(?:'s| is| was| did| won| are)"#) && !m(#"\b(?:you|your|i|i'm|my|we|our)\b"#) else { return false }
        return m(lead + #"(?:who|whom|whose|when|where|which|what|how (?:many|much|tall|old|big|far|long|high|deep|fast|hot|cold|heavy|expensive|does|do|did|is|was|are)|why|is|are|was|were|did|does|do|has|have|will|about|the (?:best|top|latest|biggest|tallest|richest)|best|top \d*|cheap(?:est)?|latest|(?:good|famous|popular) (?!morning|night|evening|afternoon|job|bye|boy|girl|work|one|idea|luck|day)\w+s (?:in|near|for|of|to|under))\b"#)
    }
    private func think(_ command: String) async throws -> Step {
        let allowed = Action.allowed(for: command)
        // Facts are looked up. Left to choose, the model often answers from memory, and gets it wrong.
        if Self.isFact(command), allowed.allSatisfy({ [.chat, .lookup, .web_search, .open_website].contains($0) }) { return Step(action: .lookup, target: command) }
        if allowed == [.chat] { return Step(action: .chat) }
        let step = DynamicGenerationSchema(name: "Step", properties: [
            .init(name: "action", schema: DynamicGenerationSchema(name: "Action", anyOf: allowed.map(\.rawValue))),
            .init(name: "target", description: "empty if not needed", schema: DynamicGenerationSchema(type: String.self)),
            .init(name: "text", description: "empty if not needed", schema: DynamicGenerationSchema(type: String.self)),
        ])
        let session = LanguageModelSession(instructions: """
        Pick the one action that does what a spoken command asks, and copy its details from the command. \
        Never invent names, places or addresses. Actions:
        \(allowed.map { "\($0.rawValue): \($0.help)" }.joined(separator: "\n"))
        """)
        let context = lastExchange.isEmpty ? "" : "Earlier, for context only:\n\(lastExchange)\n\n"
        let c = try await session.respond(to: "\(context)Command: \(command)", schema: GenerationSchema(root: step, dependencies: []),
                                          options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 200)).content
        guard let action = Action(rawValue: try c.value(String.self, forProperty: "action")), allowed.contains(action) else { return Step(action: .chat) }
        var s = Step(action: action, target: Self.clean(try c.value(String.self, forProperty: "target")),
                     text: Self.clean(try c.value(String.self, forProperty: "text")))
        // Who, where and which must come from the user's words (or the last exchange), never from the model.
        if !Self.grounded(s.target, in: command + " " + lastExchange) { s.target = "" }
        if s.action == .weather, s.target.range(of: "^(today|tomorrow|tonight|now|this week|outside|here)$", options: [.regularExpression, .caseInsensitive]) != nil { s.target = "" }   // A day isn't a city.
        if action != .email, !Self.grounded(s.text, in: command + " " + lastExchange) { s.text = "" }
        return s
    }

    static func grounded(_ value: String, in said: String) -> Bool {
        func words(_ t: String) -> [String] {
            t.lowercased().replacingOccurrences(of: " dot ", with: ".").replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "")
                .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty && $0 != "com" && $0 != "www" }
        }
        let have = Set(words(said))
        return words(value).allSatisfy(have.contains)
    }

    /// Each reply starts fresh. In one long conversation the small model kept repeating its earlier answers.
    /// The last exchange is only passed on when the new words lean on it, like "why?" or "tell me more".
    func chat(_ text: String) async -> String {
        // Never let small talk stand in for the real thing: it used to say an alarm was set when none was.
        if text.range(of: #"(?i)\b(?:alarms?|timers?|reminders?)\b"#, options: .regularExpression) != nil, text.range(of: #"(?i)\b(?:story|poem|joke|history|invented|why|word)\b"#, options: .regularExpression) == nil {
            return "I haven't set anything new. To set one, say, for example: set an alarm for 7 AM."
        }
        let r = await talk(text)
        return Self.claims(r) ? "I haven't done anything yet, because I didn't quite catch what to do. Could you say it another way?" : r
    }
    /// "I've set...", "I'll wake you...": only real actions may say that.
    static func claims(_ reply: String) -> Bool {
        reply.replacingOccurrences(of: "\u{2019}", with: "'").range(of: #"(?i)\bI(?:'ve| have|'ll| will)(?: now| just| already| gladly)? (?:set|scheduled?|add(?:ed)? (?:it|that|this|the)|turned? (?:on|off|up|down)|sent|opened|closed|cancel(?:l?ed)?|deleted?|booked?|saved?|wake you|remind you)\b|\b(?:alarm|timer|reminder)s? (?:(?:is|are|has been|have been) )?(?:now )?set\b"#, options: .regularExpression) != nil
    }
    private func talk(_ text: String) async -> String {
        let long = text.range(of: #"(?i)\b(recipe|poem|story|song|essay|rap|speech|steps?|in detail|cook|homework)\b"#, options: .regularExpression) != nil
        let leans = text.split(separator: " ").count <= 3 && text.range(of: #"(?i)^\W*(why|how|really|and|more|go on|continue|what|who|when|where|yes|no|ok)\b"#, options: .regularExpression) != nil
            || text.range(of: #"(?i)\b(it|that|this|those|these|they|them|he|she|him|her|another|again|more|else|instead)\b"#, options: .regularExpression) != nil
        let prompt = leans && !lastExchange.isEmpty ? "Just before this:\n\(lastExchange.suffix(700))\n\nNow they say: \(text)" : text
        do {
            let rules = Self.persona + (long ? " This time a longer answer is fine, still in plain spoken sentences." : "")
            var r = ""
            for attempt in 0..<4 {
                // Shown its last answer, the small model tends to copy it. Then ask the original question afresh.
                let again = "\(subject.isEmpty ? text : subject)\nYou have already said this, so say something completely different: \(said.last?.prefix(60) ?? "")"
                r = try await LanguageModelSession(instructions: rules).respond(to: attempt == 0 ? prompt : attempt == 3 ? (subject.isEmpty ? text : subject) : again,
                                                                               options: GenerationOptions(temperature: attempt == 0 ? nil : 1.3, maximumResponseTokens: long ? 700 : 220)).content
                r = Self.spoken(r.replacingOccurrences(of: #"^\s*Jarvis:\s*"#, with: "", options: .regularExpression), sentences: long ? 14 : 4)
                if !leans || !said.contains(where: { Self.alike($0, r) }) { break }
            }
            if !leans { subject = text }
            said = Array((said + [r]).suffix(4))
            return r
        } catch LanguageModelSession.GenerationError.guardrailViolation {
            return "I'm afraid I can't help with that one."
        } catch { return Self.problem ?? "Sorry, I lost my train of thought. Could you say that again?" }
    }
    /// Lists and markdown sound wrong aloud, and long answers take too long.
    static func spoken(_ s: String, sentences: Int) -> String {
        var t = s.replacingOccurrences(of: #"(?m)^\s*(?:[-*•]|\d+[.)]|#+)\s+"#, with: "", options: .regularExpression).replacingOccurrences(of: #"\*+|`"#, with: "", options: .regularExpression)
        t = t.split(separator: "\n").map { l in let x = l.trimmingCharacters(in: .whitespaces); return x.isEmpty || ".!?:,;".contains(x.last!) ? x : x + "," }.filter { !$0.isEmpty }.joined(separator: " ")
        var out: [String] = []
        t.enumerateSubstrings(in: t.startIndex..., options: .bySentences) { x, _, _, _ in if let x, out.count < sentences { out.append(x) } }
        let r = out.joined().trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        return r.isEmpty ? t : r
    }

    /// Answers from a reference text. The text only ever shapes the spoken answer, never an action.
    func answer(_ question: String, from source: String) async -> String? {
        let s = LanguageModelSession(instructions: "Answer the question in one or two full, short spoken sentences, using only the reference text. If the text doesn't directly say the answer, reply with exactly NONE.")
        guard let r = try? await s.respond(to: "Reference text:\n\(source.prefix(5000))\n\nQuestion: \(question)").content,
              !r.contains("NONE"), Self.backed(r, question, source) else { return nil }
        return r
    }

    /// "Who discovered gravity?" needs a sentence that says so. A text about gravity that merely mentions Einstein isn't enough.
    static func backed(_ answer: String, _ question: String, _ source: String) -> Bool {
        guard let r = question.range(of: #"(?i)\bwho (?:first )?(\p{L}+)(?=ed\b)|\bwho (?:first )?(?:wrote|built|won|made|found)\b"#, options: .regularExpression) else { return true }
        let verb = question[r].split(separator: " ").last!.lowercased()
        let stems = ["wrote": "writ|wrote|author", "built": "buil", "won": "w[io]n", "made": "ma[dk]e|creat", "found": "found|discover"][verb] ?? NSRegularExpression.escapedPattern(for: String(verb.prefix(6)))
        let asked = question.lowercased()
        let names = answer.split { !$0.isLetter }.filter { $0.first!.isUppercase && $0.count > 2 && !asked.contains($0.lowercased()) && !["The", "She", "His", "Her", "They", "This", "That", "And"].contains($0) }.map(String.init)
        guard !names.isEmpty else { return false }
        var ok = false
        source.enumerateSubstrings(in: source.startIndex..., options: .bySentences) { s, _, _, stop in
            if let s, s.range(of: "(?i)\\b(?:\(stems))", options: .regularExpression) != nil, names.contains(where: s.contains) { ok = true; stop = true }
        }
        return ok
    }

    private static func clean(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["empty", "none", "null", "n/a"].contains(t.lowercased()) ? "" : t
    }

    static let whoAreYou = "(who|what) are you|what('s| is) your name|introduce yourself"

    /// "Who made you?", "who is your developer?" and similar.
    static func isAboutMaker(_ said: String) -> Bool {
        if said.range(of: "\\b(?:tell me about|what(?:'s|\u{2019}s| is) the name of) your (?:developer|creator|maker|master|owner)\\b", options: [.regularExpression, .caseInsensitive]) != nil { return true }
        let makers = "developer|creator|maker|inventor|programmer|coder|author|owner|boss|master|lord|father"
        return said.range(of: "\\bwho(?:'s|\u{2019}s| is| are| was)? (?:(?:has |had )?(?:made|created|built|developed|designed|invented|programmed|coded|owns|wrote) you|(?:is |was )?your (?:\(makers)))\\b|\\byou (?:were )?(?:made|created|built|developed) by\\b|\\bwere you (?:made|created|built|developed) by\\b",
                          options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Very common commands skip the model, so they are instant.
    /// True when the last thing done was inside an app, such as typing, or nothing recent can be taken back.
    static var inApp = true
    static func quick(_ command: String) -> Step? {
        let c = command.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .?!,"))
        func has(_ p: String) -> Bool { c.range(of: "^(?:\(p))$", options: .regularExpression) != nil }
        if has("(what('s| is) the time|what time is it|what('s| is) (the|today's) date|what day is (it|today))( now| today)?") { return Step(action: .time) }
        if has("(turn |put )?(the )?volume up|turn (it|the volume) up|turn up the volume|louder") { return Step(action: .volume, target: "up") }
        if has("(turn |put )?(the )?volume down|turn (it|the volume) down|turn down the volume|quieter") { return Step(action: .volume, target: "down") }
        if has("mute|mute the (sound|volume)") { return Step(action: .volume, target: "mute") }
        if has("unmute") { return Step(action: .volume, target: "unmute") }
        if has("pause|pause (the )?(music|song)") { return Step(action: .media, target: "pause") }
        if has("(next|skip)( song| track)?|skip this song") { return Step(action: .media, target: "next") }
        if has("lock (the |my )?(screen|mac|computer)") { return Step(action: .lock) }
        if has("(take a )?screenshot") { return Step(action: .screenshot) }
        if let w = History.wish(command) {
            // "Undo" straight after typing or clicking means the app's own undo.
            let plain = w == .undo && command.range(of: #"^\W*(?:please )?undo(?: that| this| it)?\W*$"#, options: [.regularExpression, .caseInsensitive]) != nil
            if !(plain && inApp) { return Step(action: .history) }
        }
        if let s = Sites.parse(command) { return s }
        if Nepal.matches(command) { return Step(action: .nepal) }
        if Actions.office(command) != nil { return Step(action: .lookup, target: command) }
        if Levels.isBrightness(command) { return Step(action: .brightness, text: command) }
        if Levels.isFollowUp(command) { return Step(action: .adjust) }
        if Change.matches(command) { return Step(action: .change_time) }
        // "open notes" means the app, not writing a note.
        if let r = c.range(of: "^(please )?(open|launch|start)( up)? ", options: .regularExpression) {
            let name = String(c[r.upperBound...])
            if Actions.findApp(name) != nil { return Step(action: .open_app, target: name) }
        }
        if Alarms.wish(command) { return Step(action: .alarm) }
        if let s = Control.parse(command) { return s }
        if let r = c.range(of: "^(?:please )?(?:search|look|find)(?: for)? (?=.*\\b(?:files?|folder|document)$)", options: .regularExpression) { return Step(action: .find_file, target: String(c[r.upperBound...])) }
        // The words searched for are kept exactly as said.
        if let r = c.range(of: "^(?:please )?(?:(?:search|google|look up)(?: (?:the (?:web|internet)|online|google|on google|in the browser))?(?: for)?) (?=\\S)", options: .regularExpression),
           c.range(of: "\\b(?:file|files|folder|document|my mac|youtube)\\b", options: .regularExpression) == nil {
            return Step(action: .web_search, target: c[r.upperBound...].replacingOccurrences(of: "(?: (?:on|in) (?:the )?(?:web|internet|google|browser))$", with: "", options: .regularExpression))
        }
        if let r = c.range(of: "^(?:please )?(?:show|open)(?: me)? (?:the |all )?(?:search )?results?(?: (?:for|of|about|on) |(?: please)?$)", options: .regularExpression) {
            return Step(action: .web_search, target: r.upperBound == c.endIndex ? c : String(c[r.upperBound...]))
        }
        if has("(?:(?:tell me|read me|read|what(?:'s| is|'re| are)) )?(?:the |today's )?(?:latest |top )?(?:news|headlines)(?: (?:today|about .+|on .+|in .+|from .+))?") { return Step(action: .web_search, target: c) }
        if let r = c.range(of: "^(?:please )?(?:open|go to|visit) (?=(?:youtube|google|gmail|facebook|instagram|twitter|reddit|github|netflix|amazon|wikipedia|linkedin|tiktok|chatgpt|claude)$)", options: .regularExpression) {
            return Step(action: .open_website, target: c[r.upperBound...] + (c.hasSuffix("wikipedia") ? ".org" : c.hasSuffix("gmail") ? "" : c.hasSuffix("claude") ? ".ai" : ".com"))
        }
        if let r = c.range(of: "^(?:please )?play (?=\\S)", options: .regularExpression), !has("(?:please )?play (?:it|this|that|again|(?:some |the |my )?(?:music|songs?)|next.*|previous.*|.* (?:on|in|from) .*)") { return Step(action: .play_song, target: String(c[r.upperBound...])) }
        if let r = c.range(of: "^(?:what(?:'s| is) the |how(?:'s| is) the )?(?:weather|forecast)(?: like)?(?: (?:today|now|right now))?(?: (?:in|for|at) )?", options: .regularExpression) {
            let place = c[r.upperBound...].replacingOccurrences(of: "(?: ?(?:today|now|right now|like))+$", with: "", options: .regularExpression)
            if place.isEmpty || (c[..<r.upperBound].hasSuffix(" ") && place.range(of: "tomorrow|week|tonight|monday|tuesday|wednesday|thursday|friday|saturday|sunday|like|be ", options: .regularExpression) == nil) { return Step(action: .weather, target: place) }
        }
        if isAboutMaker(c) || has(whoAreYou) { return Step(action: .chat) }
        if Calc.answer(c) != nil || has("(how (do|can|should|would) (i|you)|should i|why) .*") { return Step(action: .chat) }
        if has("(please )?(delete|erase|wipe|format|remove|empty) .*") { return Step(action: .chat) }
        return nil
    }
}

/// Simple sums, worked out properly instead of guessed by the model.
enum Calc {
    static func answer(_ said: String) -> String? {
        var t = said.lowercased().replacingOccurrences(of: ",", with: "")
        for (a, b) in [("divided by", "/"), ("multiplied by", "*"), ("times", "*"), ("×", "*"), ("÷", "/"), ("plus", "+"), ("minus", "-"), (" x ", " * "), ("percent of", "% of")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        let re = try! NSRegularExpression(pattern: #"^(?:what(?:'s|’s| is)|calculate|how much is)?\s*(-?\d+(?:\.\d+)?)\s*(\+|-|\*|/|% of)\s*(-?\d+(?:\.\d+)?)\W*$"#)
        guard let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
              let a = Double(t[Range(m.range(at: 1), in: t)!]), let b = Double(t[Range(m.range(at: 3), in: t)!]) else { return nil }
        let r: Double
        switch t[Range(m.range(at: 2), in: t)!] {
        case "+": r = a + b
        case "-": r = a - b
        case "*": r = a * b
        case "/": if b == 0 { return "You can't divide by zero, I'm afraid." }; r = a / b
        default: r = a / 100 * b
        }
        return "That's \(r.formatted(.number.precision(.fractionLength(0...4))))."
    }
}
