import AppKit
import Contacts
import EventKit
import UniformTypeIdentifiers

struct Outcome {
    var reply: String
    /// Set when the action must not happen until the user says yes.
    var confirm: (() async -> String)?
    init(_ reply: String, confirm: (() async -> String)? = nil) { self.reply = reply; self.confirm = confirm }
}

/// Everything Jarvis can do. It never runs made-up commands, and files only ever go to the Trash.
@MainActor
final class Actions {
    let brain: Brain
    let alarms = Alarms()
    private let events = EKEventStore()
    init(brain: Brain) { self.brain = brain }

    func run(_ s: Step, said: String) async -> Outcome {
        let arg = s.target.isEmpty ? s.text : s.target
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
            return open("https://www.google.com/search", query: ["q": arg.isEmpty ? said : arg], say: "Here's what I found for \(arg.isEmpty ? "that" : arg).")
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
        case .brightness:
            let level = Control.brightness { now in s.target == "up" ? now + 0.15 : s.target == "down" ? now - 0.15 : (Float(s.target) ?? 50) / 100 }
            return Outcome(level.map { "Brightness at \(Int(($0 * 100).rounded()))." } ?? "I can't change this screen's brightness.")
        case .alarm: return setAlarm(said)
        case .list_alarms:
            let list = alarms.all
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
        case .sleep: return Outcome("Shall I put the Mac to sleep?") { await self.power("sleep", "Good night.") }
        case .restart: return Outcome("Restarting will close your apps. Shall I go ahead?") { await self.power("restart", "Restarting now.") }
        case .shutdown: return Outcome("Shutting down will close your apps. Shall I go ahead?") { await self.power("shut down", "Goodbye.") }
        }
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
            do { try FileManager.default.trashItem(at: file, resultingItemURL: nil); return "It's in the Trash, so you can still get it back." }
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

    private func volume(_ t: String) async -> Outcome {
        if t.contains("unmute") { return await script("set volume output muted false", ok: "Sound is back on.") }
        if t.contains("mute") { return await script("set volume output muted true", ok: "Muted.") }
        let now = Int(await Shell.run("/usr/bin/osascript", ["-e", "output volume of (get volume settings)"]).out.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 50
        let v: Int
        let step = t.range(of: #"\bby\b"#, options: .regularExpression) != nil
        let n = t.range(of: #"\d+"#, options: .regularExpression).flatMap { Int(t[$0]) }
        let down = t.range(of: #"\b(down|lower|quieter|softer|decrease|reduce)\b"#, options: .regularExpression) != nil
        let up = t.range(of: #"\b(up|raise|louder|increase|higher)\b"#, options: .regularExpression) != nil
        if let n, !step { v = n } else if up { v = now + (n ?? 15) } else if down { v = now - (n ?? 15) }
        else if t.contains("max") || t.contains("full") { v = 100 } else if t.contains("half") { v = 50 }
        else { return Outcome("What level, from 0 to 100?") }
        let level = max(0, min(100, v))
        return await script("set volume output volume \(level) without output muted", ok: "Volume at \(level).")
    }

    private func screenshot() async -> Outcome {
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            return Outcome("I need permission first. Turn on Jarvis in System Settings, Privacy and Security, Screen Recording, then reopen me.")
        }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let path = FileManager.default.homeDirectoryForCurrentUser.path + "/Desktop/Jarvis \(f.string(from: Date())).png"
        let r = await Shell.run("/usr/sbin/screencapture", ["-x", path])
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
        let j = await getJSON("https://en.wikipedia.org/w/api.php", ["action": "query", "generator": "search", "gsrsearch": topic, "gsrlimit": "1",
            "prop": "extracts", "explaintext": "1", "exintro": "1", "format": "json", "redirects": "1"])
        if let pages = (j?["query"] as? [String: Any])?["pages"] as? [String: Any],
           let text = (pages.values.first as? [String: Any])?["extract"] as? String, !text.isEmpty,
           let a = await brain.answer(question, from: text) { return Outcome(a) }
        if j == nil { return Outcome("I can't reach the internet to look that up.") }
        return open("https://www.google.com/search", query: ["q": question], say: "I couldn't find a sure answer, so I've searched the web for you.")
    }

    private func place(_ city: String) async -> [String: Any]? {
        let j = await getJSON("https://geocoding-api.open-meteo.com/v1/search", ["name": city, "count": "1"])
        return (j?["results"] as? [[String: Any]])?.first
    }

    private func weather(_ city: String) async -> Outcome {
        // With no city named, use the one from the last request, or the Mac's time zone city.
        let zoneCity = TimeZone.current.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? "London"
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
        guard let secs = When.duration(in: said) else { return Outcome("How long should the timer be?") }
        let length = When.spoken(secs)
        let what = s.text.range(of: #"\d|timer|minute|second|hour"#, options: [.regularExpression, .caseInsensitive]) == nil ? s.text : ""
        alarms.add(Alarm(date: Date().addingTimeInterval(secs), label: what.isEmpty ? "Your \(length) timer" : what, isTimer: true))
        return Outcome("Timer set for \(length).")
    }

    private func setAlarm(_ said: String) -> Outcome {
        guard let date = When.date(in: said) else { return Outcome("What time should I set the alarm for? Say, for example: set an alarm for 7 AM.") }
        var a = Alarm(date: date, repeats: When.repeats(in: said))
        if a.repeats == .weekdays, Calendar.current.isDateInWeekend(date) { a.date = Alarms.next(after: Date(), like: a) }
        alarms.add(a)
        return Outcome("Alarm set for \(a.spoken). Your Mac needs to be awake for it to ring.")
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

    private func openReminders() async -> [EKReminder] {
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
        r.isCompleted = true
        do { try events.save(r, commit: true) } catch { return Outcome("I couldn't update that reminder.") }
        return Outcome("Done: \(r.title ?? name) is ticked off.")
    }

    private func addReminder(_ title: String, said: String) async -> Outcome {
        guard !title.isEmpty else { return Outcome("What should I remind you about?") }
        guard (try? await events.requestFullAccessToReminders()) == true else { return Outcome("I need access to Reminders. Turn it on in System Settings, Privacy and Security.") }
        let r = EKReminder(eventStore: events)
        r.title = title.prefix(1).uppercased() + title.dropFirst()
        r.calendar = events.defaultCalendarForNewReminders()
        let when = When.date(in: said, daytime: true)
        if let when {
            r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: when)
            r.addAlarm(EKAlarm(absoluteDate: when))
            switch When.repeats(in: said) {
            case .daily: r.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil))
            case .weekdays: r.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, daysOfTheWeek: [.monday, .tuesday, .wednesday, .thursday, .friday].map { EKRecurrenceDayOfWeek($0) },
                daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: nil))
            case .never: break
            }
        }
        do { try events.save(r, commit: true) } catch { return Outcome("I couldn't save that reminder.") }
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
