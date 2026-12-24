import AppKit
import Contacts
import EventKit
import FoundationModels
import UniformTypeIdentifiers

struct Outcome {
    var reply: String
    /// Set when the action must not happen until the user says yes.
    var confirm: (() async -> String)?
    /// Set after a question: tries the next thing said as its answer, or returns nil if it's something else.
    var follow: ((String) async -> Outcome?)?
    init(_ reply: String, confirm: (() async -> String)? = nil) { self.reply = reply; self.confirm = confirm }
    init(_ reply: String, follow: @escaping (String) async -> Outcome?) { self.reply = reply; self.follow = follow }
}

/// Everything Jarvis can do. It never runs made-up commands, and files only ever go to the Trash.
@MainActor
final class Actions {
    let brain: Brain
    let alarms = Alarms()
    /// Brings Jarvis's own window up.
    var onShow: () -> Void = {}
    let builder = Builder()
    let history = History()
    var undo: Deed.Undo?   // Set by an action that knows how to take itself back.
    let events = EKEventStore()
    var recent: Change.Item?
    var level: Levels.Kind?
    var levelWay = 0
    init(brain: Brain) { self.brain = brain }

    /// Use run, in History.swift, which also remembers what was done.
    func perform(_ s: Step, said: String) async -> Outcome {
        let arg = s.target.isEmpty ? s.text : s.target
        if ![.brightness, .volume, .adjust].contains(s.action) { level = nil }   // "It" now means something else.
        switch s.action {
        case .chat:
            if Brain.isAboutMaker(said) { return Outcome("I was made by my lord Siddhant Panthi.") }
            if said.range(of: "^\\W*(\(Brain.whoAreYou))\\W*$", options: [.regularExpression, .caseInsensitive]) != nil {
                return Outcome("I'm Jarvis, your assistant. I was made by my lord Siddhant Panthi.")
            }
            if let sum = Calc.answer(said) { return Outcome(sum) }
            if said.range(of: #"^\W*(please )?(delete|erase|wipe|format|remove|empty)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
                return Outcome("I only move files to the Trash, one at a time. Say: delete the file, then its name.")
            }
            return Outcome(await brain.chat(said))
        case .lookup: return await lookup(arg.isEmpty ? said : arg, question: said)
        case .web_search:
            return await webSearch(arg.isEmpty ? said : arg, said: said)
        case .open_website: return openWebsite(arg)
        case .open_app: return await openApp(arg)
        case .quit_app: return quitApp(arg)
        case .play_song:
            guard !arg.isEmpty else { return await media("play") }
            return open("https://www.youtube.com/results", query: ["search_query": arg], say: "Here's \(arg) on YouTube.")
        case .media: return await media(said.lowercased())
        case .volume: return await volume(said.lowercased())
        case .weather: return await weather(s.target)
        case .time: return await time(s.target)
        case .timer: return timer(s, said: said)
        case .reminder: return await addReminder(When.strip(said), said: said)
        case .list_reminders: return await listReminders()
        case .calendar_add: return await addEvent(When.strip(said), said: said)
        case .calendar_today: return await agenda(said: said)
        case .note:
            guard !arg.isEmpty else { return Outcome("What should the note say?") }
            let text = s.text.isEmpty ? s.target : s.text
            return await script("on run a\ntell application \"Notes\" to make new note with properties {body:item 1 of a}\nend run",
                                [text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")], ok: "Noted.")
        case .email: return await email(to: s.target, body: s.text)
        case .message: return await message(to: s.target, text: s.text)
        case .find_file: return await findFile(arg)
        case .screenshot: return await screenshot()
        case .dark_mode:
            let dark = !said.lowercased().contains("light") && said.range(of: #"\b(off|disable)\b"#, options: [.regularExpression, .caseInsensitive]) == nil
            return await script("tell application \"System Events\" to tell appearance preferences to set dark mode to \(dark)", ok: dark ? "Dark mode is on." : "Light mode is on.")
        case .battery: return await battery()
        case .lock:
            guard let no = needsTrust() else { return Outcome(Control.press("control command q") ? "Locking up." : "That didn't work.") }
            return no
        case .type_text:
            guard let no = needsTrust() else { await focusUserApp(); await Control.type(s.text); return Outcome("Typed.") }
            return no
        case .press_keys:
            guard let no = needsTrust() else { await focusUserApp(); return Outcome(Control.press(s.target) ? "Done." : "I don't know that key.") }
            return no
        case .click: return await click(s.target)
        case .window:
            if let no = needsTrust() { return no }
            guard let app = userApp else { return Outcome("I can't see a window.") }
            return Outcome(Control.window(s.target, pid: app.processIdentifier) ? "Done." : "I couldn't do that to this window.")
        case .open_folder: return openFolder(s.target)
        case .open_file: return await openFile(s.target)
        case .trash_file: return await trashFile(s.target)
        case .shortcut: return await runShortcut(s.target)
        case .brightness: return brightness(said)
        case .adjust:
            // "Set it to 8" is a level right after changing one, and a time otherwise.
            if level == nil, Change.matches(said), recent != nil { return await change(said) }
            return await adjust(said)
        case .alarm: return setAlarm(said)
        case .list_alarms:
            let list = alarms.all
            if said.range(of: #"(?i)\b(?:show|open|see|view|where|list)\b"#, options: .regularExpression) != nil { onShow() }
            return Outcome(list.isEmpty ? "You have no alarms or timers set." : "You have " + list.prefix(5).map { ($0.isTimer ? "a timer for " : "an alarm ") + $0.spoken }.joined(separator: ", ") + ".")
        case .cancel_alarm: return cancelAlarm(said.lowercased())
        case .complete_reminder: return await completeReminder(s.target)
        case .settings_page:
            guard let u = Settings.page(s.target), NSWorkspace.shared.open(u) else { return Outcome("I couldn't open that settings page.") }
            return Outcome("Opening \(s.target) settings.")
        case .night_shift: return Outcome(Settings.nightShift(s.target == "on") ? "Night Shift is \(s.target)." : "I couldn't change Night Shift.")
        case .bluetooth:
            if s.target == "on" { return Outcome(await Settings.bluetooth(true) ? "Bluetooth is on." : "I couldn't turn Bluetooth on.") }
            return Outcome("That disconnects any wireless keyboard, mouse or headphones. Shall I turn Bluetooth off?") { await Settings.bluetooth(false) ? "Bluetooth is off." : "I couldn't turn Bluetooth off." }
        case .wifi:
            let ports = await Shell.run("/usr/sbin/networksetup", ["-listallhardwareports"]).out
            guard let r = ports.range(of: #"Wi-Fi\nDevice: \w+"#, options: .regularExpression) else { return Outcome("I can't find Wi-Fi on this Mac.") }
            let device = String(ports[r].split(separator: " ").last!)
            let ok = await Shell.run("/usr/sbin/networksetup", ["-setairportpower", device, s.target]).code == 0
            return Outcome(ok ? "Wi-Fi is \(s.target)." : "I couldn't change the Wi-Fi.")
        case .change_time: return await change(said)
        case .history: return await recall(said)
        case .nepal:
            if let a = await Nepal.answer(said) { return Outcome(a) }
            return await lookup(said, question: said)
        case .make_site: return builder.start(said)
        case .edit_site: return await editSite(said)
        case .open_site:
            guard let s = Sites.current(said) else { return Outcome("I haven't made a website yet.") }
            return Outcome(NSWorkspace.shared.open(Sites.page(s.slug)) ? "Here's \(s.name)." : "I couldn't open it.")
        case .publish_site: return publishSite(said)
        case .unpublish_site:
            guard let s = Sites.current(said) else { return Outcome("I haven't made a website yet.") }
            guard GitHub.connected else { return Outcome("GitHub isn't connected yet.") }
            return Outcome("Shall I take \(s.name) off GitHub? Your copy on this Mac stays.") { await GitHub.unpublish(s) }
        case .sleep: return Outcome("Shall I put the Mac to sleep?") { await self.power("sleep", "Good night.") }
        case .restart: return Outcome("Restarting will close your apps. Shall I go ahead?") { await self.power("restart", "Restarting now.") }
        case .shutdown: return Outcome("Shutting down will close your apps. Shall I go ahead?") { await self.power("shut down", "Goodbye.") }
        }
    }

    // MARK: Websites

    private func editSite(_ said: String) async -> Outcome {
        guard let s = Sites.current(said) else { return Outcome("I haven't made a website yet. Say make a website, and we'll build one together.") }
        builder.resume(s)
        if let done = await builder.hear(said), said.range(of: #"^\W*(?:(?:please|can you|could you) )*(?:change|edit|open) (?:my|the|this) (?:\S+ ){0,3}?(?:web ?site|site|web ?page|page)\W*$"#, options: [.regularExpression, .caseInsensitive]) == nil { return done }
        return Outcome("\(s.name) is on your screen. What would you like to change?")
    }
    private func publishSite(_ said: String) -> Outcome {
        guard let s = Sites.current(said) else { return Outcome("I haven't made a website yet. Tell me what it should be about.") }
        guard GitHub.connected else { return Outcome("GitHub isn't connected yet, so \(s.name) is only on this Mac.") }
        return Outcome("Shall I put \(s.name) on your GitHub, where anyone can see it?") { await GitHub.publish(s) }
    }

    // MARK: Apps, web and files

    private func open(_ base: String, query: [String: String], say: String) -> Outcome {
        var c = URLComponents(string: base)!
        c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return Outcome(NSWorkspace.shared.open(c.url!) ? say : "I couldn't open your browser.")
    }

    private func openWebsite(_ site: String) -> Outcome {
        var s = site.lowercased().replacingOccurrences(of: " dot ", with: ".").replacingOccurrences(of: " ", with: "")
        guard !s.isEmpty else { return Outcome("Which website?") }
        if !s.contains(".") { s += ".com" }
        if !s.hasPrefix("http://"), !s.hasPrefix("https://") { s = "https://" + s }
        guard let u = URL(string: s), u.host != nil, NSWorkspace.shared.open(u) else { return Outcome("I couldn't open \(site).") }
        return Outcome("Opening \(u.host!.replacingOccurrences(of: "www.", with: "")).")
    }

    private static let nicknames = ["control panel": "system settings", "chrome": "google chrome", "vs code": "visual studio code", "vscode": "visual studio code", "settings": "system settings",
                                    "system preferences": "system settings", "word": "microsoft word", "excel": "microsoft excel", "powerpoint": "microsoft powerpoint", "facetime": "facetime"]

    static func findApp(_ name: String) -> URL? {
        var want = name.lowercased().replacingOccurrences(of: #"^the | app$"#, with: "", options: .regularExpression)
        want = nicknames[want] ?? want
        guard !want.isEmpty else { return nil }
        if ["browser", "web browser", "internet"].contains(want) { return NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) }
        let named = installedApps().map { ($0.deletingPathExtension().lastPathComponent.lowercased(), $0) }
        return (named.first { $0.0 == want } ?? named.first { $0.0.hasPrefix(want) }
            ?? named.first { want.count > 3 && $0.0.contains(want) }
            ?? named.first { $0.0.replacingOccurrences(of: " ", with: "") == want.replacingOccurrences(of: " ", with: "") })?.1
    }

    nonisolated static func installedApps() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var apps = [URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications/Safari.app")]
        for dir in ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", home + "/Applications"] {
            let items = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil)) ?? []
            apps += items.filter { $0.pathExtension == "app" }
        }
        return apps
    }

    private func openApp(_ name: String) async -> Outcome {
        guard !name.isEmpty else { return Outcome("Which app?") }
        guard let url = Self.findApp(name) else {
            return name.contains(".") ? openWebsite(name) : Outcome("I can't find an app called \(name).")
        }
        do { _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init()) } catch { return Outcome("\(name) wouldn't open.") }
        return Outcome("Opening \(url.deletingPathExtension().lastPathComponent).")
    }

    private func quitApp(_ name: String) -> Outcome {
        guard let url = Self.findApp(name),
              let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.lastPathComponent == url.lastPathComponent }) else {
            return Outcome("\(name.isEmpty ? "That app" : name) isn't running.")
        }
        // A polite quit: the app still asks about unsaved work.
        return Outcome(app.terminate() ? "Closing \(app.localizedName ?? name)." : "\(name) wouldn't close.")
    }

