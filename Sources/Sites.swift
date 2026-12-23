import AppKit
import FoundationModels

/// A website Jarvis made. The words come from the on-device model, the design from code here,
/// so a page always works and never contains code written by the model.
struct Site: Codable {
    struct Item: Codable { var title: String; var text: String }
    struct Section: Codable { var title: String; var intro: String; var layout: String; var items: [Item] }
    var slug: String
    var name: String
    var headline: String
    var intro: String
    var style: String
    var color: String
    var dark: Bool
    var sections: [Section]
    var contact: [String] = []   // Only details the user said.

    static let colors = ["red": 4, "orange": 24, "yellow": 44, "gold": 42, "green": 150, "teal": 178, "blue": 217, "navy": 225, "purple": 268, "violet": 262, "pink": 334, "brown": 20]
    static let styles = ["elegant", "bold", "playful", "simple", "technical"]
}

@MainActor
enum Sites {
    static var folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Sites/Jarvis")
    static func page(_ slug: String) -> URL { folder.appendingPathComponent("\(slug)/index.html") }

    /// The site being talked about: one named in the command, or else the latest.
    static func current(_ said: String = "") -> Site? {
        let all = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .map { $0.appendingPathComponent("site.json") }
            .compactMap { f -> (Site, Date)? in
                guard let d = try? Data(contentsOf: f), let s = try? JSONDecoder().decode(Site.self, from: d) else { return nil }
                return (s, (try? FileManager.default.attributesOfItem(atPath: f.path)[.modificationDate] as? Date) ?? .distantPast)
            }.sorted { $0.1 > $1.1 }.map(\.0)
        return all.first { said.range(of: "\\b\(NSRegularExpression.escapedPattern(for: $0.name))\\b", options: [.regularExpression, .caseInsensitive]) != nil } ?? all.first
    }

