import Foundation
import FoundationModels

/// Searches the web, reads the best pages, and answers from what they say. Nothing opens on screen.
enum Web {
    struct Result: Sendable { var title: String; var url: URL; var snippet: String; var text = ""; var headings = ""
        var site: String { (url.host ?? "").replacingOccurrences(of: #"^(www|m|en)\."#, with: "", options: .regularExpression) } }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral   // No cookies or history are kept.
        c.timeoutIntervalForRequest = 4; c.timeoutIntervalForResource = 5
        c.httpAdditionalHeaders = ["User-Agent": "DesktopVoiceAssistant/1.0", "Accept-Language": "en"]
        return URLSession(configuration: c)
    }()

    static func search(_ q: String) async -> [Result] {
        var c = URLComponents(string: "https://html.duckduckgo.com/html/")!
        c.queryItems = [.init(name: "q", value: q), .init(name: "kl", value: "wt-wt")]
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(500)) }
            guard let (d, r) = try? await session.data(from: c.url!), (r as? HTTPURLResponse)?.statusCode == 200 else { continue }
            let found = parse(String(decoding: d, as: UTF8.self))
            if !found.isEmpty { return found }
        }
        NSLog("Jarvis: the web search gave no results")
        return []
    }
    static func parse(_ html: String) -> [Result] {
        html.components(separatedBy: "result__body").dropFirst().compactMap { b in
            guard let a = first(#"class="result__a"[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#, in: b), !a[1].contains("duckduckgo.com/y.js") else { return nil }   // Adverts.
            var link = decode(a[1])
            if link.contains("uddg="), let u = URLComponents(string: link.hasPrefix("//") ? "https:" + link : link)?.queryItems?.first(where: { $0.name == "uddg" })?.value { link = u }
            guard let u = URL(string: link), u.scheme == "https" || u.scheme == "http", u.host?.contains(".") == true else { return nil }
            return Result(title: plain(a[2]), url: u, snippet: plain(first(#"class="result__snippet"[^>]*>(.*?)</a>"#, in: b)?[1] ?? ""))
        }
    }

    /// The parts of a page that talk about the question.
    private static func read(_ u: URL, about q: Set<String>) async -> (text: String, headings: String) {
        // Videos and social pages have no text worth reading.
        guard u.host?.range(of: #"(youtube|facebook|instagram|tiktok|pinterest|x|twitter|reddit|quora)\.com$"#, options: .regularExpression) == nil,
              let (d, r) = try? await session.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200, r.mimeType?.contains("html") == true, d.count < 4_000_000 else { return ("", "") }
        var h = String(decoding: d, as: UTF8.self)
        for t in ["script", "style", "noscript", "svg", "nav", "footer", "form", "aside", "header", "button"] { h = h.replacingOccurrences(of: "(?is)<\(t)\\b.*?</\(t)>", with: " ", options: .regularExpression) }
        // "The best phones" pages name each one in a heading.
        let re = try! NSRegularExpression(pattern: #"(?is)<h[2-4]\b[^>]*>(.{2,300}?)</h[2-4]>"#)
        let heads = re.matches(in: h, range: NSRange(h.startIndex..., in: h)).prefix(40).compactMap { Range($0.range(at: 1), in: h).map { plain(String(h[$0])) } }.filter { (3...70).contains($0.count) }
        h = h.replacingOccurrences(of: #"(?i)</?(p|div|li|tr|h[1-6]|br|table|section|article|ul|ol)\b[^>]*>"#, with: "\n", options: .regularExpression)
        let lines = plain(h, keepLines: true).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count > 25 }
        // The best lines, put back in the order they appear.
        let scored = lines.enumerated().map { i, l -> (Int, Double) in
            let w = words(l)
            return (i, Double(q.intersection(w).count) / Double(max(1, q.count)) + (i < 6 ? 0.15 : 0) + (l.count > 60 ? 0.1 : 0) + (l.contains(where: \.isNumber) ? 0.05 : 0))
        }.sorted { $0.1 > $1.1 }
        var keep: [Int] = [], size = 0
        for (i, s) in scored where s > 0.2 && size < 1300 { keep.append(i); size += min(lines[i].count, 420) }
        return (keep.sorted().map { String(lines[$0].prefix(420)) }.joined(separator: " "), String(heads.joined(separator: "; ").prefix(700)))
    }

    /// Searches, reads the first few pages at the same time, and returns what was found.
    static func gather(_ q: String) async -> [Result] {
        let found = Array(await search(q).prefix(5)), about = words(q)
        var texts = [Int: (text: String, headings: String)]()
        await withTaskGroup(of: (Int, (text: String, headings: String)).self) { g in
            for (i, r) in found.prefix(4).enumerated() { g.addTask { (i, await read(r.url, about: about)) } }
            for await (i, t) in g { texts[i] = t }
        }
        return found.enumerated().map { i, r in var x = r; x.text = texts[i]?.text ?? ""; x.headings = texts[i]?.headings ?? ""; return x }
    }

    static func words(_ s: String) -> Set<String> {
        let dull: Set<String> = ["the", "what", "who", "when", "where", "which", "how", "why", "are", "was", "were", "for", "and", "does", "did", "can", "you", "tell", "about", "with", "from", "that", "this", "have", "has", "much", "many", "search", "google", "find", "please"]
        return Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 || $0.allSatisfy(\.isNumber) }).subtracting(dull)
    }
    private static func first(_ p: String, in s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: p, options: [.dotMatchesLineSeparators]), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
    }
    static func plain(_ s: String, keepLines: Bool = false) -> String {
        decode(s.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)).replacingOccurrences(of: keepLines ? "[ \\t\u{a0}]+" : "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func decode(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var t = s
        for (a, b) in ["&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&nbsp;": " ", "&rsquo;": "'", "&lsquo;": "'", "&ldquo;": "\"", "&rdquo;": "\"", "&ndash;": "-", "&mdash;": " - ", "&hellip;": "..."] { t = t.replacingOccurrences(of: a, with: b) }
        let re = try! NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]{1,6});")
        for m in re.matches(in: t, range: NSRange(t.startIndex..., in: t)).reversed() {
            let hex = m.range(at: 1).length > 0
            if let r = Range(m.range, in: t), let n = Range(m.range(at: 2), in: t), let v = UInt32(t[n], radix: hex ? 16 : 10), let u = UnicodeScalar(v) { t.replaceSubrange(r, with: String(Character(u))) }
        }
        return t.replacingOccurrences(of: "&amp;", with: "&")
    }
    static func isAdvert(_ s: String) -> Bool { s.range(of: #"(?i)^the \d+ best\b|\b(?:see|read|browse|compare) [\d,]+\b.*\breviews?\b|\bsearch by\b|\bread (?:\w+['’]? )?reviews\b|\bview (?:deals|menus)\b|\bcompare (?:today's )?prices\b|\b(?:check out|we've (?:compiled|got you covered)|our (?:updated|favou?rites))\b"#, options: .regularExpression) != nil }
    /// Figures in an answer must come from the pages. The small model sometimes changes them.
    static func figuresMatch(_ answer: String, _ source: String) -> Bool {
        func n(_ s: String) -> Set<String> {
            let t = s.replacingOccurrences(of: #"(?<=\d),(?=\d)"#, with: "", options: .regularExpression), re = try! NSRegularExpression(pattern: #"\d+(?:\.\d+)?"#)
            return Set(re.matches(in: t, range: NSRange(t.startIndex..., in: t)).map { String(t[Range($0.range, in: t)!]) })
        }
        return n(answer).subtracting(n(source)).isEmpty
    }
}

extension Brain {
    /// "The best phones": three to five names, each of which really is on the page.
    private func names(_ question: String, _ results: [Web.Result]) async -> (text: String, site: String)? {
        guard let g = try? GenerationSchema(root: DynamicGenerationSchema(name: "Names", properties: [.init(name: "names", description: "exact names of particular things that answer the question, never a page title or a kind of thing",
            schema: DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: String.self), minimumElements: 0, maximumElements: 5))]), dependencies: []) else { return nil }
        // One page at a time, so the names belong together and to the page given as the source.
        for r in results.prefix(4) where r.text.count + r.headings.count > 200 {
            let source = "\(r.title). \(r.snippet)\nHeadings: \(r.headings)\n\(r.text)"
            guard let c = try? await LanguageModelSession(instructions: "Pick the particular things a web page names in answer to a question, such as models, places or shops. Copy the names exactly from the page.")
                .respond(to: "Page:\n\(source.prefix(3600))\n\nQuestion: \(question)", schema: g, options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 160)).content,
                  let all = try? c.value([String].self, forProperty: "names") else { continue }
            var seen = Set<String>()
            let good = all.map { $0.replacingOccurrences(of: #"^\s*(?:#?\d+[.):]\s*)|[\s:;,.]+$"#, with: "", options: .regularExpression) }.filter { n in
                (3...48).contains(n.count) && (n.first!.isUppercase || n.first!.isNumber) && source.localizedCaseInsensitiveContains(n) && n.range(of: #"(?i)\b(best|top|cheapest|review|guide|list|under|price|faqs?|conclusion|laptops|phones|cars|places|packages|tours|contact|comments?)\b"#, options: .regularExpression) == nil && seen.insert(n.lowercased()).inserted }
            if good.count >= 3 { return ("\(r.site) lists \(good.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))).", r.site) }
        }
        return nil
    }

    /// Answers a question from web pages. What the pages say only ever shapes the spoken answer, never an action.
    func answer(_ question: String, from results: [Web.Result]) async -> (text: String, site: String)? {
        if question.range(of: #"(?i)\b(?:best|top|cheap\w*|good|popular|famous|recommended)\b.*\b\p{L}{3,}s\b|\bname (?:a few|some|three|five)\b|\bplaces to\b"#, options: .regularExpression) != nil, let l = await names(question, results) { return l }
        let list = results.prefix(5).filter { !$0.snippet.isEmpty || !$0.text.isEmpty }
        guard !list.isEmpty else { return nil }
        // The model holds only so much: try with the pages' text first, then with less.
        for room in [1150, 420] {
            let source = list.enumerated().map { "[\($0 + 1)] \($1.title). \($1.snippet) \($1.text.prefix($0 < 4 ? room : 0))" }.joined(separator: "\n\n")
            let s = LanguageModelSession(instructions: """
            You answer a spoken question using web results. Today is \(Date().formatted(date: .long, time: .omitted)). Give the answer itself first, in one to three full, plain spoken sentences. \
            If they ask for the best, top or cheapest things or for places to go, name three to five of them. Use only what the results say, keep names and figures exactly as written, and prefer the newest. For "last" or "latest", work out from today's date which one that is. \
            Never mention results, websites or links, and never tell the person to look something up. If the results don't answer the question, set found to false.
            """)
            guard let g = try? GenerationSchema(root: DynamicGenerationSchema(name: "Answer", properties: [
                .init(name: "found", schema: DynamicGenerationSchema(type: Bool.self)), .init(name: "answer", description: "spoken answer", schema: DynamicGenerationSchema(type: String.self)),
                .init(name: "result", description: "number of the result it came from", schema: DynamicGenerationSchema(type: Int.self))]), dependencies: []) else { return nil }
            for t in [GenerationOptions(sampling: .greedy, maximumResponseTokens: 260), GenerationOptions(temperature: 0.6, maximumResponseTokens: 260)] {
                do {
                    let c = try await s.respond(to: "Results:\n\(source)\n\nQuestion: \(question)", schema: g, options: t).content
                    guard try c.value(Bool.self, forProperty: "found") else { break }
                    let a = Self.spoken(try c.value(String.self, forProperty: "answer"), sentences: 4), i = (try? c.value(Int.self, forProperty: "result")) ?? 1
                    // A page's headline isn't an answer.
                    if a.hasSuffix("...") || a.hasSuffix("\u{2026}") || a.count > 20 && list.contains(where: { $0.title.localizedCaseInsensitiveContains(a.trimmingCharacters(in: .punctuationCharacters)) && Double(a.count) > 0.7 * Double($0.title.count) }) || a.range(of: #" [-|] [A-Z][\w. ]+$"#, options: .regularExpression) != nil { continue }
                    // Nor is a page advertising itself.
                    if Web.isAdvert(a) || list.contains(where: { $0.title.count > 25 && a.contains($0.title) }) { continue }
                    guard a.count > 1, Web.figuresMatch(a, source + " " + question), Self.backed(a, question, source) else { continue }
                    return (a, list[min(max(i, 1), list.count) - 1].site)
                } catch { break }
            }
        }
        return nil
    }
}