    /// Files in the home folder whose names contain every word, closest name first.
    private func files(_ words: String) async -> [URL] {
        let parts = words.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            .filter { !["the", "my", "file", "document", "a", "called"].contains($0.lowercased()) }
        guard !parts.isEmpty else { return [] }
        let q = parts.map { "kMDItemFSName == \"*\($0)*\"cd" }.joined(separator: " && ")
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let r = await Shell.run("/usr/bin/mdfind", ["-onlyin", home, q])
        return r.out.split(separator: "\n").map(String.init)
            .filter { !$0.dropFirst(home.count).hasPrefix("/Library/") && !$0.contains("/node_modules/") && !$0.contains("/.") && FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }.sorted { $0.lastPathComponent.count < $1.lastPathComponent.count }
    }
    private func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    private func findFile(_ words: String) async -> Outcome {
        guard !words.isEmpty else { return Outcome("What's the file called?") }
        let hits = await files(words)
        guard let best = hits.first else { return Outcome("I couldn't find a file called \(words).") }
        NSWorkspace.shared.activateFileViewerSelecting([best])
        return Outcome(hits.count == 1 ? "Found \(best.lastPathComponent). It's in Finder." : "I found \(hits.count) matches. The closest is \(best.lastPathComponent), shown in Finder.")
    }

