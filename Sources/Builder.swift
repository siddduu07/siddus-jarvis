import AppKit
import FoundationModels
import SwiftUI
import WebKit

/// Makes a website together with the user: asks what they want, builds the page on screen as they answer,
/// then keeps changing it for as long as they keep asking.
@MainActor
final class Builder: NSObject, ObservableObject, NSWindowDelegate, WKNavigationDelegate {
    enum Stage { case about, name, look, sections, edit }
    @Published private(set) var stage: Stage? { didSet { Pace.building = stage != nil } }
    @Published private(set) var question = ""
    @Published private(set) var doing = ""
    @Published var site = Builder.blank
    /// Sends something typed in the window, as if it had been said.
    var onType: ((String) -> Void)?
    var showsWindow = true   // Off in tests.
    var pickPhotos: (Bool) async -> [URL] = { await Extras.choose($0) }
    /// Takes the detail just asked for, such as where a map should point. Nil when the reply was about something else.
    var waiting: ((String) async -> String?)?
    func show(part i: Int?, id: String? = nil) { draw(focus: id ?? i.map { "part-\($0 + 1)" }) }
    var active: Bool { stage != nil }
    private(set) var about = "", notes: [String] = [], named = false, styled = false, wanted: [String] = []
    private var history: [Site] = []
    private var opening: Task<Void, Never>?   // Writes the top of the page while the next question is being asked.
    private var window: NSWindow?
    private lazy var web: WKWebView = { let c = WKWebViewConfiguration(); c.setURLSchemeHandler(PhotoServer(), forURLScheme: PhotoServer.scheme); let w = WKWebView(frame: .zero, configuration: c); w.navigationDelegate = self; return w }()
    private var loaded = false, shown = (style: "", body: ""), lastDraw = Date.distantPast

    static let missing = "Tell me what to write here."
    static var blank: Site { Site(slug: "", name: "Your website", headline: "Your website starts here", intro: "Answer Jarvis, and watch this page change.", style: "simple", color: "blue", dark: false, sections: [], hero: "center") }

    // MARK: The conversation

    func start(_ said: String) -> Outcome {
        if active { save() }
        opening?.cancel()
        site = Self.blank; waiting = nil; history = []; notes = [said]; wanted = []; about = Self.topic(said) ?? ""
        named = false; styled = Sites.applyLook(said.lowercased(), to: &site)
        site.contact = Sites.contacts(said)
        if let n = Sites.spokenName(said) { site.name = n; named = true }
        if !about.isEmpty { writeOpening() }
        stage = .about
        show(); draw()
        return ask("Let's build it together. ")
    }

    /// Goes back to a finished site to change it.
    func resume(_ s: Site) {
        site = s; waiting = nil; history = []; about = s.name + ". " + s.intro; notes = [about] + s.sections.flatMap { [$0.title, $0.intro] + $0.items.map(\.text) }; named = true; styled = true
        stage = .edit; question = "What would you like to change?"; touched = Date()
        show(); draw()
    }

    private func ask(_ before: String = "") -> Outcome {
        if about.isEmpty { stage = .about; question = "What's the website for? Tell me in your own words." }
        else if !named { stage = .name; question = "What should it be called?" }
        else if !styled { stage = .look; question = "How should it look? Tell me the colours and the feeling, like dark and gold, or bright and playful." }
        else { stage = .sections; question = "What sections do you want on it?" }
        return Outcome(before + question)
    }

