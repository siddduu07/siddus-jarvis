import AppKit
import ImageIO
import UniformTypeIdentifiers
import WebKit

/// The parts of a website that aren't just words: photos, forms, maps, videos, buttons and links.
extension Site {
    struct Photo: Codable { var file: String; var alt: String }
    struct Link: Codable { var name: String; var url: String }
    /// form: an email address or a form service's address. map: a place. video: a YouTube id. gallery: unused.
    struct Extra: Codable { var kind: String; var value: String; var fields: [String]? }
    var photos: [Photo] { (cover.map { [$0] } ?? []) + sections.flatMap { $0.photos ?? [] } }
}

@MainActor
enum Extras {
    private static func has(_ s: String, _ p: String) -> Bool { s.range(of: "\\b(?:\(p))\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    static let words = "photos?|pictures?|images?|pics?|galler(?:y|ies)|forms?|maps?|videos?|buttons?|logo|instagram|facebook|tik ?tok|twitter|linked ?in|whats ?app|git ?hub|you ?tube|social (?:media|links?)"

    /// "contact form" -> form, "our photos" -> gallery.
    static func kind(_ t: String) -> String? {
        has(t, "forms?") ? "form" : has(t, "maps?") ? "map" : has(t, "videos?") ? "video" : has(t, "galler(?:y|ies)|photos|pictures|images|pics") ? "gallery" : nil
    }
    static func isEmpty(_ s: Site.Section) -> Bool {
        guard let x = s.extra else { return s.intro == Builder.missing }
        return x.kind == "gallery" ? (s.photos ?? []).isEmpty : x.value.isEmpty
    }
    static func need(_ kind: String) -> String { ["form": "the email address for the form", "map": "the place for the map", "video": "the YouTube link", "gallery": "photos for the gallery"][kind] ?? kind }

    // MARK: Understanding details

    static let fields: [(name: String, words: String, type: String)] = [("Name", "names?", "text"), ("Email", "e-?mails?", "email"), ("Phone", "phone|mobile|telephone|(?:phone |contact )number", "tel"), ("Date", "dates?|day", "date"), ("Time", "time", "time"),
        ("Number of people", "guests?|people|persons|party size|seats", "number"), ("Address", "address|location", "text"), ("Subject", "subject|topic", "text"), ("Message", "messages?|comments?|notes?|questions?", "area")]
    static func spokenFields(_ said: String) -> [String] { fields.filter { has(said, $0.words) }.map(\.name) }
    static func form(_ said: String) -> (title: String, fields: [String]) {
        // Only what follows "with" or "asking for" lists the boxes: "a contact form with name and phone".
        let list = said.range(of: #"(?i)\b(?:with|asking|ask|that asks|for their|including|collect(?:s|ing)?)\b"#, options: .regularExpression).map { spokenFields(String(said[$0.upperBound...])) } ?? []
        for (w, t, f) in [("book(?:ing)?|reserv\\w+|appointments?", "Book with us", ["Name", "Phone", "Date", "Time", "Message"]), ("orders?|ordering", "Place an order", ["Name", "Phone", "Address", "Message"]), ("feedback|suggestions?", "Tell us what you think", ["Name", "Message"]),
                          ("sign ?up|regist\\w+|join", "Sign up", ["Name", "Email"]), ("quotes?|quotation", "Ask for a quote", ["Name", "Email", "Phone", "Message"])] where has(said, w) { return (t, list.isEmpty ? f : list) }
        return ("Send a message", list.isEmpty ? ["Name", "Email", "Message"] : list)
    }
    static func email(_ s: String) -> String? { s.range(of: #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, options: [.regularExpression, .caseInsensitive]).map { String(s[$0]) } }
    /// A web address, and only that: never javascript: or a file on this Mac.
    static func web(_ s: String) -> String? {
        guard let r = s.range(of: #"(?i)\b(?:https?://)?(?:[a-z0-9-]+\.)+[a-z]{2,}(?::\d+)?(?:/[^\s"'<>]*)?"#, options: .regularExpression), email(s) == nil else { return nil }
        let t = String(s[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".,!?"))
        let u = t.lowercased().hasPrefix("http") ? t : "https://" + t
        return URL(string: u)?.host == nil ? nil : u
    }
    static func video(_ s: String) -> String? {
        s.range(of: #"(?:youtu\.be/|youtube(?:-nocookie)?\.com/(?:watch\?(?:\S*&)?v=|embed/|shorts/|live/))[\w-]{11}"#, options: .regularExpression).map { String(s[$0].suffix(11)) }
    }
    static func phone(_ s: String) -> String? { s.range(of: #"\+?\d[\d ()-]{6,}\d"#, options: .regularExpression).map { s[$0].filter { $0.isNumber || $0 == "+" } } }
    /// "my instagram is siddu 07" -> Instagram, https://www.instagram.com/siddu07
    static func social(_ s: String) -> (link: Site.Link?, name: String)? {
        for (w, n, base) in [("instagram|insta", "Instagram", "https://www.instagram.com/"), ("facebook", "Facebook", "https://www.facebook.com/"), ("tik ?tok", "TikTok", "https://www.tiktok.com/@"), ("twitter", "X", "https://x.com/"),
                             ("linked ?in", "LinkedIn", "https://www.linkedin.com/in/"), ("git ?hub", "GitHub", "https://github.com/"), ("whats ?app", "WhatsApp", "https://wa.me/"), ("you ?tube channel", "YouTube", "https://www.youtube.com/@")] where has(s, w) {
            // "bluecup.pokhara" is a name, not a web page, unless it's on that service.
            if let u = web(s), let host = URL(string: u)?.host, let home = URL(string: base)?.host?.replacingOccurrences(of: "www.", with: ""), host == home || host.hasSuffix("." + home) || (n == "X" && host.hasSuffix("twitter.com")) { return (.init(name: n, url: u), n) }
            if n == "WhatsApp" { return (phone(s).map { .init(name: n, url: base + $0.filter(\.isNumber)) }, n) }
            guard let r = s.range(of: "(?i)\\b(?:\(w))\\b", options: .regularExpression) else { continue }
            let after = String(s[r.upperBound...]).replacingOccurrences(of: #"(?i)\b(?:links?|page|account|profile|handle|username|name|is|called|at|it's|to|the|my|our|website|site|please|with|and|in|on|of|footer|bottom|top)\b"#, with: " ", options: .regularExpression)
            let h = after.filter { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
            return (h.count > 1 ? .init(name: n, url: base + h) : nil, n)
        }
        return nil
    }

    // MARK: Photos

    static func folder(_ slug: String) -> URL { Sites.folder.appendingPathComponent("\(slug)/images") }
    /// Copies a photo into the site: smaller, and without the hidden details a camera adds, such as where it was taken.
    static func copy(_ from: URL, to slug: String) -> String? {
        guard let src = CGImageSourceCreateWithURL(from as CFURL, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1600] as CFDictionary) else { return nil }
        let clear = ![.none, .noneSkipFirst, .noneSkipLast].contains(img.alphaInfo) && from.pathExtension.lowercased() == "png"
        let name = "photo-\(UUID().uuidString.prefix(8).lowercased()).\(clear ? "png" : "jpg")", dir = folder(slug)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let out = CGImageDestinationCreateWithURL(dir.appendingPathComponent(name) as CFURL, (clear ? UTType.png : .jpeg).identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, img, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        return CGImageDestinationFinalize(out) ? name : nil
    }
    /// Removes copies the finished page doesn't use. The user's own photos are never touched.
    static func tidy(_ s: Site) {
        let used = Set(s.photos.map(\.file))
        for f in (try? FileManager.default.contentsOfDirectory(at: folder(s.slug), includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent.hasPrefix("photo-") && !used.contains(f.lastPathComponent) { try? FileManager.default.removeItem(at: f) }
    }
    static func choose(_ many: Bool) async -> [URL] {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]; p.allowsMultipleSelection = many; p.canChooseDirectories = false
        p.message = many ? "Choose the photos for your website" : "Choose a photo for your website"; p.prompt = "Add"
        p.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        NSApp.activate()
        return await withCheckedContinuation { c in p.begin { c.resume(returning: $0 == .OK ? p.urls : []) } }
    }

    // MARK: Drawing

    static func image(_ p: Site.Photo) -> String { "<img src=\"images/\(Sites.escape(p.file))\" alt=\"\(Sites.escape(p.alt))\" loading=\"lazy\">" }
    /// Turns "#Our menu" into the place that section has now. A button to a section that's gone is left out.
    static func resolve(_ b: Site.Link?, _ s: Site) -> Site.Link? {
        guard var b else { return nil }
        guard b.url.hasPrefix("#") else { return b }
        guard let i = s.sections.firstIndex(where: { "#" + $0.title == b.url }) else { return nil }
        b.url = "#part-\(i + 1)"; return b
    }
    static func html(_ s: Site.Section) -> String {
        let e = Sites.escape
        var out = ""
        if let p = s.photos, !p.isEmpty { out += p.count == 1 ? "<figure class=\"photo\">\(image(p[0]))</figure>" : "<div class=\"photos\">\(p.map(image).joined())</div>" }
        if let x = s.extra, isEmpty(s) { out += "<p class=\"gap\">\(e("Waiting for " + need(x.kind)))</p>" }
        else if let x = s.extra { switch x.kind {
        case "form":
            let boxes = (x.fields ?? []).map { f -> String in
                let t = fields.first { $0.name == f }?.type ?? "text", auto = ["Name": "name", "Email": "email", "Phone": "tel"][f].map { " autocomplete=\"\($0)\"" } ?? ""
                return "<label>\(e(f))" + (t == "area" ? "<textarea name=\"\(e(f))\" rows=\"5\" required></textarea>" : "<input name=\"\(e(f))\" type=\"\(t)\"\(t == "number" ? " min=\"1\"" : "")\(auto) required>") + "</label>"
            }.joined()
            let mail = x.value.contains("@") && !x.value.hasPrefix("http")
            out += "<form class=\"form\" method=\"post\" action=\"\(e((mail ? "mailto:" : "") + x.value))\(mail ? "?subject=Website%20message" : "")\"\(mail ? " enctype=\"text/plain\"" : "")>\(boxes)<button class=\"button\">Send</button></form>"
            if mail { out += "<p class=\"small\">This opens your email app, ready to send.</p>" }
        case "map":
            let q = x.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            out += "<iframe class=\"map\" title=\"Map of \(e(x.value))\" src=\"https://www.google.com/maps?q=\(q)&amp;output=embed\" loading=\"lazy\"></iframe><p class=\"small\"><a href=\"https://www.google.com/maps/search/?api=1&amp;query=\(q)\">Open \(e(x.value)) in Maps</a></p>"
        case "video":
            // Plays in the page once it's online. YouTube refuses to play inside a page opened from a disk, so there it opens YouTube.
            out += "<a class=\"video\" href=\"https://www.youtube.com/watch?v=\(x.value)\" aria-label=\"Play the video\" onclick=\"if(location.protocol.indexOf('http')!==0)return true;var f=document.createElement('iframe');f.className='video';f.src='https://www.youtube-nocookie.com/embed/\(x.value)?autoplay=1';f.title='Video';f.allow='autoplay; fullscreen; encrypted-media';f.allowFullscreen=true;f.referrerPolicy='strict-origin-when-cross-origin';this.replaceWith(f);return false\"><img src=\"https://i.ytimg.com/vi/\(x.value)/hqdefault.jpg\" alt=\"\"><span></span></a>"
        default: break
        } }
        if let b = s.button { out += "<p class=\"go\">\(button(b))</p>" }
        return out
    }
    static func button(_ b: Site.Link, plain: Bool = false) -> String { "<a class=\"button\(plain ? " plain" : "")\" href=\"\(Sites.escape(b.url))\">\(Sites.escape(b.name))</a>" }
    static let css = """
        img{max-width:100%;display:block}
        .photo{margin:2rem 0 0}.photo img{width:100%;max-height:34rem;object-fit:cover;border-radius:var(--r)}
        .photos{display:grid;grid-template-columns:repeat(auto-fill,minmax(min(100%,17rem),1fr));gap:1rem;margin-top:2rem}.photos img{width:100%;aspect-ratio:4/3;object-fit:cover;border-radius:var(--r)}
        header+.photo,header+.photos{margin-top:0}
        .cover{width:100%;aspect-ratio:5/4;object-fit:cover;border-radius:var(--r)}.center .cover,.big .cover{aspect-ratio:21/9}
        .form{display:grid;gap:1.1rem;max-width:36rem}.form label{display:grid;gap:.35rem;font-weight:600}
        .form input,.form textarea{font:inherit;color:var(--ink);background:var(--panel);border:1px solid var(--soft);border-radius:min(var(--r),12px);padding:.75rem .9rem;width:100%}
        .form input:focus-visible,.form textarea:focus-visible,.button:focus-visible,.video:focus-visible{outline:3px solid var(--main);outline-offset:2px}
        .form .button{border:0;font:inherit;font-weight:600;cursor:pointer;justify-self:start}
        .map{width:100%;height:26rem;border:0;border-radius:var(--r)}
        .video{position:relative;display:block;width:100%;max-width:54rem;aspect-ratio:16/9;border:0;border-radius:var(--r);overflow:hidden;background:#000}.video img{width:100%;height:100%;object-fit:cover}
        .video span{position:absolute;inset:0;margin:auto;width:4.6rem;height:4.6rem;border-radius:50%;background:var(--main)}.video span::after{content:"";position:absolute;left:1.8rem;top:1.35rem;border:solid transparent;border-width:.95rem 0 .95rem 1.5rem;border-left-color:var(--on)}
        .small{font-size:.95rem;color:var(--soft);margin:.9rem 0 0}.gap{border:2px dashed var(--line);border-radius:var(--r);padding:2.5rem 1.5rem;text-align:center;color:var(--soft);margin:0}
        .go{margin:2rem 0 0}.actions{display:flex;flex-wrap:wrap;gap:.8rem}.center .actions{justify-content:center}.button.plain{background:none;color:var(--main);box-shadow:inset 0 0 0 2px var(--main)}
        .social{display:flex;flex-wrap:wrap;gap:.4rem 1.6rem;margin:1.2rem 0 0;font-size:1.1rem}
        """
}

/// Lets the preview show a site's own photos, and nothing else on this Mac.
final class PhotoServer: NSObject, WKURLSchemeHandler {
    static let scheme = "jarvis-photo"
    func webView(_ w: WKWebView, start t: any WKURLSchemeTask) {
        guard let u = t.request.url, let slug = u.host, slug.range(of: "^[a-z0-9-]+$", options: .regularExpression) != nil,
              u.lastPathComponent.range(of: #"^photo-[a-z0-9]+\.(jpg|png)$"#, options: .regularExpression) != nil,
              let d = try? Data(contentsOf: Extras.folder(slug).appendingPathComponent(u.lastPathComponent)) else { t.didFailWithError(URLError(.fileDoesNotExist)); return }
        t.didReceive(URLResponse(url: u, mimeType: u.pathExtension == "png" ? "image/png" : "image/jpeg", expectedContentLength: d.count, textEncodingName: nil))
        t.didReceive(d); t.didFinish()
    }
    func webView(_ w: WKWebView, stop t: any WKURLSchemeTask) {}
}

// MARK: Adding and changing them by voice

extension Builder {
    private static func has(_ s: String, _ p: String) -> Bool { s.range(of: "\\b(?:\(p))\\b", options: [.regularExpression, .caseInsensitive]) != nil }

    /// Handles photos, forms, maps, videos, buttons and links. Nil when it's about something else.
    func extras(_ text: String) async -> String? {
        func has(_ p: String) -> Bool { Self.has(text, p) }
        guard has(Extras.words) else { return nil }
        let remove = has("remove|delete|get rid of|take (?:out|away|off|down)|don'?t (?:want|need|like)"), place = part(text)
        if remove { return drop(text, place) }
        let adding = has("add|insert|embed|put|include|attach|upload|place|use|give|need|want|show|like|make|create|set|have|change|replace|swap|with|new|my|our")
        guard adding else { return nil }

        // Changing the boxes of a form that's already there: "add a phone number to the form".
        if has("forms?"), let i = site.sections.firstIndex(where: { $0.extra?.kind == "form" }), !has("(?:a|an|another|new) (?:\\S+ ){0,2}form") {
            if let to = Extras.email(text) ?? Extras.web(text) { site.sections[i].extra?.value = to; return "The form now goes to \(to)." }
            let new = Extras.spokenFields(text).filter { !(site.sections[i].extra?.fields ?? []).contains($0) }
            guard !new.isEmpty else { return "I can add a name, email, phone, date, time, number of people, address, subject or message to the form. Which one?" }
            var f = site.sections[i].extra?.fields ?? []
            f.insert(contentsOf: new, at: f.last == "Message" ? f.count - 1 : f.count); site.sections[i].extra?.fields = f
            show(part: i); return "The form now asks for \(new.map { $0.lowercased() }.formatted(.list(type: .and))) too."
        }
        if has("buttons?") { return addButton(text, place) }
        if let s = Extras.social(text), !has("videos?|photos?|pictures?|images?") {
            guard let l = s.link else {
                waiting = { [weak self] a in self?.addSocial(Extras.social("\(s.name) \(a)")?.link) }
                return s.name == "WhatsApp" ? "What's your WhatsApp number, with the country code?" : "What's your \(s.name) name? Typing it below is safest."
            }
            return addSocial(l)
        }
        if has("social (?:media|links?)") { return "Which ones? Say, for example: add my Instagram, then your name on it." }
        if has("logo|photos?|pictures?|images?|pics?|galler(?:y|ies)") { return await addPhotos(text, place) }
        guard let kind = Extras.kind(text), site.sections.count < 14 else { return nil }
        return addExtra(kind, text)
    }

    /// Puts in a form, map, video or empty gallery, asking for the one thing it can't know.
    func addExtra(_ kind: String, _ text: String, ask: Bool = true) -> String {
        var s = Site.Section(title: "", intro: "", layout: "extra", items: [])
        var x = Site.Extra(kind: kind, value: "", fields: nil)
        switch kind {
        case "form":
            let f = Extras.form(text); s.title = f.title; x.fields = f.fields
            x.value = Extras.email(text) ?? Extras.web(text) ?? site.contact.first { $0.contains("@") } ?? ""
        case "map":
            s.title = "Find us"
            let p = text.range(of: #"(?i)\bmaps?\b(?: (?:section|here|please))*(?: (?:of|for|to|showing|that shows|at|with|in|near))+ (?:the |our |my )?(?!(?:website|site|page|shop|office|location|place)\b)(.+)$"#, options: .regularExpression).map { String(text[$0]) }
            x.value = p.map { $0.replacingOccurrences(of: #"(?i)^maps?(?: (?:section|here|please|of|for|to|showing|that shows|at|with|in|near|the|our|my))+ "#, with: "", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " .?!,")) } ?? ""
        case "video": s.title = "Watch"; x.value = Extras.video(copied(text)) ?? ""
        default: s.title = "Gallery"
        }
        s.extra = x
        site.sections.append(s)
        let i = site.sections.count - 1
        show(part: i)
        guard x.value.isEmpty, kind != "gallery" else { return kind == "form" ? "I've added the form. Its messages go to \(x.value)." + (x.value.contains("@") ? " Visitors can see that address." : "") : kind == "map" ? "I've added a map of \(x.value)." : "I've added the \(kind)." }
        guard ask else { return "" }
        waiting = { [weak self] a in self?.fill(kind, a) }
        return "I've made a place for the \(kind). " + ["form": "Which email address should the messages go to? Visitors will be able to see it. Or paste an address from a form service, such as Formspree.", "map": "Which place should it show?", "video": "Paste the YouTube link in the box below, or copy it and say, use the one I copied."][kind]!
    }

    /// Fills the first form, map or video still waiting for its detail.
    func fill(_ kind: String, _ text: String) -> String? {
        guard let i = site.sections.firstIndex(where: { $0.extra?.kind == kind && $0.extra?.value == "" }) else { return nil }
        let t = copied(text)
        let v: String? = switch kind {
        case "form": Extras.email(Self.spelled(t)) ?? Extras.web(t)
        case "video": Extras.video(t)
        default: { let p = t.replacingOccurrences(of: #"(?i)^\W*(?:(?:um|uh|it'?s|it is|we'?re|we are|in|at|near|show|the map of|use|put) )+"#, with: "", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " .?!,")); return p.isEmpty || p.split(separator: " ").count > 9 || Self.has(p, "undo|never ?mind|cancel|skip|done|make|change|remove|add") ? nil : p }()
        }
        guard let v else { return kind == "video" && Extras.web(t) != nil ? "That isn't a YouTube link. Copy it from the video's Share button." : nil }
        site.sections[i].extra?.value = v
        show(part: i)
        return kind == "map" ? "The map now shows \(v)." : kind == "video" ? "The video is in." : "Done. The form's messages go to \(v)."
    }
    private func copied(_ t: String) -> String { Self.has(t, "copied|clipboard|pasted?") ? t + " " + (NSPasteboard.general.string(forType: .string) ?? "") : t }

    private func addSocial(_ l: Site.Link?) -> String? {
        guard let l else { return nil }
        site.links = (site.links ?? []).filter { $0.name != l.name } + [l]
        show(part: nil, id: "contact")
        return "I've added \(l.name): \(l.url.replacingOccurrences(of: #"https://(www\.)?"#, with: "", options: .regularExpression)). If I misheard it, type it below."
    }

    /// Where a button leads: an email, a web page, a phone number, or a section here, kept by name because sections move.
    private func target(_ text: String, _ section: String) -> String? {
        if let m = Extras.email(text) { return "mailto:" + m }
        if let u = Extras.web(text) { return u }
        if let p = Extras.phone(text) { return "tel:" + p }
        return part(section).map { "#" + site.sections[$0].title }
    }

    private func addButton(_ text: String, _ place: Int?) -> String {
        var label = "", rest = text
        if let r = text.range(of: #"(?i)\b(?:says?|saying|called|named|labell?ed) (.+?)(?= (?:and|that|which|to|linking|going|goes|for|in|on|at) |$)"#, options: .regularExpression) {
            label = text[r].replacingOccurrences(of: #"(?i)^(?:says?|saying|called|named|labell?ed) "#, with: "", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " \"'.,!?"))
            rest = String(text[..<r.lowerBound]) + " " + String(text[r.upperBound...])
        }
        let goes = rest.range(of: #"(?i)\b(?:to|for|open(?:s|ing)?|links?)\b.*$"#, options: .regularExpression).map { String(rest[$0]) } ?? ""
        var to = target(rest, goes)
        if to == nil, Self.has(rest, "calls?|phone|ring"), let p = site.contact.first(where: { !$0.contains("@") }) { to = "tel:" + p.filter { !$0.isWhitespace } }
        if to == nil, Self.has(rest, "emails?"), let m = site.contact.first(where: { $0.contains("@") }) { to = "mailto:" + m }
        func put(_ url: String) -> String {
            let name = label.isEmpty ? (url.hasPrefix("tel") ? "Call us" : url.hasPrefix("mailto") ? "Email us" : url.hasPrefix("#") ? "See " + (part(goes).map { site.sections[$0].title } ?? "more") : "Visit") : label.prefix(1).uppercased() + label.dropFirst()
            let b = Site.Link(name: name, url: url)
            // "in the about section" says where it sits; "to the menu" says where it goes.
            if let i = place, Self.has(text, "(?:in|under|below|inside|on) (?:the |our |my )?") , url != "#" + site.sections[i].title { site.sections[i].button = b; show(part: i) }
            else { site.buttons = (site.buttons ?? []).filter { $0.name != name } + [b]; show(part: nil, id: "top") }
            return "I've added a button that says \(name)."
        }
        if let to { return put(to) }
        waiting = { [weak self] a in
            guard let self else { return nil }
            let s = self.copied(a)
            return self.target(s, s).map(put)
        }
        return "Where should the button go? Tell me a section of this page, a phone number, or a web address."
    }

    private func addPhotos(_ text: String, _ place: Int?) async -> String {
        let gallery = Self.has(text, "galler(?:y|ies)"), many = gallery || Self.has(text, "photos|pictures|images|pics|some")
        let top = Self.has(text, "top|cover|hero|header|main|background|banner|beginning|start|logo|first thing")
        let urls = await pickPhotos(many)
        guard active else { return "I've stopped building." }
        guard !urls.isEmpty else { return "No photo chosen, so I've left it as it was." }
        if site.slug.isEmpty { site.slug = Sites.freeSlug(site.name) }
        let named = place.flatMap { site.sections[$0].extra?.kind == "gallery" ? nil : $0 }
        let about = named.map { site.sections[$0].title } ?? site.name
        let new = urls.prefix(24).compactMap { u in Extras.copy(u, to: site.slug).map { Site.Photo(file: $0, alt: about) } }
        guard !new.isEmpty else { return "I couldn't read that picture." }
        let failed = urls.count - new.count, but = failed > 0 ? " \(failed) couldn't be used." : ""
        if !gallery, let i = named, !top { site.sections[i].photos = (Self.has(text, "replace|change|swap") ? [] : site.sections[i].photos ?? []) + new; show(part: i); return "I've put \(new.count == 1 ? "the photo" : "\(new.count) photos") in \(site.sections[i].title)." + but }
        if new.count == 1, !gallery, top || site.cover == nil { site.cover = new[0]; show(part: nil, id: "top"); return "Your photo is at the top." }
        let i = site.sections.firstIndex { $0.extra?.kind == "gallery" } ?? { _ = addExtra("gallery", text, ask: false); return site.sections.count - 1 }()
        site.sections[i].photos = (site.sections[i].photos ?? []) + new
        show(part: i)
        return "I've put \(new.count == 1 ? "the photo" : "\(new.count) photos") in the gallery." + but
    }

    private func drop(_ text: String, _ place: Int?) -> String? {
        func has(_ p: String) -> Bool { Self.has(text, p) }
        if has("buttons?") {
            if let i = place, site.sections[i].button != nil { site.sections[i].button = nil; return "I've removed that button." }
            if !(site.buttons ?? []).isEmpty { site.buttons = nil; return "I've removed the button." }
            if let i = site.sections.firstIndex(where: { $0.button != nil }) { site.sections[i].button = nil; return "I've removed that button." }
            return "There's no added button to remove."
        }
        if has("forms?"), let i = site.sections.firstIndex(where: { $0.extra?.kind == "form" }), has("from (?:the |my |our )?form") {
            let gone = Extras.spokenFields(text), left = (site.sections[i].extra?.fields ?? []).filter { !gone.contains($0) }
            guard !left.isEmpty, !gone.isEmpty else { return "Which box should go? It asks for \((site.sections[i].extra?.fields ?? []).joined(separator: ", "))." }
            site.sections[i].extra?.fields = left; show(part: i); return "Done. The form asks for \(left.map { $0.lowercased() }.formatted(.list(type: .and)))."
        }
        if has("social (?:media|links?)") { site.links = nil; return "I've removed the social links." }
        if let s = Extras.social(text), (site.links ?? []).contains(where: { $0.name == s.name }) { site.links?.removeAll { $0.name == s.name }; return "I've removed \(s.name)." }
        if has("photos?|pictures?|images?|pics?|logo"), !has("galler(?:y|ies)") {
            if let i = place, site.sections[i].extra == nil, !(site.sections[i].photos ?? []).isEmpty { site.sections[i].photos = nil; return "I've taken the photos out of \(site.sections[i].title)." }
            if site.cover != nil, !has("all|every") { site.cover = nil; return "I've removed the photo at the top." }
        }
        if let k = Extras.kind(text) ?? (has("photos?|pictures?|images?") ? "gallery" : nil), let i = site.sections.lastIndex(where: { $0.extra?.kind == k }) { site.sections.remove(at: i); return "I've removed the \(k)." }
        return has(Extras.words) && place == nil ? "There's nothing like that on the page." : nil
    }
}