    private func openFile(_ words: String) async -> Outcome {
        guard let best = await files(words).first else { return Outcome("I couldn't find a file called \(words).") }
        // Anything that could run as a program is only shown, not opened.
        let type = (try? best.resourceValues(forKeys: [.contentTypeKey]))?.contentType
        let safe: [UTType] = [.pdf, .image, .audiovisualContent, .plainText, .rtf, .spreadsheet, .presentation, .folder] + ["docx", "doc", "pages", "numbers", "key"].compactMap { UTType(filenameExtension: $0) }
        let runs: [UTType] = [.executable, .script, .sourceCode, .html, .application]
        guard let type, safe.contains(where: type.conforms), !runs.contains(where: type.conforms), !FileManager.default.isExecutableFile(atPath: best.path) || type.conforms(to: .folder) else {
            NSWorkspace.shared.activateFileViewerSelecting([best])
            return Outcome("I found \(best.lastPathComponent) and it's shown in Finder.")
        }
        return Outcome(NSWorkspace.shared.open(best) ? "Opening \(best.lastPathComponent)." : "\(best.lastPathComponent) wouldn't open.")
    }

    private func trashFile(_ words: String) async -> Outcome {
        let hits = await files(words)
        let exact = hits.filter { plain($0.deletingPathExtension().lastPathComponent) == plain(words) || plain($0.lastPathComponent) == plain(words) }
        let pick = exact.count == 1 ? exact[0] : hits.count == 1 ? hits[0] : nil
        guard let file = pick else {
            return Outcome(hits.isEmpty ? "I couldn't find a file called \(words)." : "I found \(hits.count) files like that, such as \(hits.prefix(3).map(\.lastPathComponent).joined(separator: ", ")). Say the exact name.")
        }
        return Outcome("Move \(file.lastPathComponent), from \(file.deletingLastPathComponent().lastPathComponent), to the Trash?") {
            do { var to: NSURL?; try FileManager.default.trashItem(at: file, resultingItemURL: &to); if let p = to?.path { self.undo = .file(from: file.path, trash: p) }; return "It's in the Trash, so you can still get it back." }
            catch { return "I couldn't move that file." }
        }
    }

    private func openFolder(_ name: String) -> Outcome {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let url = name == "home" ? home : name == "applications" ? URL(fileURLWithPath: "/Applications") : home.appendingPathComponent(name.capitalized)
        return Outcome(NSWorkspace.shared.open(url) ? "Opening \(name)." : "I couldn't open that folder.")
    }

    private func runShortcut(_ name: String) async -> Outcome {
        let all = await Shell.run("/usr/bin/shortcuts", ["list"]).out.split(separator: "\n").map(String.init)
        guard let match = all.first(where: { plain($0) == plain(name) }) else {
            return Outcome(all.isEmpty ? "You don't have any shortcuts yet." : "You don't have a shortcut called \(name).")
        }
        return Outcome(await Shell.run("/usr/bin/shortcuts", ["run", match]).code == 0 ? "\(match) is done." : "\(match) didn't finish properly.")
    }

    // MARK: Hands-on control