    private static func has(_ s: String, _ p: String) -> Bool { s.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
    private static func words(_ s: String, _ p: String) -> Bool { has(s, "\\b(?:\(p))\\b") }

    /// Handles what was said if it's about the website. Returns nil for ordinary commands, which still work meanwhile.
    func hear(_ raw: String) async -> Outcome? {
        guard let stage else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // A question is never an answer or something to put on the page.
        if Self.asks(text) { return nil }
        if let w = waiting {
            waiting = nil
            let before = site
            if let r = await w(text) { history.append(before); touched = Date(); save(); draw(); return Outcome(r) }
        }
        let quick = Brain.quick(text)?.action
        if quick == .publish_site { save(); return nil }
        if quick == .make_site, stage == .edit { return start(text) }
        if stage != .edit {
            if let quick, [.time, .weather, .volume, .brightness, .media, .play_song, .timer, .alarm, .lock, .screenshot, .battery, .nepal, .reminder].contains(quick) { return nil }
            if Self.has(text, #"^\W*(cancel|stop|never ?mind|forget it|cancel (it|that|the website)|stop building)\W*$"#) { close(); return Outcome("Very well, I've dropped that website.") }
        }
        return stage == .edit ? await edit(text, quick: quick) : await answer(text, stage)
    }

    private func answer(_ text: String, _ stage: Stage) async -> Outcome {
        let yours = Self.has(text, #"^\W*(?:(?:um|uh|well|i think) )*(?:you (?:choose|decide|pick)|skip(?: it| that)?|surprise me|any(?:thing)?|whatever(?: you (?:like|want))?|(?:it's )?up to you|i don'?t (?:know|mind|care)|not sure|no(?: preference| idea)?|next)(?: for me| please| jarvis)?\W*$"#)
        let rest = Self.words(text, "just build it|build it now|start building|you do the rest|choose everything|decide everything")
        if !yours, !rest { notes.append(text) }
        switch stage {
        case .about:
            guard !yours, !rest else { return Outcome("I need to know that one. What's the website for?") }
            about = Self.topic(text) ?? text
            if let n = Sites.spokenName(text) { site.name = n; named = true }
            if Sites.applyLook(text.lowercased(), to: &site) { styled = true }
            for c in Sites.contacts(text) where !site.contact.contains(c) { site.contact.append(c) }
            writeOpening()
        case .name:
            if yours || rest { await opening?.value; await chooseName() } else { site.name = Self.name(from: text) }
            named = true
        case .look:
            if yours || rest { await chooseLook("whatever suits it best") } else { await chooseLook(text) }
            styled = true
        case .sections:
            wanted = yours || rest ? [] : await topics(text)
            return await build()
        case .edit: break
        }
        draw()
        if rest {
            if !named { await opening?.value; await chooseName(); named = true }
            if !styled { await chooseLook("whatever suits it best"); styled = true }
            return await build()
        }
        return ask(stage == .name ? "\(site.name). " : stage == .look ? "Done. " : "")
    }

    /// "make me a website for my cafe in Pokhara" -> "my cafe in Pokhara". Nil when only a website was asked for.
    static func topic(_ said: String) -> String? {
        var t = said.replacingOccurrences(of: "\u{2019}", with: "'")
        for p in [#"(?i)^\W*(?:(?:please|ok|okay|hey|jarvis|now|and|can you|could you|would you|will you|i want you to|let's|help me) )*"#,
                  #"(?i)^(?:(?:make|build|create|design|write|code|generate|develop)(?: me| us)? |i (?:want|need|would like) (?:to (?:make|build|create) )?)"#,
                  #"(?i)^(?:it'?s |this is |the website is |it is )?(?:for|about) "#,
                  #"(?i),? *\b(?:called|named|titled) .*$"#,
                  #"(?i)^(?:a|an|another|my|the|one|new|own) (?=(?:\S+ ){0,3}(?:web ?site|web ?page|site|page)\b)"#,
                  #"(?i)\b(?:in real ?time|with (?:me|you|jarvis)|together|based on my preferences?|for me|from scratch)\b"#] {
            t = t.replacingOccurrences(of: p, with: "", options: .regularExpression)
        }
        let look = "dark|light|playful|elegant|bold|simple|minimal|modern|clean|fancy|nice|cool|good|beautiful|new|personal|" + Site.colors.keys.joined(separator: "|")
        let left = t.replacingOccurrences(of: "(?i)\\b(?:a|an|the|my|and|in|with|web ?sites?|web ?pages?|landing page|home ?page|site|page|please|\(look))\\b|[^\\p{L}\\p{N} ]", with: "", options: .regularExpression)
        guard left.contains(where: \.isLetter) else { return nil }
        // "website for my cafe" or "portfolio website": keep the part that says what it is.
        if let r = t.range(of: #"(?i)^.*?\b(?:web ?site|web ?page|site|page) (?:for|about|on|of|to|that|where|which|selling|showing) "#, options: .regularExpression) { t = String(t[r.upperBound...]) }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " .?!,"))
        return t.isEmpty ? nil : t
    }

    static func name(from said: String) -> String {
        let t = said.replacingOccurrences(of: #"(?i)^\W*(?:(?:um|uh|please|ok|okay|well|i think|maybe|let's|you can|just) )*(?:(?:call|name) it |it'?s (?:called|named) |it is (?:called|named) |(?:it|the (?:website|site|name)|its name|my (?:website|site)) (?:should|will|can|must) be (?:called |named )?|(?:the|its) name is |i want (?:it )?(?:to be )?(?:called |named )?)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)(?: please| jarvis)?\W*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .,?!\"'"))
        return t.isEmpty ? "My Website" : t.prefix(50).split(separator: " ").map { $0.first!.isLowercase ? $0.prefix(1).uppercased() + $0.dropFirst() : String($0) }.joined(separator: " ")
    }

    // MARK: Choosing and writing

    private var facts: String { notes.joined(separator: ". ") }

    private func writeOpening() {
        doing = "Writing the opening"
        opening = Task { await rewriteOpening("Write the opening lines."); if !Task.isCancelled { doing = "" } }
    }
    private func rewriteOpening(_ request: String) async {
        let before = site
        let again = history.isEmpty ? "" : "\nNow it says: \(site.headline) \(site.intro)"
        let schema = Sites.object("Opening", [("headline", "a short, memorable line, under nine words", Sites.string), ("intro", "two sentences that say what this is and who it is for", Sites.string)])
        await stream(schema, "The website is about: \(about.prefix(400))\nWhat the owner said: \(facts.prefix(900))\(again)\nRequest: \(request)", focus: "top") { c in
            if let h = try? c.value(String.self, forProperty: "headline"), !h.isEmpty { self.site.headline = Sites.tidy(h) }
            if let i = try? c.value(String.self, forProperty: "intro") { self.site.intro = Sites.tidy(i) }
        }
        if Sites.invented(.init(title: "", text: site.headline), said: facts) { site.headline = before.headline == Self.blank.headline ? about.prefix(1).uppercased() + about.dropFirst() : before.headline }
        if Sites.invented(.init(title: "", text: site.intro), said: facts) { site.intro = before.intro == Self.blank.intro ? "" : before.intro }
        draw()
    }

    private func chooseName() async {
        let c = await reply(Sites.object("Name", [("name", "a fitting name, one to three words", Sites.string)]), "Name a website about: \(about.prefix(400))")
        site.name = (try? c?.value(String.self, forProperty: "name")).map(Self.name) ?? "My Website"
    }

    /// Words the user said always win; the model only fills in what a mood like "calm, like a forest" means.
    private func chooseLook(_ said: String) async {
        doing = "Choosing the look"; defer { doing = "" }
        let c = await reply(Sites.object("Look", [
            ("style", "the lettering that fits", DynamicGenerationSchema(name: "Style", anyOf: Site.styles)),
            ("color", "the main colour", DynamicGenerationSchema(name: "Color", anyOf: Site.colors.keys.sorted())),
            ("background", "", DynamicGenerationSchema(name: "Background", anyOf: ["light", "dark"])),
            ("top", "how the top is arranged", DynamicGenerationSchema(name: "Top", anyOf: ["split", "center", "big"]))]),
            "A website about: \(about.prefix(300))\nThe look the owner wants: \(said.prefix(300))")
        if let c {
            if let v = try? c.value(String.self, forProperty: "style") { site.style = v }
            if let v = try? c.value(String.self, forProperty: "color") { site.color = v }
            if let v = try? c.value(String.self, forProperty: "background") { site.dark = v == "dark" }
            if let v = try? c.value(String.self, forProperty: "top") { site.hero = v }
        }
        look(said)
    }

    /// Every look word in a sentence that is known to be about looks.
    @discardableResult
    func look(_ said: String) -> Bool {
        var changed = Sites.applyLook(said.lowercased(), to: &site)
        func w(_ p: String) -> Bool { Self.words(said, p) }
        let plain = ["black", "white", "grey", "gray"]
        let found = said.lowercased().split { !$0.isLetter }.map(String.init).filter { Site.colors[$0] != nil }
        if let c = found.first(where: { !plain.contains($0) }) ?? found.first { site.color = c; changed = true }
        if w("black|dark|darker|night") { site.dark = true; changed = true }
        if w("white|light|lighter|bright|brighter") , !w("black|dark") { site.dark = false; changed = true }
        if w("cent(?:er|re)(?:ed)?|in the middle") { site.hero = "center"; changed = true }
        if w("left|side by side|with (?:the )?(?:pattern|art)") { site.hero = "split"; changed = true }
        let text = w("text|letters|lettering|font|writing|words|headline|heading|title|everything|it")
        if text, w("bigger|larger|huge|big") { site.size = min((site.size ?? 1) + 0.15, 1.6); changed = true }
        if text, w("smaller|tiny|small") { site.size = max((site.size ?? 1) - 0.12, 0.7); changed = true }
        if w("round(?:ed|er)?|curvy") { site.corners = 24; changed = true }
        if w("sharp|square(?:d)?") { site.corners = 0; changed = true }
        return changed
    }

    /// "a menu, our story and opening times" -> three topics.
    private func topics(_ said: String) async -> [String] {
        let t = said.replacingOccurrences(of: #"(?i)^\W*(?:(?:um|uh|ok|okay|well|please|i think|maybe) )*(?:(?:i (?:want|need|would like|'d like)|i'd like|give me|put|add|make|there should be|it should have|include|let's have|have) )?(?:(?:some |the )?sections? (?:for|about|on|called) )?"#, with: "", options: .regularExpression)
        let clean = { (s: String) -> String in
            s.replacingOccurrences(of: #"(?i)^\s*(?:and |also |then |a |an |the |one |another |something |about |for |section (?:for|about|on|called) |with )*"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)\s*\b(?:sections?|as well|too|please)\b\W*$"#, with: "", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " .?!,"))
        }
        var parts = t.replacingOccurrences(of: #"(?i)\s*(?:,|;|\band\b|\bthen\b|\bplus\b|\balso\b)+\s*"#, with: "|", options: .regularExpression).split(separator: "|").map { clean(String($0)) }.filter { !$0.isEmpty }
        if parts.count == 1, parts[0].split(separator: " ").count > 3 {   // Speech often comes without commas.
            let c = await reply(Sites.object("Topics", [("topics", "the separate sections asked for, in the owner's own words", DynamicGenerationSchema(arrayOf: Sites.string, minimumElements: 1, maximumElements: 6))]), "The owner was asked which sections to put on a website, and said: \(said)")
            let l = ((try? c?.value([String].self, forProperty: "topics")) ?? []).map(clean).filter { p in p.lowercased().split(separator: " ").contains { said.lowercased().contains($0) && $0.count > 2 } }
            if !l.isEmpty { parts = l }
        }
        return Array(parts.prefix(7))
    }

    private func build() async -> Outcome {
        await opening?.value
        history = []
        if wanted.isEmpty {
            doing = "Planning the sections"
            let c = await reply(Sites.object("Topics", [("topics", "clearly different sections, each two to four words saying what is in it, never the name of the site, no contact section", DynamicGenerationSchema(arrayOf: Sites.string, minimumElements: 5, maximumElements: 5))]), "Plan a website about: \(about.prefix(400))\nThe owner said: \(facts.prefix(600))")
            // The model likes to say the same thing twice, so each one must bring new words.
            var used = Set((site.name + " " + about).lowercased().split { !$0.isLetter }.map { $0.prefix(5) })
            for t in ((try? c?.value([String].self, forProperty: "topics")) ?? []) + ["What to expect", "How to start", "Common questions"] where wanted.count < 3 {
                let new = Set(t.lowercased().split { !$0.isLetter }.filter { $0.count > 2 }.map { $0.prefix(5) }).subtracting(used)
                if !new.isEmpty, t.count < 40 { wanted.append(t); used.formUnion(new) }
            }
        }
        var need: [String] = []
        for t in wanted where active {
            if let k = Extras.kind(t) { _ = addExtra(k, t, ask: false); if let s = site.sections.last, Extras.isEmpty(s) { need.append(Extras.need(k)) }; continue }
            if Self.words(t, "contact|get in touch|reach (?:us|me)|email|phone") { if site.contact.isEmpty { need.append("your email or phone number") }; continue }
            if await !add(t, request: "Write this section.") { need.append(t.lowercased()) }
        }
        guard active else { return Outcome("I've stopped building.") }
        stage = .edit; question = "What would you like to change?"; doing = ""; touched = Date()
        save(); draw()
        let ask = need.isEmpty ? "" : " I didn't want to make up \(need.formatted(.list(type: .and))), so tell me, or say you choose."
        return Outcome("\(site.name) is on your screen.\(ask) I wrote the words, so check they're true. Tell me what to change, and say I'm done when you're happy.")
    }

    /// Adds one section, writing it on screen. Returns false when it needs facts only the owner has.
    private func add(_ topic: String, request: String) async -> Bool {
        let title = topic.prefix(1).uppercased() + topic.dropFirst()
        site.sections.append(.init(title: title, intro: "", layout: Self.layout(for: topic + " " + request), items: []))
        let i = site.sections.count - 1
        let private_ = Self.words(topic, "menu|opening|hours|times|timings|schedule|timetable|price|prices|pricing|testimonials?|reviews?|team|staff|address|location|find us|awards?")
        let told = notes.contains { n in Self.words(n, topic.lowercased().split(separator: " ").filter { $0.count > 3 }.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "|").ifEmpty("zzz")) && n != notes.last && n.split(separator: " ").count > 5 || Self.words(n, "serve|sell|open from|open at|we have") && n.split(separator: " ").count > 5 }
        if private_, !told { site.sections[i].intro = Self.missing; draw(focus: "part-\(i + 1)"); return false }
        await write(i, request)
        if site.sections.indices.contains(i), site.sections[i].items.isEmpty, site.sections[i].intro.isEmpty { site.sections[i].intro = Self.missing; draw(); return false }
        return true
    }

    static func layout(for t: String) -> String {
        words(t, "questions?|faqs?|answers") ? "questions" : words(t, "how (?:it|we|to)|steps?|process|getting started|route|itinerary|recipe") ? "steps"
            : words(t, "story|about|history|who (?:we|i)|welcome|mission|bio|introduction|why") ? "story" : words(t, "menu|opening|hours|times|timings|prices?|pricing|schedule|timetable|dates|events|skills|services|rooms|list") ? "list" : "cards"
    }
    /// Writes or rewrites one section in place.
    private func write(_ i: Int, _ request: String) async {
        guard site.sections.indices.contains(i) else { return }
        let old = site.sections[i]
        doing = "Writing \(old.title)"; defer { doing = "" }
        let others = site.sections.enumerated().filter { $0.offset != i }.map { $0.element.title + ($0.element.items.isEmpty ? "" : " (already covers " + $0.element.items.map(\.title).joined(separator: ", ") + ")") }.joined(separator: "; ")
        let now = old.items.isEmpty ? "" : "\nIt now says: \(old.intro) " + old.items.map { "\($0.title): \($0.text)" }.joined(separator: " ")
        // Shorter really is shorter, and each kind of section has its own shape.
        let shape: ClosedRange<Int> = Self.words(request, "shorter|short|brief|less|fewer|shorten") ? 1...max(1, min(2, old.items.count - 1)) : ["story": 2...2, "list": Self.words(old.title, "opening|hours|times") ? 1...2 : 2...4, "questions": 3...4, "steps": 3...3][old.layout] ?? 3...3
        await stream(Sites.sectionSchema(shape), "The website \(site.name) is about: \(about.prefix(300))\nWhat the owner said: \(facts.suffix(900))\nOther sections, whose points must not be repeated: \(others)\nThis section is \"\(old.title)\".\(now)\nRequest: \(request)", focus: "part-\(i + 1)") { c in
            guard self.site.sections.indices.contains(i) else { return }
            var s = old
            s.intro = Sites.tidy((try? c.value(String.self, forProperty: "intro")) ?? "")
            s.items = ((try? c.value([GeneratedContent].self, forProperty: "items")) ?? []).map {
                Site.Item(title: Sites.tidy((try? $0.value(String.self, forProperty: "title")) ?? ""), text: Sites.tidy((try? $0.value(String.self, forProperty: "text")) ?? "")) }.filter { !$0.title.isEmpty && !Sites.invented($0, said: self.facts) }
            if Sites.invented(.init(title: "", text: s.intro), said: self.facts) { s.intro = "" }
            self.site.sections[i] = s
        }
        if site.sections.indices.contains(i), site.sections[i].items.isEmpty { site.sections[i] = old }
        draw()
    }

    private func reply(_ schema: DynamicGenerationSchema, _ prompt: String) async -> GeneratedContent? {
        guard let g = try? GenerationSchema(root: schema, dependencies: []) else { return nil }
        return try? await LanguageModelSession(instructions: Sites.rules).respond(to: prompt, schema: g).content
    }
    /// Puts the words on the page as they are written.
    private func stream(_ schema: DynamicGenerationSchema, _ prompt: String, focus: String, _ put: @escaping (GeneratedContent) -> Void) async {
        guard let g = try? GenerationSchema(root: schema, dependencies: []) else { return }
        draw(focus: focus)
        do {
            for try await part in LanguageModelSession(instructions: Sites.rules).streamResponse(to: prompt, schema: g) {
                if Task.isCancelled || !active { return }
                put(part.content)
                if Date().timeIntervalSince(lastDraw) > 0.08 { draw() }
            }
        } catch { NSLog("Jarvis: writing the page stopped: %@", "\(error)") }
        draw()
    }

    // MARK: Changing it

    private static let change = #"^\W*(?:(?:please|ok|okay|now|and|then|actually|also|no|can you|could you|jarvis|i want you to) )*(?:make|change|put|write|rewrite|say|use|give|add|remove|delete|move|swap|turn|set|mention|include|insert|embed|attach|upload|place|show|talk|replace|shorten|fix|take|get rid|rename|call|more|less|i (?:want|need|don'?t|would|like)|i'd|it (?:should|needs|must|looks|is too)|it's too|the .*(?:should|needs|must|is too|are too|to)\b|too )"#

    private static let pageWords = "web ?site|site|page|headline|heading|title|sections?|intro|introduction|opening line|first line|\(Extras.words)|background|font|colou?rs?|corners|layout|design|contact details"
    private static let lead = #"^\W*(?:(?:um|uh|so|well|ok|okay|hey|hi|hello|now|and|but|also|then|yes|yeah|no|oh|please|jarvis|by the way|actually|wait|one more thing|i have a question|quick question)[\s,.]+)*"#
    /// A question or a request to be told something. Asking for a change ("can you make it blue?") isn't one.
    nonisolated static func asks(_ said: String) -> Bool {
        let s = said.replacingOccurrences(of: "\u{2019}", with: "'")
        func m(_ p: String) -> Bool { s.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
        let request = #"(?:(?:can|could|would|will) (?:you|we)|why don't (?:you|we)|should we|is it possible to|do you think you can) (?:please |also |just |now |maybe )*"#
        if m(lead + request + #"(?:make|change|put|write|rewrite|say|use|add|remove|delete|move|swap|turn|set|mention|include|replace|shorten|fix|rename|get rid|try|have|insert|embed|attach|upload|place|show)\b"#) {
            return !m("\\b(?:\(pageWords)|it|this|that|everything|darker|lighter|bigger|smaller|\(Site.colors.keys.joined(separator: "|")))\\b") && !m(#"\b(?:add|include|insert|embed|mention|attach|upload)\b"#)
        }
        if m(lead + "(?:how|what) (?:about|if)\\b"), m("\\b(?:\(pageWords)|dark|light|darker|lighter|bigger|smaller|\(Site.colors.keys.joined(separator: "|")))\\b") { return false }
        if m(lead + #"(?:who|whom|whose|what|when|where|why|how|which)(?:'s|'re|'d|'ll)?\b"#) { return true }
        if m(lead + #"(?:is|are|am|was|were|do|does|did|can|could|would|will|should|shall|has|have|may|might)(?:n't)? (?:i|you|we|he|she|it|they|there|this|that|the|a|an|my|your|our|his|her|any|anyone|someone|people|\p{L}+)\b"#), !m(lead + #"(?:is|are|was) (?:for|about)\b|"# + String(lead.dropFirst(0)) + #"(?:do|have) (?:it|a|an|the|some)\b"#) { return true }
        if m(lead + "(?:" + request + ")?" + #"(?:write (?:me )?(?:a|an) (?:\S+ )?(?:poem|story|song|essay|joke|letter|speech|rap)|tell me|explain|define|translate|calculate|solve|search|google|look up|find out|let me know|teach me|help me|sing|recommend|suggest|i (?:want|need|would like) to (?:know|ask|learn|find out)|i(?:'d like| wonder| was wondering|'m wondering)(?: to (?:know|ask))?\b|do you know|any idea)\b"#) { return !m(#"\bi(?:'d like| would like)\b(?! to (?:know|ask|learn))"#) }
        if m(lead + #"(?:give|show|send|get|find) me\b"#) { return m(#"\b(?:photos?|pictures?|images?|videos?) (?:of|about)\b"#) || !m("\\b(?:\(pageWords))\\b") }
        // "I have a fever, what should I do", "my phone is slow how do I fix it"
        if m(#"\b(?:what|how|where|when|why|who|which)(?: \S+)? (?:should|do|can|could|would|did|must) (?:i|you|we)\b|\b(?:what|how) to do\b|\b(?:is|are|do|does|can|could) (?:it|that|this|you|i|they) .{0,40}\?\W*$"#) { return true }
        return m(#"\?\W*$"#)
    }

    private var touched = Date.distantPast
    /// Whether something said while a finished page is open is meant for that page. When unsure, it isn't.
    func meant(_ text: String, quick: Action? = nil) async -> Bool {
        if Self.asks(text) { return false }
        let text = Self.plain(text)
        func has(_ p: String) -> Bool { Self.words(text, p) }
        if has("alarms?|timers?|reminders?|volume|brightness|files?|folder|calendar|battery|wi-?fi|bluetooth"), !Self.has(text, Self.lead + #"(?:we|our|customers|guests|visitors)\b"#) { return false }
        if quick == .edit_site || !Sites.contacts(Self.spelled(text)).isEmpty { return true }
        let wanted = Self.has(text, Self.change), named = part(text) != nil || site.sections.contains { s in s.items.contains { $0.title.count > 2 && Self.words(text, NSRegularExpression.escapedPattern(for: $0.title)) } }
        if wanted {
            if named || has(Self.pageWords) { return true }
            var copy = site
            if Sites.applyLook(text.lowercased(), to: &copy) { return true }
            if Self.has(text, Self.lead + #"(?:(?:can|could) you )?(?:please )?(?:add|insert|embed|remove|delete|move|swap|mention|include|rewrite|shorten|replace|rename|(?:make|change|write) (?:it|this|that|everything|all)|(?:call|name) it)\b"#) || has("bigger|smaller|larger|shorter|longer|darker|lighter|friendlier|funnier|simpler|more (?:personal|formal|professional|fun|playful|serious|modern|elegant)") { return true }
        }
        let recent = Date().timeIntervalSince(touched) < 600
        // "We open at 7", "our coffee is from Ilam": the owner describing what the page is about.
        let telling = Self.has(text, Self.lead + #"(?:we|we're|we've|our|it|it's|the|they|you can|people|customers|there(?:'s| is| are)|i|i'm|i've|my|(?:all|every|each|most|some)(?: of)? (?:our|the))\b"#)
            && !Self.has(text, Self.lead + #"it(?:'s| is| was) (?:\S+ )?(?:raining|snowing|cold|hot|warm|sunny|windy|late|early|dark outside|\S+ outside)\b"#)
        guard wanted || telling, recent || named || has(Self.pageWords) else { return false }
        return await belongs(text)
    }
    private func belongs(_ text: String) async -> Bool {
        let kinds = ["about the business or subject of the website", "about the speaker's own life, feelings or health", "a general remark, chat or request for help"]
        let c = try? await LanguageModelSession(instructions: "Someone is making a website with a voice assistant and sometimes talks about other things in between. Sort what they said.")
            .respond(to: "The website is about: \(site.name). \(site.intro.prefix(160))\nIts sections: \(site.sections.map(\.title).joined(separator: ", "))\n\nThey said: \(text)",
                     schema: GenerationSchema(root: Sites.object("Sort", [("kind", "what it is", DynamicGenerationSchema(name: "Kind", anyOf: kinds))]), dependencies: []), options: GenerationOptions(sampling: .greedy)).content
        return (try? c?.value(String.self, forProperty: "kind")) == kinds[0]
    }
    /// Asked again after something else came in between.
    var openQuestion: String? { stage == nil || stage == .edit ? nil : question }

    /// "How about a dark background?" -> "make it a dark background".
    private static func plain(_ s: String) -> String { s.replacingOccurrences(of: lead + "(?:how|what) (?:about|if) (?:(?:we|you) )?(?:(?:make|made|making|try|tried|trying) (?:it )?)?", with: "make it ", options: [.regularExpression, .caseInsensitive]) }

    private func edit(_ raw: String, quick: Action?) async -> Outcome? {
        let text = Self.plain(raw)
        func has(_ p: String) -> Bool { Self.words(text, p) }
        if Self.has(text, #"^\W*(?:(?:ok|okay|yes|yeah|no|thanks|thank you)\W+)*(?:i'?m (?:done|happy|finished)|i am (?:done|happy|finished)|done|finished|that'?s (?:it|all|perfect|great|good|enough)|(?:it )?looks (?:good|great|perfect)|perfect|no(?: more)?(?: changes)?|nothing(?: else)?|save it|finish(?: it)?|close it)(?: (?:now|with it|thanks|thank you|jarvis))*\W*$"#) { return finish() }
        if Self.has(text, #"^\W*(?:(?:no|please|jarvis|actually|ok|okay|can you)\W+)*(?:undo\b|(?:change|put|turn) (?:it|that) back|go back|back to (?:how|the way))"#) || has("the way it was|how it was before") {
            guard let last = history.popLast() else { return Outcome("There's nothing to undo.") }
            site = last; save(); draw(); return Outcome("I've put it back.")
        }
        let blanks = site.sections.indices.filter { site.sections[$0].intro == Self.missing }
        if !blanks.isEmpty, Self.has(text, #"^\W*(?:you (?:choose|decide|pick|write (?:it|them|that|something))|make (?:it|something) up|anything|i don'?t know|up to you)\b"#) {
            history.append(site)
            for i in blanks where active { site.sections[i].intro = ""; await write(i, "Write a general example for the owner to replace."); if site.sections.indices.contains(i), site.sections[i].items.isEmpty { site.sections[i].intro = Self.missing } }
            save(); draw(); return Outcome("I've written examples there. Change them to what's true before anyone sees it.")
        }
        let mine: [Action] = [.chat, .edit_site, .adjust, .change_time, .dark_mode, .trash_file, .make_site]
        if let quick, !mine.contains(quick), !(quick == .brightness && !has("screen|brightness|display")) { return nil }
        guard await meant(text, quick: quick) else { return nil }
        touched = Date()
        let before = site
        notes.append(text)
        let done = await apply(text)
        guard active else { return Outcome("I've stopped building.") }
        if try! JSONEncoder.sorted.encode(before) != JSONEncoder.sorted.encode(site) { history.append(before); if history.count > 30 { history.removeFirst() }; save() }
        draw()
        return Outcome(done)
    }

    /// "sam at example dot com", as speech is written down.
    static func spelled(_ s: String) -> String {
        guard has(s, #"e-?mail|\bdot com\b"#) else { return s }
        return s.replacingOccurrences(of: #"(?i)\s+dot\s+"#, with: ".", options: .regularExpression).replacingOccurrences(of: #"(?i)(\S+)\s+at\s+(\S+\.\S+)"#, with: "$1@$2", options: .regularExpression)
    }

    private func apply(_ text: String) async -> String {
        if let r = await extras(text) { return r }
        func m(_ p: String) -> [String]? { Sites.match(text, "(?:(?:actually|also|no|jarvis) )*(?:\(p))") }
        let found = Sites.contacts(Self.spelled(text))
        if !found.isEmpty { for c in found where !site.contact.contains(c) { site.contact.append(c) }; if found[0].contains("@"), let r = fill("form", found[0]) { return r }; draw(focus: "contact"); return "I've added that as your contact." }
        // Exact words.
        if let x = m("(?:change|set|make|the|rename|i want) ?(?:the |my |its )?(?:web ?site(?:'s)? |site(?:'s)? |page(?:'s)? |main )?(title|name|headline|heading|site|web ?site)(?: (?:of|on|for) (?:the |my )?(?:web ?site|site|page))? (?:should )?(?:to |into |be |say |to say |as )+(.+)") , !Self.has(x[2], "^\\W*(?:(?:be|a|bit|little|much|more|and|the|very|bigger|smaller|larger|darker|lighter|shorter|longer|funnier|cent(?:er|re)(?:ed)?|dark|light|\(Site.colors.keys.joined(separator: "|")))\\W*)+$") {
            let t = x[2].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            if Self.words(x[1], "headline|heading") { site.headline = t.prefix(1).uppercased() + t.dropFirst(); return "The headline now says \(t)." }
            site.name = Self.name(from: t); return "It's now called \(site.name)."
        }
        if let x = m("(?:call|name|rename) (?:it|the (?:site|web ?site)) (?:to )?(.+)") { site.name = Self.name(from: x[1]); return "It's now called \(site.name)." }
        let i = part(text)
        let list = site.sections.map(\.title).joined(separator: ", ")
        if let i, m("(?:move|put) .*") != nil, Self.words(text, "up|down|top|bottom|first|last|above|below|before|after|end|start") {
            let s = site.sections.remove(at: i)
            var to = i
            if Self.words(text, "top|start") || Self.has(text, #"\bfirst\W*$"#) { to = 0 } else if Self.words(text, "bottom|end") || Self.has(text, #"\blast\W*$"#) { to = site.sections.count }
            else if Self.words(text, "up") { to = max(0, i - 1) } else if Self.words(text, "down") { to = min(site.sections.count, i + 1) }
            else if let r = text.range(of: #"(?i)\b(above|before|below|after)\b"#, options: .regularExpression), let j = part(String(text[r.upperBound...])) { to = Self.words(String(text[r]), "above|before") ? j : j + 1 }
            site.sections.insert(s, at: to); draw(focus: "part-\(to + 1)")
            return "I've moved \(s.title)."
        }
        if m("(?:remove|delete|get rid of|take (?:out|away|off)|i don'?t (?:want|like|need)) .*") != nil {
            if Self.words(text, "contact|email|phone") { site.contact = []; return "I've removed the contact details." }
            if i == nil || !Self.words(text, "sections?|part") { for (a, s) in site.sections.enumerated() { if let b = s.items.firstIndex(where: { $0.title.count > 2 && Self.words(text, NSRegularExpression.escapedPattern(for: $0.title)) }) { let t = site.sections[a].items.remove(at: b).title; return "I've removed \(t)." } } }
            if let i { return "I've removed \(site.sections.remove(at: i).title)." }
            if Self.words(text, "intro|introduction") { site.intro = ""; return "I've removed the introduction." }
            return "Which part should go? There's \(list)."
        }
        if let x = m("(?:add|include|put(?: in)?|i (?:want|need|would like)|i'd like|give me|it (?:should have|needs)) (?:a |an |another |some |the |one more )?(?:new )?(.+?)"), i == nil || Self.words(text, "new|another"),
           Self.words(text, "sections?|add|include"), !Self.words(text, "headline|intro|heading") {
            guard site.sections.count < 10 else { return "It already has ten sections. Remove one first." }
            let t = x[1].replacingOccurrences(of: #"(?i)^(?:sections? )?(?:(?:for|about|on|called|named|with|of) )?(?:the |our |my |a )?|\s*\bsections?\b.*$| (?:where|that|which|saying|with|to the (?:site|page|web ?site)) .*$"#, with: "", options: .regularExpression)
            let title = t.isEmpty ? "More" : String(t.prefix(48))
            return await add(title, request: text) ? "I've added \(site.sections.last?.title ?? title)." : "I've made a place for \(title.lowercased()). Tell me what it should say."
        }
        // Looks, unless a sentence is about what the words say.
        let about = Self.words(text, "say|says|mention|write|rewrite|wording|talk|tell|describe|text about")
        if !about, Self.has(text, Self.change), look(text) { return "How's that?" }
        // The words themselves.
        if Self.words(text, "headline|heading|intro|introduction|opening line|top of the page|first line") { await rewriteOpening(text); return "I've rewritten the top." }
        if let i, site.sections[i].extra != nil { return "That part has no writing of mine. You can add to it, move it or remove it." }
        if let i { await write(i, text); return "I've rewritten \(site.sections[i].title). How's that?" }
        if Self.words(text, "everything|all|whole|text|wording|words|it|website|site|page|more|less|too"), !Self.has(text, #"^\W*(?:we|our|my)\b"#) {
            await rewriteOpening(text)
            for i in site.sections.indices where active && site.sections[i].extra == nil { await write(i, text) }
            return "I've rewritten the page. Say undo if you liked it better before."
        }
        // A new fact: put it where it belongs.
        if let i = await home(for: text) { await write(i, "Work this in: \(text)"); return "I've put that in \(site.sections[i].title)." }
        await rewriteOpening("Work this in: \(text)")
        return "I've worked that in at the top."
    }

    /// The section being talked about.
    func part(_ said: String) -> Int? {
        let n = site.sections.count
        for (w, i) in [("first", 0), ("second", 1), ("third", 2), ("fourth", 3), ("fifth", 4), ("sixth", 5), ("last", n - 1)] where Self.words(said, "\(w) (?:section|one|part)") && i < n && i >= 0 { return i }
        let small: Set<Substring> = ["the", "our", "and", "your", "what", "with", "for", "about", "how", "why", "you", "section", "make", "more", "this", "that"]
        let spoken = Set(said.lowercased().split { !$0.isLetter && !$0.isNumber })
        let scores = site.sections.map { s -> Double in
            let t = Set(s.title.lowercased().split { !$0.isLetter && !$0.isNumber }).subtracting(small).filter { $0.count > 2 }
            return t.isEmpty ? 0 : Double(t.intersection(spoken).count) / Double(t.count)
        }
        guard let best = scores.max(), best >= 0.34 else { return nil }
        return scores.firstIndex(of: best)
    }
    private func home(for fact: String) async -> Int? {
        let titles = site.sections.filter { $0.extra == nil }.map(\.title)
        guard Set(titles).count == titles.count, !titles.isEmpty else { return nil }
        let c = await reply(Sites.object("Place", [("section", "where it fits best", DynamicGenerationSchema(name: "Which", anyOf: titles + ["the opening"]))]), "The owner of a website said: \(fact)\nWhich section should mention it?")
        return (try? c?.value(String.self, forProperty: "section")).flatMap { site.sections.map(\.title).firstIndex(of: $0) }
    }

    // MARK: Saving

    /// What gets saved: never the parts still waiting for the owner's words.
    var finished: Site { var s = site; s.sections.removeAll { Extras.isEmpty($0) }; return s }
    private func save() {
        guard stage == .edit || !site.sections.isEmpty else { return }
        if site.slug.isEmpty { site.slug = Sites.freeSlug(site.name) }
        do { try Sites.save(finished) } catch { NSLog("Jarvis: couldn't save the site: %@", "\(error)") }
    }
    private func finish() -> Outcome {
        let empty = site.sections.filter { Extras.isEmpty($0) }.map(\.title)
        site = finished; save(); Extras.tidy(site); waiting = nil; stage = nil; question = ""; doing = ""; draw()
        let done = "\(site.name) is saved in your Sites folder." + (empty.isEmpty ? "" : " I left out \(empty.formatted(.list(type: .and))), because it had nothing in it.") + " Say change my website to carry on later."
        guard GitHub.connected else { return Outcome(done) }
        let s = site
        return Outcome(done + " Shall I put it on your GitHub, where anyone can see it?") { await GitHub.publish(s) }
    }
    private func close() { opening?.cancel(); stage = nil; window?.close() }
    func windowWillClose(_ n: Notification) { if stage == .edit { save() }; opening?.cancel(); stage = nil; doing = "" }

    // MARK: The window

    private func show() {
        guard showsWindow else { return }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.delegate = self; w.title = "Building your website"; w.minSize = NSSize(width: 480, height: 420)
            w.contentView = NSHostingView(rootView: BuilderView(builder: self, web: web))
            w.center(); window = w
        }
        window?.makeKeyAndOrderFront(nil); NSApp.activate()
    }

    private func draw(focus: String? = nil) {
        lastDraw = Date()
        let page = Sites.html(site).replacingOccurrences(of: "src=\"images/", with: "src=\"\(PhotoServer.scheme)://\(site.slug.isEmpty ? "none" : site.slug)/")
        func between(_ a: String, _ b: String) -> String { page.range(of: a).flatMap { x in page.range(of: b, range: x.upperBound..<page.endIndex).map { String(page[x.upperBound..<$0.lowerBound]) } } ?? "" }
        let style = between("<style>", "</style>") + "body,.top,.hero,article{transition:background-color .7s,color .7s,border-color .7s}", body = between("<body>", "</body>")
        guard showsWindow else { return }
        if !loaded { loaded = true; shown = (style, body); web.loadHTMLString(page, baseURL: nil); return }
        guard focus != nil || shown != (style, body) else { return }
        shown = (style, body)
        web.callAsyncJavaScript("""
            const s = document.querySelector('style'); if (s && s.textContent !== style) s.textContent = style;
            if (window.was !== body) { window.was = body; document.body.innerHTML = body; }
            if (focus) { const e = document.getElementById(focus); if (e) e.scrollIntoView({behavior: 'smooth', block: focus === 'top' ? 'start' : 'center'}); }
            """, arguments: ["style": style, "body": body, "focus": focus ?? ""], in: nil, in: .defaultClient) { _ in }
    }
    /// The preview never leaves the page being built.
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        decisionHandler(a.navigationType == .other || a.request.url?.fragment != nil && a.request.url?.scheme == "about" ? .allow : .cancel)
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { shown = ("", ""); draw() }
    /// For tests.
    func picture() async -> NSImage? { try? await web.takeSnapshot(configuration: nil) }
}

private extension String { func ifEmpty(_ s: String) -> String { isEmpty ? s : self } }
private extension JSONEncoder { static var sorted: JSONEncoder { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return e } }

private struct Page: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ v: WKWebView, context: Context) {}
}

struct BuilderView: View {
    @ObservedObject var builder: Builder
    let web: WKWebView
    @State private var typed = ""
    var body: some View {
        VStack(spacing: 0) {
            Page(web: web)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if !builder.doing.isEmpty { ProgressView().controlSize(.small) }
                    Text(builder.doing.isEmpty ? (builder.active ? builder.question : "Saved. Say \u{201C}change my website\u{201D} to carry on.") : builder.doing + "\u{2026}")
                        .font(.title3.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                }
                if builder.active {
                    TextField(builder.stage == .edit ? "Say it or type it: \u{201C}make it darker\u{201D}, \u{201C}add a photo\u{201D}, \u{201C}add a contact form\u{201D}, \u{201C}undo\u{201D}" : "Say it or type it. \u{201C}You choose\u{201D} works too.", text: $typed)
                        .textFieldStyle(.roundedBorder).controlSize(.large)
                        .onSubmit { let t = typed; typed = ""; if !t.trimmingCharacters(in: .whitespaces).isEmpty { builder.onType?(t) } }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