    static func save(_ s: Site) throws {
        let dir = folder.appendingPathComponent(s.slug)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try html(s).write(to: dir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try JSONEncoder().encode(s).write(to: dir.appendingPathComponent("site.json"), options: .atomic)
    }

    // MARK: Understanding

    private static let polite = "(?:(?:please|ok|okay|hey|now|and|then|can you|could you|would you|will you|i want you to|i need you to|i'd like you to) )*"
    private static let thing = "(?:web ?sites?|web ?pages?|landing page|home ?page|portfolio(?: site| page)?|site|page)"
    static func match(_ said: String, _ p: String) -> [String]? {
        let c = said.trimmingCharacters(in: CharacterSet(charactersIn: " .?!,")).replacingOccurrences(of: "\u{2019}", with: "'")
        let re = try! NSRegularExpression(pattern: "^\(polite)(?:\(p))$", options: .caseInsensitive)
        guard let m = re.firstMatch(in: c, range: NSRange(c.startIndex..., in: c)) else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: c).map { String(c[$0]) } ?? "" }
    }
    static func isMake(_ said: String) -> Bool {
        match(said, "(?:(?:make|build|create|design|write|code|generate|develop)(?: me| us)? |i (?:want|need) )(?:a |an |another |my |the |one )?(?:\\S+ ){0,5}?\(thing)\\b.*") != nil && !isEdit(said)
    }
    private static let tint = "(?:" + Site.colors.keys.sorted().joined(separator: "|") + ")"
    static func isEdit(_ said: String) -> Bool {
        match(said, "(?:make|change|turn|switch|set) (?:the |my |this |that )(?:\\S+ ){0,3}?\(thing)\\b.*|(?:make|change|turn) it (?:to )?\(tint)|(?:add|remove|delete) (?:a |an |the )?(?:\\S+ ){0,6}?section\\b.*|change (?:the |its )?(?:title|name|headline|colou?r|style)\\b.*\(thing)?.*") != nil
    }

    static func parse(_ said: String) -> Step? {
        if match(said, "(?:take (?:down|offline)|unpublish|remove|take) (?:the |my |this )?(?:\\S+ ){0,3}?\(thing)(?: (?:down|offline|off github|from github|off the internet|from the internet))?") != nil,
           said.range(of: "down|offline|unpublish|github|internet", options: [.regularExpression, .caseInsensitive]) != nil { return Step(action: .unpublish_site) }
        if match(said, "(?:publish|push|upload|deploy|put|post|send|commit) (?:it|this|that|(?:the |my |this )?(?:\\S+ ){0,3}?\(thing))(?: (?:up )?(?:to|on|onto|in|live|online)\\b.*)?") != nil,
           said.range(of: "publish|deploy|github|git hub|online|live|\(thing)", options: [.regularExpression, .caseInsensitive]) != nil,
           said.range(of: "note|reminder|calendar|list", options: [.regularExpression, .caseInsensitive]) == nil { return Step(action: .publish_site, text: said) }
        if isEdit(said) { return Step(action: .edit_site, text: said) }
        if isMake(said) { return Step(action: .make_site, text: said) }
        if match(said, "(?:open|show)(?: me)? (?:my |the )(?:new |last |latest )?(?:\\S+ ){0,3}?\(thing)") != nil, said.range(of: "home ?page", options: [.regularExpression, .caseInsensitive]) == nil { return Step(action: .open_site, text: said) }
        return nil
    }

    // MARK: Writing

    private static func object(_ name: String, _ p: [(String, String, DynamicGenerationSchema)]) -> DynamicGenerationSchema {
        DynamicGenerationSchema(name: name, properties: p.map { .init(name: $0.0, description: $0.1, schema: $0.2) })
    }
    private static let string = DynamicGenerationSchema(type: String.self)
    private static func sectionSchema() -> DynamicGenerationSchema {
        let item = object("Item", [("title", "two to five words", string), ("text", "one or two sentences", string)])
        return object("Section", [
            ("title", "two to five words", string), ("intro", "one sentence", string),
            ("layout", "cards for things on offer, steps for a process, questions for questions and answers", DynamicGenerationSchema(name: "Layout", anyOf: ["cards", "steps", "questions"])),
            ("items", "", DynamicGenerationSchema(arrayOf: item, minimumElements: 3, maximumElements: 4)),
        ])
    }
    private static let rules = """
    You write the words for small websites. Write warm, specific, natural copy that speaks to the visitor. \
    Plain text only: no markdown, code, links or emoji. Never invent facts the owner didn't give: no prices, dates, awards, numbers, \
    addresses, phone numbers, opening hours, customer names, reviews, branches or past work. \
    No contact details, newsletters, sign-ups or social media. If you don't know something, describe it in general terms.
    """
    private static func section(_ c: GeneratedContent) throws -> Site.Section {
        Site.Section(title: tidy(try c.value(String.self, forProperty: "title")), intro: tidy(try c.value(String.self, forProperty: "intro")),
                     layout: try c.value(String.self, forProperty: "layout"),
                     items: try c.value([GeneratedContent].self, forProperty: "items").map {
                         Site.Item(title: tidy(try $0.value(String.self, forProperty: "title")), text: tidy(try $0.value(String.self, forProperty: "text"))) })
    }
    /// The model still makes up contact details and sign-ups sometimes, so anything like that is taken out here.
    static func invented(_ i: Site.Item, said: String) -> Bool {
        let t = i.title + " " + i.text
        if t.range(of: #"@|\[|https?:|www\.|\d[\d ()-]{5,}\d|[$€£₹]\s?\d|\b\d+ ?(?:%|percent|years|customers|clients|awards)|\b(newsletter|subscribe|sign up|social media|follow (us|me)|phone number|e-?mail address|contact (us|me)|call (us|me)|visit our website|testimonials?|our (locations|branches)|award)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        return i.title.range(of: #"^(e-?mail|phone|address|contact.*|get in touch|opening hours|prices?|pricing)$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
    static func honest(_ sections: [Site.Section], said: String) -> [Site.Section] {
        sections.compactMap { x in
            var x = x
            if x.title.range(of: #"\b(contact|get in touch|testimonials?|reviews|follow|newsletter|pricing|prices)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { return nil }
            x.items.removeAll { invented($0, said: said) }
            if invented(Site.Item(title: "", text: x.intro), said: said) { x.intro = "" }
            return x.items.count < 2 ? nil : x
        }
    }
    /// "a dark website about trekking" -> the look is handled separately, so it doesn't end up in the text.
    static func brief(_ said: String) -> String {
        said.replacingOccurrences(of: "(?i)\\b(?:dark|light|\(tint)|playful|elegant|bold|simple|minimal|modern|clean|fancy)(?: and (?:dark|light|\(tint)|playful|elegant|bold|simple|minimal|modern|clean|fancy))? (?=(?:\\S+ )?\(thing)\\b)", with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)[,.]? *(?:with )?(?:my |the )?(?:e-?mail|phone|number|contact)[^,.]*(?:is|:)? \S*[@\d]\S*[\d ()-]*"#, with: "", options: .regularExpression)
    }
    private static func tidy(_ s: String) -> String {
        s.replacingOccurrences(of: #"[*_#`]+"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func write(_ said: String) async throws -> Site {
        let root = object("Site", [
            ("name", "the site's name, one to four words", string),
            ("headline", "a short, memorable line, under nine words", string),
            ("intro", "two sentences that say what this is and who it is for", string),
            ("style", "the look that suits it", DynamicGenerationSchema(name: "Style", anyOf: Site.styles)),
            ("color", "main colour that suits it", DynamicGenerationSchema(name: "Color", anyOf: Site.colors.keys.sorted())),
            ("sections", "different topics, no contact section", DynamicGenerationSchema(arrayOf: sectionSchema(), minimumElements: 3, maximumElements: 3)),
        ])
        let c = try await LanguageModelSession(instructions: rules).respond(to: "Write the website this person asked for: \(brief(said).prefix(600))",
                                                                            schema: GenerationSchema(root: root, dependencies: [])).content
        let lower = said.lowercased()
        var name = tidy(try c.value(String.self, forProperty: "name"))
        if let n = spokenName(said) { name = n }
        if name.isEmpty { name = "My Website" }
        var s = Site(slug: "", name: name, headline: tidy(try c.value(String.self, forProperty: "headline")), intro: tidy(try c.value(String.self, forProperty: "intro")),
                     style: try c.value(String.self, forProperty: "style"), color: try c.value(String.self, forProperty: "color"), dark: false,
                     sections: try c.value([GeneratedContent].self, forProperty: "sections").map(section))
        s.sections = honest(s.sections, said: said)
        if invented(Site.Item(title: "", text: s.intro), said: said) { s.intro = "" }
        if invented(Site.Item(title: "", text: s.headline), said: said) || s.headline.isEmpty { s.headline = name }
        if s.sections.isEmpty { throw CocoaError(.featureUnsupported) }
        applyLook(lower, to: &s)
        s.contact = contacts(said)
        s.slug = freeSlug(name)
        return s
    }

    /// "called Blue Cup" beats whatever the model came up with.
    static func spokenName(_ said: String) -> String? {
        guard let r = said.range(of: #"\b(?:called|named|titled) "#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let rest = String(said[r.upperBound...]).replacingOccurrences(of: #"(?i)(,|\.(?=\s|$)|\b(?:with|and|that|which|for|about|where|in (?:red|blue|green|dark)|using|to)\b).*$"#, with: "", options: .regularExpression)
        let n = rest.trimmingCharacters(in: CharacterSet(charactersIn: " .?!\"'"))
        return n.isEmpty || n.count > 40 ? nil : n.split(separator: " ").map { $0.first!.isLowercase ? $0.prefix(1).uppercased() + $0.dropFirst() : String($0) }.joined(separator: " ")
    }
    static func contacts(_ said: String) -> [String] {
        [#"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, #"\+?\d[\d ()-]{6,}\d"#].compactMap { said.range(of: $0, options: [.regularExpression, .caseInsensitive]).map { String(said[$0]) } }
    }
    static func freeSlug(_ name: String) -> String {
        let base = String((name.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) ?? name).lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(40))
        let b = base.isEmpty ? "website" : base
        var s = b, n = 2
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(s).path) { s = "\(b)-\(n)"; n += 1 }
        return s
    }

    @discardableResult
    static func applyLook(_ said: String, to s: inout Site) -> Bool {
        var changed = false
        func has(_ w: String) -> Bool { said.range(of: "\\b(?:\(w))\\b", options: [.regularExpression, .caseInsensitive]) != nil }
        // Colour names only count next to words about looks, so "a site about blue whales" isn't a colour choice.
        if let m = said.range(of: "\\b\(tint)\\b(?= (?:web|site|page|theme|colou?r|and|background|design)|\\W*$)|(?<=\\bin )\(tint)\\b", options: [.regularExpression, .caseInsensitive]) { s.color = said[m].lowercased(); changed = true }
        if has("dark(?: mode| theme| background| web ?site| site| page| colou?rs?)?") , has("dark (?:mode|theme|background|web ?site|site|page|colou?rs?)|(?:page|site|website|it) dark(?:er)?") { s.dark = true; changed = true }
        if has("light (?:mode|theme|background|web ?site|site|page)|(?:page|site|website|it) (?:light|lighter|white)") { s.dark = false; changed = true }
        for (w, v) in [("elegant|classy|fancy", "elegant"), ("bold|loud|striking", "bold"), ("playful|fun|cute", "playful"), ("simple|minimal|clean|plain", "simple"), ("technical|techy|futuristic|modern", "technical")] where has(w) { s.style = v; changed = true }
        return changed
    }

    /// Changes one site as asked. Returns what was done, or nil when the change isn't understood.
    static func edit(_ s: inout Site, _ said: String) async throws -> String? {
        if let m = match(said, "(?:change|set|make) (?:the |my |its )?(?:web ?site(?:'s)? |site(?:'s)? |page(?:'s)? )?(title|name|headline)(?: (?:of|on) (?:the |my )?\(thing))? (?:to |into )?(.+)") {
            let t = m[2].trimmingCharacters(in: .whitespaces)
            if m[1].lowercased() == "headline" { s.headline = t } else { s.name = t }
            return "It now says \(t)."
        }
        if let m = match(said, "(?:remove|delete) (?:the |my )?(.+?) section\\b.*") {
            guard let i = s.sections.firstIndex(where: { $0.title.localizedCaseInsensitiveContains(m[1]) }) else { return "I can't find a section called \(m[1]). There's " + s.sections.map(\.title).joined(separator: ", ") + "." }
            let t = s.sections.remove(at: i).title
            return "I removed \(t)."
        }
        if match(said, "add .*\\bsection\\b.*") != nil {
            guard s.sections.count < 8 else { return "That site already has eight sections. Remove one first." }
            let c = try await LanguageModelSession(instructions: rules).respond(to: "The website is \(s.name): \(s.intro)\nIt already has: \(s.sections.map(\.title).joined(separator: ", ")).\nWrite the one new section asked for: \(said.prefix(400))",
                                                                                schema: GenerationSchema(root: sectionSchema(), dependencies: [])).content
            guard let n = honest([try section(c)], said: said).first else { return "I couldn't write that section without making things up. Tell me more about what it should say." }
            s.sections.append(n)
            return "I added a section called \(n.title)."
        }
        return applyLook(said, to: &s) ? "Done." : nil
    }

    // MARK: Design

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func html(_ s: Site) -> String {
        let hue = Site.colors[s.color] ?? 217
        let e = escape
        let sat = s.color == "brown" ? 38 : s.color == "navy" ? 60 : 68
        // Colours are chosen so text stays readable on every background.
        let c = s.dark
            ? "--bg:hsl(\(hue) 22% 8%);--panel:hsl(\(hue) 20% 13%);--ink:hsl(\(hue) 20% 95%);--soft:hsl(\(hue) 12% 74%);--line:hsl(\(hue) 18% 24%);--main:hsl(\(hue) \(sat)% 70%);--on:hsl(\(hue) 40% 8%);--wash:hsl(\(hue) 40% 15%)"
            : "--bg:hsl(\(hue) 30% 98%);--panel:#fff;--ink:hsl(\(hue) 30% 12%);--soft:hsl(\(hue) 12% 36%);--line:hsl(\(hue) 24% 87%);--main:hsl(\(hue) \(sat)% 30%);--on:#fff;--wash:hsl(\(hue) 55% 93%)"
        let look: (head: String, body: String, radius: Int, weight: Int, track: String) = switch s.style {
        case "elegant": ("'Iowan Old Style','Palatino Linotype',Georgia,serif", "Seravek,'Gill Sans Nova',Calibri,system-ui,sans-serif", 2, 500, "-.015em")
        case "bold": ("'Avenir Next Condensed','Arial Narrow',Impact,sans-serif", "'Avenir Next',Avenir,system-ui,sans-serif", 0, 800, "-.01em")
        case "playful": ("ui-rounded,'Hiragino Maru Gothic ProN',Quicksand,system-ui,sans-serif", "ui-rounded,Quicksand,system-ui,sans-serif", 26, 800, "-.02em")
        case "technical": ("ui-monospace,'SF Mono',Menlo,Consolas,monospace", "system-ui,sans-serif", 6, 600, "-.04em")
        default: ("'Helvetica Neue',Helvetica,Arial,sans-serif", "'Helvetica Neue',Helvetica,Arial,sans-serif", 8, 700, "-.035em")
        }
        let ids = s.sections.indices.map { "part-\($0 + 1)" }
        let nav = zip(ids, s.sections).prefix(5).map { "<a href=\"#\($0)\">\(e($1.title))</a>" }.joined()
        let body = zip(ids, s.sections).map { id, x in
            let items: String
            switch x.layout {
            case "steps": items = "<ol class=\"steps\">" + x.items.map { "<li><h3>\(e($0.title))</h3><p>\(e($0.text))</p></li>" }.joined() + "</ol>"
            case "questions": items = "<div class=\"questions\">" + x.items.map { "<details><summary>\(e($0.title))</summary><p>\(e($0.text))</p></details>" }.joined() + "</div>"
            default: items = "<div class=\"cards\">" + x.items.map { "<article><h3>\(e($0.title))</h3><p>\(e($0.text))</p></article>" }.joined() + "</div>"
            }
            return "<section id=\"\(id)\"><div class=\"wrap\"><header><h2>\(e(x.title))</h2>\(x.intro.isEmpty ? "" : "<p>\(e(x.intro))</p>")</header>\(items)</div></section>"
        }.joined(separator: "\n")
        let contact = s.contact.isEmpty ? "" : "<section id=\"contact\"><div class=\"wrap\"><header><h2>Get in touch</h2></header><p class=\"contact\">" +
            s.contact.map { "<a href=\"\($0.contains("@") ? "mailto:" : "tel:")\(e($0.filter { !$0.isWhitespace }))\">\(e($0))</a>" }.joined(separator: "<br>") + "</p></div></section>"
        // A quiet line pattern, different for every site.
        let seed = Double(s.slug.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) % 9973 })
        let art = (0..<14).map { i -> String in
            let k = Double(i), pts = (0...24).map { j -> String in
                let x = Double(j) / 24 * 600
                let y = 40 + k * 26 + sin(x / 90 + k * 0.33 + seed) * (18 + 22 * sin(seed + k * 0.21)) + cos(x / 47 + seed * 0.7) * 9
                return String(format: "%.0f,%.1f", x, y)
            }.joined(separator: " ")
            return "<polyline points=\"\(pts)\"/>"
        }.joined()
        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(e(s.name))</title>
        <meta name="description" content="\(e(s.intro))">
        <style>
        :root{\(c);color-scheme:\(s.dark ? "dark" : "light")}
        *{box-sizing:border-box}
        html{scroll-behavior:smooth;scroll-padding-top:5rem}
        body{margin:0;background:var(--bg);color:var(--ink);font:1.0625rem/1.65 \(look.body);overflow-wrap:break-word}
        h1,h2,h3,.brand{font-family:\(look.head);font-weight:\(look.weight);letter-spacing:\(look.track);line-height:1.12;text-wrap:balance;margin:0}
        .wrap{width:min(100% - 2.5rem,68rem);margin-inline:auto}
        a{color:var(--main)}
        a:focus-visible,summary:focus-visible{outline:3px solid var(--main);outline-offset:3px}
        .top{position:sticky;top:0;z-index:2;background:var(--bg);border-bottom:1px solid var(--line)}
        .top .wrap{display:flex;flex-wrap:wrap;gap:.4rem 1.6rem;align-items:center;justify-content:space-between;padding-block:.9rem}
        .brand{font-size:1.2rem;color:var(--ink);text-decoration:none}
        nav{display:flex;flex-wrap:wrap;gap:.3rem 1.4rem}
        nav a{color:var(--soft);text-decoration:none;font-size:.95rem;padding-block:.3rem}
        nav a:hover{color:var(--main)}
        .hero{background:var(--wash);overflow:hidden}
        .hero .wrap{display:grid;grid-template-columns:1.25fr 1fr;gap:3rem;align-items:center;padding-block:clamp(3.5rem,9vw,7rem)}
        h1{font-size:clamp(2.5rem,6.4vw,4.6rem)}
        .hero p{font-size:1.2rem;color:var(--soft);max-width:36rem;margin:1.4rem 0 2rem}
        .button{display:inline-block;background:var(--main);color:var(--on);text-decoration:none;font-weight:600;padding:.85rem 1.6rem;border-radius:\(look.radius)px}
        .button:hover{filter:brightness(1.12)}
        .art{width:100%;height:auto;fill:none;stroke:var(--main);stroke-width:2.2;opacity:.75}
        section{padding-block:clamp(3.2rem,8vw,6rem);border-bottom:1px solid var(--line)}
        section header{max-width:42rem;margin-bottom:2.4rem}
        h2{font-size:clamp(1.8rem,4vw,2.7rem)}
        section header p{color:var(--soft);font-size:1.1rem;margin:.8rem 0 0}
        h3{font-size:1.25rem;margin-bottom:.5rem}
        article p,li p,details p{margin:0;color:var(--soft)}
        .cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,15rem),1fr));gap:1.2rem}
        article{background:var(--panel);border:1px solid var(--line);border-radius:\(look.radius)px;padding:1.6rem}
        .steps{list-style:none;counter-reset:n;margin:0;padding:0;display:grid;gap:1.8rem;max-width:46rem}
        .steps li{counter-increment:n;position:relative;padding-left:4rem}
        .steps li::before{content:counter(n);position:absolute;left:0;top:0;font:\(look.weight) 2.4rem/1 \(look.head);color:var(--main)}
        .questions{max-width:46rem}
        details{border-top:1px solid var(--line);padding-block:1.1rem}
        details:last-child{border-bottom:1px solid var(--line)}
        summary{cursor:pointer;font-weight:600;font-size:1.12rem}
        details p{margin-top:.7rem}
        .contact{font-size:1.3rem;margin:0}
        footer{padding-block:2.2rem;color:var(--soft);font-size:.95rem}
        @media(max-width:46rem){.hero .wrap{grid-template-columns:1fr}.art{display:none}.top{position:static}}
        @media(prefers-reduced-motion:reduce){html{scroll-behavior:auto}}
        </style>
        </head>
        <body>
        <div class="top"><div class="wrap"><a class="brand" href="#top">\(e(s.name))</a><nav>\(nav)</nav></div></div>
        <main id="top">
        <div class="hero"><div class="wrap"><div><h1>\(e(s.headline))</h1><p>\(e(s.intro))</p><a class="button" href="#\(s.contact.isEmpty ? ids.first ?? "top" : "contact")">\(s.contact.isEmpty ? "See more" : "Get in touch")</a></div><svg class="art" viewBox="0 0 600 440" aria-hidden="true">\(art)</svg></div></div>
        \(body)
        \(contact)
        </main>
        <footer><div class="wrap">\(e(s.name))</div></footer>
        </body>
        </html>
        """
    }
}

/// Puts sites on GitHub with a key that can only write to one repository.
@MainActor
enum GitHub {
    static var home = URL.applicationSupportDirectory.appendingPathComponent("Siddus Jarvis")
    /// "owner/repo". Set with: Jarvis --connect owner/repo
    static var repo: String? {
        get { UserDefaults.standard.string(forKey: "siteRepo") }
        set { UserDefaults.standard.set(newValue, forKey: "siteRepo") }
    }
    static var testRemote: String?   // A local folder, for tests.
    static var connected: Bool { repo != nil && FileManager.default.fileExists(atPath: key.path) }
    static var key: URL { home.appendingPathComponent("github_key") }
    private static var remote: String { testRemote ?? "git@github.com:\(repo ?? "").git" }
    static var address: URL? {
        guard let p = repo?.split(separator: "/"), p.count == 2 else { return nil }
        return URL(string: "https://\(p[0].lowercased()).github.io/\(p[1])/")
    }
    // GitHub's published host key, so nothing else can pose as GitHub: https://api.github.com/meta
    private static let host = "github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl\n"

    /// Makes the key and returns its public half, to add to the repository as a deploy key.
    static func connect(_ name: String) async -> String? {
        guard name.range(of: #"^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else { return nil }
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try? host.write(to: home.appendingPathComponent("known_hosts"), atomically: true, encoding: .utf8)
        if !FileManager.default.fileExists(atPath: key.path) {
            guard await Shell.run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", "siddus-jarvis", "-f", key.path]).code == 0 else { return nil }
        }
        // Commits use GitHub's no-reply address, so no real email is ever published.
        struct User: Decodable { var id: Int; var login: String }
        guard let u = URL(string: "https://api.github.com/users/\(name.split(separator: "/")[0])"),
              let (d, _) = try? await URLSession.shared.data(from: u), let user = try? JSONDecoder().decode(User.self, from: d) else { return nil }
        UserDefaults.standard.set("\(user.id)+\(user.login)@users.noreply.github.com", forKey: "siteEmail")
        repo = name
        return try? String(contentsOf: key.appendingPathExtension("pub"), encoding: .utf8)
    }

    private static func git(_ args: [String], in dir: URL? = nil) async -> Shell.Result {
        let ssh = "/usr/bin/ssh -F /dev/null -i '\(key.path)' -o IdentitiesOnly=yes -o IdentityAgent=none -o BatchMode=yes -o ConnectTimeout=15 -o StrictHostKeyChecking=yes -o 'UserKnownHostsFile=\"\(home.appendingPathComponent("known_hosts").path)\"'"
        let email = UserDefaults.standard.string(forKey: "siteEmail") ?? "noreply@github.com"
        return await Shell.run("/usr/bin/git", (dir.map { ["-C", $0.path] } ?? []) +
            ["-c", "core.sshCommand=\(ssh)", "-c", "user.name=Siddu's Jarvis", "-c", "user.email=\(email)", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"] + args)
    }

    /// Copies one site into the repository, or takes it out, and pushes. Never forces, so nothing already there is overwritten blindly.
    private static func update(_ site: Site, remove: Bool) async -> String? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("jarvis-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }   // Only our own temporary copy.
        let c = await git(["clone", "-q", "--depth", "1", remote, dir.path])
        guard c.code == 0 else {
            NSLog("Jarvis: clone failed: %@", c.err)
            return c.err.contains("ermission denied") || c.err.contains("not found") ? "GitHub didn't accept my key. Check that it's added to the website repository." : "I couldn't reach GitHub."
        }
        let fm = FileManager.default, to = dir.appendingPathComponent(site.slug)
        do {
            if remove {
                guard fm.fileExists(atPath: to.path) else { return "That website isn't on GitHub." }
                try fm.removeItem(at: to)
            } else {
                try fm.createDirectory(at: to, withIntermediateDirectories: true)
                try Sites.html(site).write(to: to.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
            }
            try "".write(to: dir.appendingPathComponent(".nojekyll"), atomically: true, encoding: .utf8)
            try index(dir).write(to: dir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        } catch { return "I couldn't prepare the files." }
        _ = await git(["checkout", "-q", "-B", "main"], in: dir)
        guard await git(["add", "-A"], in: dir).code == 0 else { return "I couldn't prepare the files." }
        if await git(["diff", "--cached", "--quiet"], in: dir).code == 0 { return nil }   // Already up to date.
        guard await git(["commit", "-q", "-m", "\(remove ? "Remove" : "Publish") \(site.name)"], in: dir).code == 0 else { return "I couldn't save the change." }
        let p = await git(["push", "-q", "origin", "main"], in: dir)
        if p.code != 0 { NSLog("Jarvis: push failed: %@", p.err) }
        return p.code == 0 ? nil : p.err.contains("read only") || p.err.contains("denied") ? "GitHub didn't let me write to the website repository." : "The upload to GitHub didn't work."
    }

    /// The front page: a list of every published site.
    private static func index(_ dir: URL) -> String {
        let fm = FileManager.default
        let links = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted().compactMap { f -> String? in
            guard !f.hasPrefix("."), let h = try? String(contentsOf: dir.appendingPathComponent("\(f)/index.html"), encoding: .utf8),
                  let a = h.range(of: "<title>"), let b = h.range(of: "</title>") else { return nil }
            return "<li><a href=\"\(Sites.escape(f))/\">\(h[a.upperBound..<b.lowerBound])</a></li>"
        }.joined()
        return "<!doctype html><html lang=\"en\"><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><title>Websites</title><style>:root{color-scheme:light dark}body{font:1.2rem/1.8 system-ui;max-width:40rem;margin:4rem auto;padding:0 1.25rem}ul{padding:0;list-style:none}</style><h1>Websites</h1><ul>\(links)</ul></html>\n"
    }

    static func publish(_ site: Site) async -> String {
        if let problem = await update(site, remove: false) { return problem }
        guard testRemote == nil, let url = address?.appendingPathComponent(site.slug, isDirectory: true) else { return "Published." }
        // GitHub needs a moment to put it online. Open it once it is really there.
        let want = Sites.html(site)
        Task {
            for _ in 0..<36 {
                try? await Task.sleep(for: .seconds(5))
                if let (d, _) = try? await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)), String(decoding: d, as: UTF8.self) == want { NSWorkspace.shared.open(url); return }
            }
        }
        return "\(site.name) is on your GitHub. I'll open it as soon as it's live, usually within a minute or two."
    }
    static func unpublish(_ site: Site) async -> String { await update(site, remove: true) ?? "\(site.name) is off GitHub. The page can take a few minutes to disappear." }
}