    /// The app the user was last in, not Jarvis itself.
    private var lastApp: NSRunningApplication?
    private var userApp: NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication
        return front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? lastApp : front
    }
    func watchApps() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier { MainActor.assumeIsolated { self?.lastApp = app } }
        }
    }
    private func focusUserApp() async {
        guard let app = userApp, !app.isActive else { return }
        app.activate()
        try? await Task.sleep(for: .milliseconds(400))
    }
    /// Nil when access is on; otherwise asks for it and explains.
    private func needsTrust() -> Outcome? {
        if Control.trusted { return nil }
        Control.askForTrust()
        return Outcome("I need permission to control your apps. Turn on Siddu's Jarvis in System Settings, Privacy and Security, Accessibility.")
    }

    private func click(_ label: String) async -> Outcome {
        if let no = needsTrust() { return no }
        guard let app = userApp else { return Outcome("I can't see an app to click in.") }
        guard let f = await Control.find(label, pid: app.processIdentifier) else { return Outcome("I can't find \(label) in \(app.localizedName ?? "this app").") }
        if Control.isRisky(f.label) || Control.isRisky(label) {
            return Outcome("Click \(f.label) in \(app.localizedName ?? "this app")?") { Control.activate(f) ? "Clicked." : "That button is no longer there." }
        }
        return Outcome(Control.activate(f) ? "Clicked \(f.label)." : "\(f.label) wouldn't click.")
    }

    // MARK: Mac controls

    private func media(_ cmd: String) async -> Outcome {
        let running = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        let app = running.contains("com.spotify.client") ? "Spotify" : "Music"
        if app == "Music", !running.contains("com.apple.Music"), !cmd.contains("play") { return Outcome("Neither Music nor Spotify is running.") }
        let verb = cmd.contains("next") || cmd.contains("skip") ? "next track" : cmd.contains("prev") || cmd.contains("back") ? "previous track" : cmd.contains("pause") || cmd.contains("stop") ? "pause" : "play"
        return await script("tell application \"\(app)\" to \(verb)", ok: ["play": "Playing.", "pause": "Paused.", "next track": "Next one.", "previous track": "Going back."][verb]!)
    }

    func volume(_ t: String) async -> Outcome {
        level = .volume
        if t.contains("unmute") { return await script("set volume output muted false", ok: "Sound is back on.") }
        if t.contains("mute") { return await script("set volume output muted true", ok: "Muted.") }
        let now = Int(await Shell.run("/usr/bin/osascript", ["-e", "output volume of (get volume settings)"]).out.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 50
        guard let new = Levels.target(t, now: now, last: levelWay) else { return Outcome("What level, from 0 to 100?", follow: { [self] in $0.contains(where: \.isNumber) && $0.count < 20 ? await volume("volume to " + $0.lowercased()) : nil }) }
        noteLevel(.volume, from: now, to: new)
        if new == now, new >= 100 || new <= 0 { return Outcome(new <= 0 ? "The volume is already at zero." : "The volume is already at its highest.") }
        return await script("set volume output volume \(new) without output muted", ok: "Volume at \(new).")
    }

    private func screenshot() async -> Outcome {
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            return Outcome("I need permission first. Turn on Jarvis in System Settings, Privacy and Security, Screen Recording, then reopen me.")
        }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let path = FileManager.default.homeDirectoryForCurrentUser.path + "/Desktop/Jarvis \(f.string(from: Date())).png"
        let showing = Popup.shared.hideNow()
        let r = await Shell.run("/usr/sbin/screencapture", ["-x", path])
        if showing { Popup.shared.set(true) }
        return Outcome(r.code == 0 && FileManager.default.fileExists(atPath: path) ? "Done. It's on your desktop." : "The screenshot didn't work.")
    }

    private func battery() async -> Outcome {
        let o = await Shell.run("/usr/bin/pmset", ["-g", "batt"]).out
        guard let r = o.range(of: #"\d+%"#, options: .regularExpression) else { return Outcome("This Mac doesn't have a battery.") }
        return Outcome("The battery is at \(o[r])\(o.contains("AC Power") ? ", and plugged in" : "").")
    }

    private func power(_ verb: String, _ ok: String) async -> String {
        await script("tell application \"System Events\" to \(verb)", ok: ok).reply
    }

    private func script(_ source: String, _ args: [String] = [], ok: String, failed: String? = nil) async -> Outcome {
        let r = await Shell.run("/usr/bin/osascript", ["-e", source] + args)
        if r.code == 0 { return Outcome(ok) }
        if r.err.contains("-1743") { return Outcome("I'm not allowed to control that app yet. Turn it on in System Settings, Privacy and Security, Automation.") }
        return Outcome(failed ?? "That didn't work.")
    }

    // MARK: Information

    private func getJSON(_ base: String, _ q: [String: String]) async -> [String: Any]? {
        var c = URLComponents(string: base)!
        c.queryItems = q.map { URLQueryItem(name: $0.key, value: $0.value) }
        var r = URLRequest(url: c.url!, timeoutInterval: 10)
        r.setValue("DesktopVoiceAssistant/1.0", forHTTPHeaderField: "User-Agent")
        guard let (d, _) = try? await URLSession.shared.data(for: r) else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    private func lookup(_ topic: String, question: String) async -> Outcome {
        // Someone asking what they should do wants advice, not a line from an encyclopedia.
        if question.range(of: #"(?i)\b(what (?:should|can|do) i|should i|(?:best|good|easiest|fastest) ways? to|how (?:do|can|should) i|i have an? |i am |i'm |my \p{L}+ (?:hurts?|is|are)|recommend|suggest|advice|recipe)\b"#, options: .regularExpression) != nil,
           question.range(of: #"(?i)\b(price|cost|buy|news|latest|today|score|near me|tickets?)\b"#, options: .regularExpression) == nil { return Outcome(await brain.chat(question)) }
        return Outcome(await research(topic, question))
    }

    /// Reads out an answer. The browser only opens when asked for: "show me the results for...".
    private var lastSearch = ""
    private func webSearch(_ words: String, said: String) async -> Outcome {
        if said.range(of: #"(?i)\b(?:(?:in|on) (?:the |my |a )?(?:browser|chrome|safari|new tab)|(?:show|open)(?: me)? (?:the |all )?(?:search )?results?|open google)\b"#, options: .regularExpression) != nil {
            // "Show me the results" on its own means the last thing looked up.
            let bare = words.range(of: #"(?i)^\W*(?:please )?(?:show|open)(?: me)? (?:the |all )?(?:search )?results?(?: please)?\W*$"#, options: .regularExpression) != nil
            let about = bare ? lastSearch : words
            guard !about.isEmpty else { return Outcome("Results for what?") }
            return open("https://www.google.com/search", query: ["q": about], say: "Here are the results for \(about).")
        }
        let isQuestion = said.range(of: #"^\W*(?:jarvis\W+)?(?:who|what|when|where|which|why|how|is|are|do|does|did|can|will|was|were|has)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        return Outcome(await research(words, isQuestion ? said : words))
    }

    /// Office holders and news have their own sources. Everything else comes from reading web pages, then Wikipedia.
    private func research(_ topic: String, _ question: String) async -> String {
        func has(_ p: String) -> Bool { (topic + " " + question).range(of: "\\b(?:\(p))\\b", options: [.regularExpression, .caseInsensitive]) != nil }
        if Self.office(question) != nil || has("news|headlines?"), let a = await findAnswer(topic, question: question) { return a }
        let words = question.split(separator: " ").count > 1 ? question : topic
        let asks = question.range(of: #"^\W*(?:who|what|when|where|which|why|how|is|are|do|does|did|can|should|will|was|were|has|have)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        lastSearch = words
        // "The last World Cup" finds old pages unless the search says which year it is now.
        let year = String(Calendar.current.component(.year, from: Date()))
        let recent = has("last|latest|current|currently|now|newest|recent|this year|best|top|richest|cheap|cheapest|today|prices?") && words.range(of: #"\b(19|20)\d\d\b|\b(last|this) (night|week|month|year)\b"#, options: .regularExpression) == nil
        let found = await Web.gather(recent ? words + " " + year : words)
        let ask = asks ? question : words.range(of: #"(?i)^\W*(?:the )?(?:best|top|cheap\w*|good|nearest)\b"#, options: .regularExpression) != nil ? "What are the \(words)? Name a few." : "Tell me about: \(words)"
        if let a = await brain.answer(ask, from: found) {
            // Things that change or differ from place to place are only as good as where they came from.
            return !a.text.hasPrefix(a.site) && has("prices?|cost|costs|how much|cheap|cheapest|best|latest|score|today|now|current|stock|rate|tickets?|near me|review") ? "According to \(a.site): \(a.text)" : a.text
        }
        if !has("prices?|cost|costs|how much is|stock|share price|buy|tickets?|near me"), let a = await findAnswer(topic, question: question) { return a }
        if let r = found.first(where: { $0.snippet.count > 40 && !Web.isAdvert($0.snippet) }) { return "I'm not certain, but \(r.site) says: \(Brain.spoken(r.snippet, sentences: 2))" }
        return found.isEmpty ? "I couldn't reach the web just now. Please try again in a moment." : "I read the results, but none of them had a clear answer. Try asking it another way."
    }

    /// Headlines for anything current, Wikipedia for facts, or nil when neither has it.
    /// "who is the prime minister of Nepal" gives "Prime Minister of Nepal".
    nonisolated static func office(_ q: String) -> String? {
        let re = try! NSRegularExpression(pattern: #"(?i)\bwho(?:'s|’s| is)\s+(?:the\s+)?(?:current\s+|present\s+)?(prime minister|president|vice president|king|queen|chancellor|mayor|home minister|finance minister|foreign minister|chief justice)\s+(?:of|in)\s+(?:the\s+)?([a-z .'-]+?)(?:\s+(?:now|right now|today|currently))?\W*$"#)
        guard let m = re.firstMatch(in: q, range: NSRange(q.startIndex..., in: q)), let a = Range(m.range(at: 1), in: q), let b = Range(m.range(at: 2), in: q) else { return nil }
        let place = q[b].lowercased(), full = ["us": "the United States", "usa": "the United States", "united states": "the United States", "america": "the United States", "uk": "the United Kingdom", "united kingdom": "the United Kingdom"][place]
        return q[a].capitalized + " of " + (full ?? q[b].capitalized)
    }
    func findAnswer(_ topic: String, question: String) async -> String? {
        func has(_ p: String) -> Bool { (topic + " " + question).range(of: "\\b(?:\(p))\\b", options: [.regularExpression, .caseInsensitive]) != nil }
        // Live prices change all day and neither source has them, so never read out an old one.
        if has("prices?|cost|costs|how much is|stock|share price|exchange rate|cheap|cheapest|buy|tickets?|near me") { return nil }
        if has("news|headlines?|latest|scores?|today|right now|happening") {
            let q = topic.replacingOccurrences(of: #"(?i)\b(what's|what is|today's|the|latest|top|news|headlines?|about|on|today|right now|for|happening|in|me|tell|read|search)\b|[?.!,]"#, with: "", options: .regularExpression)
                .split(separator: " ").joined(separator: " ")
            let titles = await headlines(q)
            return titles.isEmpty ? nil : "Here are the latest headlines\(q.isEmpty ? "" : " on \(q)"). " + titles.map { $0.last == "?" || $0.last == "!" ? $0 : $0 + "." }.joined(separator: " ")
        }
        // People in office change, so read the office's own page and only accept a sentence about now.
        if let office = Self.office(question) {
            let j = await getJSON("https://en.wikipedia.org/w/api.php", ["action": "query", "titles": office, "prop": "extracts", "explaintext": "1", "exintro": "1", "format": "json", "redirects": "1"])
            let text = ((j?["query"] as? [String: Any])?["pages"] as? [String: [String: Any]])?.values.first?["extract"] as? String ?? ""
            var now: [String] = []
            text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { s, _, _, _ in
                if let s, s.range(of: #"(?i)\b(current(ly)?|incumbent|has been (serving|the)|since|assumed office|took office|sworn in)\b"#, options: .regularExpression) != nil { now.append(s) }
            }
            return now.isEmpty ? nil : await brain.answer(question, from: now.joined(separator: " "))
        }
        let j = await getJSON("https://en.wikipedia.org/w/api.php", ["action": "query", "generator": "search", "gsrsearch": topic, "gsrlimit": "3",
            "prop": "extracts", "explaintext": "1", "exintro": "1", "exlimit": "3", "format": "json", "redirects": "1"])
        let pages = ((j?["query"] as? [String: Any])?["pages"] as? [String: [String: Any]] ?? [:]).values.sorted { ($0["index"] as? Int ?? 9) < ($1["index"] as? Int ?? 9) }
        let texts = pages.compactMap { p in (p["extract"] as? String).flatMap { $0.isEmpty ? nil : "\(p["title"] as? String ?? ""): \($0.prefix(1600))" } }
        // The best match first; the others only if it doesn't have the answer.
        guard let first = texts.first else { return nil }
        if let a = await brain.answer(question, from: first) { return a }
        return texts.count > 1 ? await brain.answer(question, from: texts.dropFirst().joined(separator: "\n\n")) : nil
    }
    private func headlines(_ topic: String) async -> [String] {
        var c = URLComponents(string: topic.isEmpty ? "https://news.google.com/rss" : "https://news.google.com/rss/search")!
        c.queryItems = (topic.isEmpty ? [] : [URLQueryItem(name: "q", value: topic + " when:7d")]) + [URLQueryItem(name: "hl", value: "en-US"), URLQueryItem(name: "gl", value: "US"), URLQueryItem(name: "ceid", value: "US:en")]
        var t: [XMLNode] = []
        for attempt in 0..<2 where t.isEmpty {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(400)) }
            guard let (d, r) = try? await URLSession.shared.data(for: URLRequest(url: c.url!, timeoutInterval: 6)) else { NSLog("Jarvis: news request failed"); continue }
            t = (try? XMLDocument(data: d).nodes(forXPath: "/rss/channel/item/title")) ?? []
            if t.isEmpty { NSLog("Jarvis: no headlines, status %d, %d bytes", (r as? HTTPURLResponse)?.statusCode ?? 0, d.count) }
        }
        return t.prefix(3).compactMap(\.stringValue).map { $0.replacingOccurrences(of: #" - [^-]+$"#, with: "", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " .")) }
    }

    private func place(_ city: String) async -> [String: Any]? {
        let j = await getJSON("https://geocoding-api.open-meteo.com/v1/search", ["name": city, "count": "1"])
        return (j?["results"] as? [[String: Any]])?.first
    }

    private func weather(_ city: String) async -> Outcome {
        // With no city named, use the one from the last request, or the Mac's time zone city.
        let zoneCity = TimeZone.current.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? "London"
        let city = city.lowercased() == "nepal" ? "Kathmandu" : city
        let name = city.isEmpty ? UserDefaults.standard.string(forKey: "city") ?? zoneCity : city
        guard let p = await place(name), let lat = p["latitude"] as? Double, let lon = p["longitude"] as? Double,
              let w = await getJSON("https://api.open-meteo.com/v1/forecast", ["latitude": "\(lat)", "longitude": "\(lon)", "timezone": "auto", "forecast_days": "1",
                  "current": "temperature_2m,weather_code", "daily": "temperature_2m_max,temperature_2m_min,precipitation_probability_max"]),
              let now = w["current"] as? [String: Any], let day = w["daily"] as? [String: Any],
              let t = now["temperature_2m"] as? Double, let code = now["weather_code"] as? Int,
              let hi = (day["temperature_2m_max"] as? [Double])?.first, let lo = (day["temperature_2m_min"] as? [Double])?.first else {
            return Outcome("I couldn't get the weather for \(name).")
        }
        let found = p["name"] as? String ?? name
        UserDefaults.standard.set(found, forKey: "city")
        let sky = switch code { case 0: "clear"; case 1...3: "partly cloudy"; case 45, 48: "foggy"; case 51...67, 80...82: "rainy"; case 71...77, 85, 86: "snowy"; case 95...99: "stormy"; default: "mixed" }
        let rain = (day["precipitation_probability_max"] as? [Int])?.first ?? 0
        return Outcome("It's \(Int(t.rounded())) degrees and \(sky) in \(found). Today's high is \(Int(hi.rounded())) and the low is \(Int(lo.rounded()))\(rain >= 30 ? ", with a \(rain) percent chance of rain" : "").")
    }

    private func time(_ city: String) async -> Outcome {
        var zone = TimeZone.current, suffix = ""
        if !city.isEmpty {
            guard let p = await place(city), let id = p["timezone"] as? String, let z = TimeZone(identifier: id) else { return Outcome("I couldn't find the time in \(city).") }
            zone = z; suffix = " in \(p["name"] as? String ?? city)"
        }
        let f = DateFormatter(); f.timeZone = zone
        f.dateFormat = "h:mm a"; let clock = f.string(from: Date())
        f.dateFormat = "EEEE, d MMMM"
        return Outcome("It's \(clock)\(suffix) on \(f.string(from: Date())).")
    }

    // MARK: Planning

    private func timer(_ s: Step, said: String) -> Outcome {
        guard let secs = When.duration(in: said) else { return askTime("How long should the timer be?") { [self] in timer(s, said: $0) } }
        let length = When.spoken(secs)
        let what = s.text.range(of: #"\d|timer|minute|second|hour"#, options: [.regularExpression, .caseInsensitive]) == nil ? s.text : ""
        let t = Alarm(date: Date().addingTimeInterval(secs), label: what.isEmpty ? "Your \(length) timer" : what, isTimer: true)
        alarms.add(t); recent = .alarm(t.id)
        return Outcome("Timer set for \(length).")
    }

    func setAlarm(_ said: String) -> Outcome {
        guard let date = When.alarm(in: said) else {
            return askTime("What time should I set the alarm for?") { [self] in setAlarm("set an alarm " + $0.replacingOccurrences(of: #"^\W*(?:(?:for|at)\W+)?(?=\d)"#, with: "for ", options: [.regularExpression, .caseInsensitive])) }
        }
        var a = Alarm(date: date, repeats: When.repeats(in: said))
        if a.repeats == .weekdays, Calendar.current.isDateInWeekend(date) { a.date = Alarms.next(after: Date(), like: a) }
        // "I have to wake up at 6" isn't quite asking.
        if said.range(of: #"(?i)\b(?:alarms?|wake me|get me up|set|sent|put|remind)\b"#, options: .regularExpression) == nil {
            return Outcome("Shall I set an alarm for \(a.spoken)?", confirm: { [self] in add(a) })
        }
        return Outcome(add(a))
    }
    private func add(_ a: Alarm) -> String {
        alarms.add(a); recent = .alarm(a.id)
        let told = UserDefaults.standard.bool(forKey: "toldWhereAlarmsAre")
        UserDefaults.standard.set(true, forKey: "toldWhereAlarmsAre")
        return "Alarm set for \(a.spoken). " + (told ? "Your Mac needs to be awake for it to ring." : "You'll find it in my window and under my menu bar icon, not in the Clock app. Your Mac needs to be awake for it to ring.")
    }

    private func cancelAlarm(_ said: String) -> Outcome {
        let timers = said.contains("timer"), list = alarms.all.filter { $0.isTimer == timers }, word = timers ? "timer" : "alarm"
        guard !list.isEmpty else { return Outcome("You have no \(word)s set.") }
        if list.count == 1 || said.contains("all") || said.contains("\(word)s") {
            alarms.remove(Set(list.map(\.id)))
            return Outcome(list.count == 1 ? "Cancelled your \(word)." : "Cancelled all \(list.count) \(word)s.")
        }
        func clock(_ d: Date) -> DateComponents { Calendar.current.dateComponents([.hour, .minute], from: d) }
        if let when = When.date(in: "at " + said.replacingOccurrences(of: #"^.*?(?=\d)"#, with: "", options: .regularExpression)), let hit = list.first(where: { clock($0.date) == clock(when) }) {
            alarms.remove([hit.id]); return Outcome("Cancelled your \(word) for \(hit.spoken).")
        }
        return Outcome("You have \(list.count) \(word)s: \(list.map(\.spoken).joined(separator: ", ")). Say which time to cancel, or cancel all \(word)s.")
    }

    func openReminders() async -> [EKReminder] {
        let p = events.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        struct Box: @unchecked Sendable { let r: [EKReminder] }
        let b: Box = await withCheckedContinuation { c in events.fetchReminders(matching: p) { @Sendable rs in c.resume(returning: Box(r: rs ?? [])) } }
        return b.r
    }

    private func completeReminder(_ name: String) async -> Outcome {
        guard (try? await events.requestFullAccessToReminders()) == true else { return Outcome("I need access to Reminders. Turn it on in System Settings, Privacy and Security.") }
        let open = await openReminders()
        let exact = open.filter { plain($0.title ?? "") == plain(name) }
        let hits = exact.isEmpty ? open.filter { plain($0.title ?? "").contains(plain(name)) } : exact
        guard let r = hits.first else { return Outcome("I can't find a reminder called \(name).") }
        if exact.isEmpty, hits.count > 1 { return Outcome("Which one: \(hits.prefix(4).compactMap(\.title).joined(separator: ", "))?") }
        let due = r.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
        r.isCompleted = true
        do { try events.save(r, commit: true) } catch { return Outcome("I couldn't update that reminder.") }
        undo = .reminder(id: r.calendarItemIdentifier, title: r.title ?? name, new: false, due: due, done: false)
        return Outcome("Done: \(r.title ?? name) is ticked off.")
    }

    private func addReminder(_ title: String, said: String) async -> Outcome {
        guard !title.isEmpty else { return Outcome("What should I remind you about?") }
        guard (try? await events.requestFullAccessToReminders()) == true else { return Outcome("I need access to Reminders. Turn it on in System Settings, Privacy and Security.") }
        let r = EKReminder(eventStore: events)
        r.title = title.prefix(1).uppercased() + title.dropFirst()
        r.calendar = events.defaultCalendarForNewReminders()
        let when = When.date(in: said, daytime: true)
        if let when { schedule(r, at: when, repeats: When.repeats(in: said)) }
        do { try events.save(r, commit: true) } catch { return Outcome("I couldn't save that reminder.") }
        recent = .reminder(r.calendarItemIdentifier); undo = .reminder(id: r.calendarItemIdentifier, title: r.title ?? title, new: true, due: nil, done: false)
        return Outcome(when.map { "I'll remind you \(Alarm(date: $0, repeats: When.repeats(in: said)).spoken): \(title)." } ?? "Added to your reminders: \(title).")
    }

    private func listReminders() async -> Outcome {
        guard (try? await events.requestFullAccessToReminders()) == true else { return Outcome("I need access to Reminders. Turn it on in System Settings, Privacy and Security.") }
        let titles = await openReminders().compactMap(\.title)
        if titles.isEmpty { return Outcome("Your list is clear.") }
        let more = titles.count > 5 ? ", and \(titles.count - 5) more" : ""
        return Outcome("You have \(titles.count) reminder\(titles.count == 1 ? "" : "s"): \(titles.prefix(5).joined(separator: ", "))\(more).")
    }

    private func addEvent(_ title: String, said: String) async -> Outcome {
        guard let start = When.date(in: said, daytime: true) else { return Outcome("When is it? Please say the whole event with its day and time.") }
        guard (try? await events.requestFullAccessToEvents()) == true else { return Outcome("I need access to Calendar. Turn it on in System Settings, Privacy and Security.") }
        let e = EKEvent(eventStore: events)
        e.title = title.isEmpty ? "Event" : title.prefix(1).uppercased() + title.dropFirst()
        e.startDate = start; e.endDate = start.addingTimeInterval(3600)
        e.calendar = events.defaultCalendarForNewEvents
        do { try events.save(e, span: .thisEvent) } catch { return Outcome("I couldn't save that event.") }
        recent = e.eventIdentifier.map { .event($0) }; if let id = e.eventIdentifier { undo = .event(id: id, title: e.title ?? "", new: true, start: start) }
        return Outcome("Added \(e.title!), \(When.spoken(start)), for one hour.")
    }

    private func agenda(said: String) async -> Outcome {
        guard (try? await events.requestFullAccessToEvents()) == true else { return Outcome("I need access to Calendar. Turn it on in System Settings, Privacy and Security.") }
        let day = When.date(in: said) ?? Date(), cal = Calendar.current
        let start = cal.startOfDay(for: day), name = cal.isDateInToday(day) ? "today" : cal.isDateInTomorrow(day) ? "tomorrow" : "on " + day.formatted(.dateTime.weekday(.wide))
        let list = events.events(matching: events.predicateForEvents(withStart: start, end: start.addingTimeInterval(86400), calendars: nil))
        if list.isEmpty { return Outcome("Nothing on your calendar \(name).") }
        let items = list.prefix(6).map { $0.isAllDay ? "\($0.title ?? "an event"), all day" : "\($0.title ?? "an event") at \($0.startDate.formatted(date: .omitted, time: .shortened))" }
        return Outcome("You have \(list.count) event\(list.count == 1 ? "" : "s") \(name): \(items.joined(separator: "; ")).")
    }

    // MARK: People

    private func people(_ name: String) async -> [CNContact]? {
        let store = CNContactStore()
        guard (try? await store.requestAccess(for: .contacts)) == true else { return nil }
        let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor]
        return try? store.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: name), keysToFetch: keys)
    }
    private func fullName(_ c: CNContact) -> String { CNContactFormatter.string(from: c, style: .fullName) ?? "Someone" }

    private func email(to: String, body: String) async -> Outcome {
        var address = to.contains("@") ? to : ""
        if address.isEmpty, !to.isEmpty, let c = await people(to), c.count == 1 { address = c[0].emailAddresses.first.map { $0.value as String } ?? "" }
        var u = URLComponents(); u.scheme = "mailto"; u.path = address
        u.queryItems = [URLQueryItem(name: "body", value: body)]
        guard let url = u.url, NSWorkspace.shared.open(url) else { return Outcome("I couldn't open your mail app.") }
        return Outcome(address.isEmpty ? "I've drafted it. Add the address, check it over, and press send." : "I've drafted it. Check it over and press send.")
    }

    private func message(to: String, text: String) async -> Outcome {
        guard !to.isEmpty else { return Outcome("Who should I message? Please say the name and the message.") }
        guard !text.isEmpty else { return Outcome("What should it say? Please say the name and the message.") }
        var name = to, handle = to
        if to.filter(\.isNumber).count < 7, !to.contains("@") {
            guard let found = await people(to) else { return Outcome("I need access to Contacts. Turn it on in System Settings, Privacy and Security.") }
            let usable = found.filter { !$0.phoneNumbers.isEmpty || !$0.emailAddresses.isEmpty }
            if usable.isEmpty { return Outcome("I can't find \(to) in your contacts.") }
            if usable.count > 1 { return Outcome("I know a few: \(usable.prefix(4).map(fullName).joined(separator: ", ")). Please ask again with the full name.") }
            name = fullName(usable[0])
            handle = usable[0].phoneNumbers.first?.value.stringValue ?? usable[0].emailAddresses.first!.value as String
        }
        return Outcome("To \(name), at \(handle): \"\(text)\". Shall I send it?") {
            await self.script("on run a\ntell application \"Messages\"\nset s to 1st account whose service type = iMessage\nsend (item 2 of a) to participant (item 1 of a) of s\nend tell\nend run",
                              [handle, text], ok: "I've handed it to Messages to send.", failed: "Messages couldn't send that.").reply
        }
    }
}

enum Shell {
    struct Result { var code: Int32; var out: String; var err: String }
    /// Runs one fixed program with separate arguments; nothing is passed through a shell.
    static func run(_ path: String, _ args: [String]) async -> Result {
        await withCheckedContinuation { c in
            DispatchQueue.global().async {
                let p = Process(), o = Pipe(), e = Pipe()
                p.executableURL = URL(fileURLWithPath: path); p.arguments = args
                p.standardOutput = o; p.standardError = e
                do { try p.run() } catch { c.resume(returning: Result(code: -1, out: "", err: "\(error)")); return }
                let out = o.fileHandleForReading.readDataToEndOfFile(), err = e.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                c.resume(returning: Result(code: p.terminationStatus, out: String(decoding: out, as: UTF8.self), err: String(decoding: err, as: UTF8.self)))
            }
        }
    }
}
