import AppKit
import ApplicationServices
import Contacts
import EventKit

/// Hands-on control: typing, keys, clicking and windows in whichever app is in front.
enum Control {
    // MARK: Understanding

    /// These commands have a fixed shape, so they are read by rule and never guessed by the model.
    static func parse(_ command: String) -> Step? {
        let c = command.trimmingCharacters(in: CharacterSet(charactersIn: " .?!,"))
        func m(_ p: String) -> String? {
            let re = try! NSRegularExpression(pattern: "^(?:please )?(?:\(p))$", options: .caseInsensitive)
            guard let r = re.firstMatch(in: c, range: NSRange(c.startIndex..., in: c)) else { return nil }
            for i in stride(from: r.numberOfRanges - 1, to: 0, by: -1) { if let x = Range(r.range(at: i), in: c) { return String(c[x]) } }
            return ""
        }
        if let t = m("type (?:out )?(?!of )(.+)") { return Step(action: .type_text, text: t) }
        // Everyday things
        if let t = m("(?:make|take|add|create|write)(?: me)? (?:a |new |a new |quick |a quick )?note(?: down)?(?: saying| that says| to| that|:|,)? (.+)|(?:note down|write down|jot down)(?: that)? (.+)|(?:add|save) (.+) (?:to|in|into) (?:my )?notes") { return Step(action: .note, text: t) }
        if m("(?:remind me|(?:set|add|create|make)(?: me)? (?:a |an |new |a new )?(?:reminder|task|to-?do)\\b).*|(?:add|put) .+ (?:to|on|in) (?:my |the )?(?:reminders?|tasks?|to-?dos?|shopping)(?: list)?") != nil { return Step(action: .reminder, text: c) }
        if let t = m("(?:mark|tick off|check off|complete|finish) (?:the |my )?(?:task |reminder )?(.+?)(?: as (?:done|complete|completed|finished))?") { return Step(action: .complete_reminder, target: t) }
        if m("(?:what are|what're|read|show|list|tell me|what's on)(?: me)? (?:my |the )?(?:tasks?|to-?dos?|reminders?)(?: list)?(?: for today| today)?|what do i have to do(?: today)?") != nil { return Step(action: .list_reminders) }
        if m("(?:what|which|show|list|read|open|see|view|check|where are|where is|where's|do i have|let me see)(?: me| are)?(?: all)?(?: my| any| the| an?)? (?:alarms?|timers?)(?: (?:do i have|are set|set|list|are there))?|(?:is|are) (?:my |the |any |there any )?(?:alarms?|timers?) (?:set|on)") != nil { return Step(action: .list_alarms) }
        if m("(?:cancel|delete|remove|turn off|clear|stop) (?:all |my |the |all my |all the )?(?:.*\\b)?(?:alarms?|timers?)\\b.*") != nil { return Step(action: .cancel_alarm) }
        if m("(?:(?:set|add|create|make|start)(?: me)? )?(?:an |a |my |the )?(?:new |daily )?alarm\\b.*|wake me(?: up)?\\b.*|set .+ alarm(?: .*)?") != nil { return Step(action: .alarm) }
        // Control panel
        if let t = m("(?:open|show|go to)(?: me)? (?:my |the )?(.+?) (?:settings|preferences)|(?:open|show|go to) (?:system )?settings (?:for |to )(?:the )?(.+)"), Settings.page(t) != nil { return Step(action: .settings_page, target: t) }
        if m("(?:open|show|go to) (?:my |the )?control panel") != nil { return Step(action: .open_app, target: "control panel") }
        if let s = m("(?:turn|switch) (on|off) (?:the |my )?bluetooth|(?:turn|switch) (?:the |my )?bluetooth (on|off)") { return Step(action: .bluetooth, target: s.lowercased()) }
        if let s = m("(?:turn|switch) (on|off) (?:the )?night ?shift|(?:turn|switch) (?:the )?night ?shift (on|off)") { return Step(action: .night_shift, target: s.lowercased()) }
        for (p, k) in named where m(p) != nil { return Step(action: .press_keys, target: k) }
        if let k = m("(?:press|hit) (?:the )?(.+?)(?: key| button)?"), combo(k) != nil { return Step(action: .press_keys, target: k) }
        if m("close (?:this|the|that) window") != nil { return Step(action: .window, target: "close") }
        if m("minimi[sz]e(?: (?:this|the|that|it))?(?: window)?") != nil { return Step(action: .window, target: "minimize") }
        if let t = m("(?:click|tap|press|choose)(?: on)? (?:the )?(.+?)(?: button| link| menu| tab)?(?: from the menu)?") { return Step(action: .click, target: t) }
        if let t = m("open (?:my |the )?(downloads|documents|desktop|pictures|movies)(?: folder)?|open (?:my |the )?(music|home|applications) folder") { return Step(action: .open_folder, target: t.lowercased()) }
        if let t = m("open (?:my |the )?(?:file|document|pdf) (?:called |named )?(.+)") { return Step(action: .open_file, target: t) }
        if let t = m("(?:delete|trash|remove|throw away) (?:my |the )?(?:file|document|folder) (?:called |named )?(.+)|(?:move|put) (?:my |the )?(?:file |document |folder )?(.+?) (?:to|in|into) (?:the )?(?:trash|bin)") { return Step(action: .trash_file, target: t) }
        if let t = m("run (?:my |the )?shortcut (?:called |named )?(.+)|run (?:my |the )?(.+) shortcut") { return Step(action: .shortcut, target: t) }
        if m("(?:set |put )?(?:the )?(?:screen )?brightness (?:to |at )?(?:max|maximum|full)|full brightness") != nil { return Step(action: .brightness, target: "100") }
        if m("(?:turn |put )?(?:the )?(?:screen )?brightness up|turn up the brightness|(?:increase|raise) (?:the )?(?:screen )?brightness|(?:make (?:the screen|it) )?brighter") != nil { return Step(action: .brightness, target: "up") }
        if m("(?:turn |put )?(?:the )?(?:screen )?brightness down|turn down the brightness|(?:decrease|lower|reduce) (?:the )?(?:screen )?brightness|(?:make (?:the screen|it) )?(?:dimmer|darker)|dim the screen") != nil { return Step(action: .brightness, target: "down") }
        if let n = m("(?:set |put )?(?:the )?(?:screen )?brightness (?:to |at )?(\\d+)(?: ?%| percent)?") { return Step(action: .brightness, target: n) }
        if let s = m("(?:turn|switch) (on|off) (?:the )?wi-?fi|(?:turn|switch) (?:the )?wi-?fi (on|off)") { return Step(action: .wifi, target: s.lowercased()) }
        return nil
    }

    private static let named: [(String, String)] = [
        ("copy(?: that| this| it)?", "command c"), ("paste(?: that| this| it)?", "command v"), ("cut(?: that| this| it)", "command x"),
        ("undo(?: that| this| it)?", "command z"), ("redo(?: that| this| it)?", "command shift z"), ("select (?:all|everything)", "command a"),
        ("save(?: that| this| it| the file)?", "command s"), ("(?:open )?(?:a )?new tab", "command t"), ("close (?:this |the |that )?tab", "command w"),
        ("(?:open )?(?:a )?new window", "command n"), ("(?:refresh|reload)(?: the| this)?(?: page)?", "command r"), ("go back(?: a page)?", "command ["),
        ("(?:go |make it |enter |exit )?full ?screen", "control command f"), ("scroll down(?: a (?:bit|little|lot))?|page down", "page down"),
        ("scroll up(?: a (?:bit|little|lot))?|page up", "page up"), ("(?:scroll|go) to the top", "command up"), ("(?:scroll|go) to the bottom", "command down"),
    ]
    private static let keys: [String: CGKeyCode] = {
        var k: [String: CGKeyCode] = ["enter": 36, "return": 36, "escape": 53, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "up": 126, "down": 125, "left": 123,
            "right": 124, "page up": 116, "page down": 121, "home": 115, "end": 119, "[": 33, "]": 30]
        for (c, n) in zip("abcdefghijklmnopqrstuvwxyz1234567890", [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6, 18, 19, 20, 21, 23, 22, 26, 28, 25, 29]) { k[String(c)] = CGKeyCode(n) }
        return k
    }()

    /// "command shift t" -> the key and its modifiers
    static func combo(_ s: String) -> (CGKeyCode, CGEventFlags)? {
        var flags: CGEventFlags = [], rest: [String] = []
        for w in s.lowercased().replacingOccurrences(of: "+", with: " ").split(separator: " ").map(String.init) where w != "arrow" && w != "and" {
            switch w {
            case "command", "cmd": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "option", "alt": flags.insert(.maskAlternate)
            case "control", "ctrl": flags.insert(.maskControl)
            default: rest.append(w)
            }
        }
        return keys[rest.joined(separator: " ")].map { ($0, flags) }
    }

    /// Buttons that commit to something. These always need a yes.
    static func isRisky(_ label: String) -> Bool {
        label.range(of: #"\b(send|delete|remove|erase|trash|empty|buy|pay|purchase|order|checkout|check out|transfer|submit|post|publish|share|confirm|allow|install|uninstall|unlock|agree|accept|sign out|log out|reset|discard|don.t save|replace|restart|shut down|subscribe|book|unsubscribe|call)\b"#,
                    options: [.regularExpression, .caseInsensitive]) != nil
    }

    // MARK: Doing

    static var trusted: Bool { AXIsProcessTrusted() }
    static func askForTrust() { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }

    static func press(_ s: String) -> Bool {
        guard let (key, flags) = combo(s) else { return false }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
        return true
    }

    static func type(_ text: String) async {
        for ch in text {
            let u = Array(String(ch).utf16)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                e?.flags = []
                e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u)
                e?.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(for: .milliseconds(6))
        }
    }

    struct Found: @unchecked Sendable { let element: AXUIElement; let label: String }

    /// Looks for a button, link or menu item with this name in an app's front window, then in its menus.
    static func find(_ wanted: String, pid: pid_t) async -> Found? {
        await Task.detached {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 1)
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)   // Lets apps like Spotify and VS Code show their buttons.
            let want = simple(wanted)
            for root in [get(app, "AXFocusedWindow") ?? get(app, "AXMainWindow"), get(app, "AXMenuBar")] {
                if let root, let f = search(root as! AXUIElement, want) { return f }
            }
            return nil
        }.value
    }

    private static func get(_ e: AXUIElement, _ a: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
    }
    private static func simple(_ s: String) -> String {
        s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }
    private static let pressable: Set<String> = ["AXButton", "AXLink", "AXMenuItem", "AXMenuBarItem", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXDisclosureTriangle"]

    private static func search(_ root: AXUIElement, _ want: String) -> Found? {
        var queue = [root], i = 0, best: (Int, Found)?
        let deadline = Date().addingTimeInterval(4)
        while i < queue.count, i < 6000, Date() < deadline {
            let e = queue[i]; i += 1
            let kids = get(e, "AXChildren") as? [AXUIElement] ?? []
            queue += kids
            guard let role = get(e, "AXRole") as? String, pressable.contains(role), get(e, "AXEnabled") as? Bool ?? true else { continue }
            var names = ["AXTitle", "AXDescription"].compactMap { get(e, $0) as? String }
            if names.allSatisfy(\.isEmpty) { names = kids.prefix(4).compactMap { get($0, "AXValue") as? String ?? get($0, "AXTitle") as? String } }
            for n in names where !n.isEmpty {
                let s = simple(n)
                let score = s == want ? 3 : s.hasPrefix(want + " ") ? 2 : " \(s) ".contains(" \(want) ") ? 1 : 0
                if score == 3 { return Found(element: e, label: n) }
                if score > best?.0 ?? 0 { best = (score, Found(element: e, label: n)) }
            }
        }
        return best?.1
    }

    static func activate(_ f: Found) -> Bool { AXUIElementPerformAction(f.element, "AXPress" as CFString) == .success }

    static func window(_ what: String, pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        guard let w = get(app, "AXFocusedWindow") ?? get(app, "AXMainWindow") else { return false }
        if what == "minimize" { return AXUIElementSetAttributeValue(w as! AXUIElement, "AXMinimized" as CFString, kCFBooleanTrue) == .success }
        guard let b = get(w as! AXUIElement, "AXCloseButton") else { return false }
        return AXUIElementPerformAction(b as! AXUIElement, "AXPress" as CFString) == .success
    }

    /// Built-in display brightness, 0...1.
    static func brightness(set value: ((Float) -> Float)) -> Float? {
        typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
        typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
        guard let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW),
              let g = dlsym(h, "DisplayServicesGetBrightness"), let s = dlsym(h, "DisplayServicesSetBrightness") else { return nil }
        var now: Float = 0
        guard unsafeBitCast(g, to: Get.self)(CGMainDisplayID(), &now) == 0 else { return nil }
        let new = max(0.05, min(1, value(now)))
        return unsafeBitCast(s, to: Set.self)(CGMainDisplayID(), new) == 0 ? new : nil
    }
}

/// The access Jarvis uses. macOS shows the prompts; only the user can say yes.
@MainActor
enum Access: String, CaseIterable, Identifiable {
    case control = "Control apps (Accessibility)", screen = "Take screenshots", contacts = "Contacts", calendar = "Calendar", reminders = "Reminders"
    nonisolated var id: String { rawValue }

    var granted: Bool {
        switch self {
        case .control: Control.trusted
        case .screen: CGPreflightScreenCaptureAccess()
        case .contacts: CNContactStore.authorizationStatus(for: .contacts) == .authorized
        case .calendar: EKEventStore.authorizationStatus(for: .event) == .fullAccess
        case .reminders: EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
        }
    }
    func ask() async {
        switch self {
        case .control: Control.askForTrust()
        case .screen: CGRequestScreenCaptureAccess()
        case .contacts: _ = try? await CNContactStore().requestAccess(for: .contacts)
        case .calendar: _ = try? await EKEventStore().requestFullAccessToEvents()
        case .reminders: _ = try? await EKEventStore().requestFullAccessToReminders()
        }
    }
    func openSettings() {
        let pane = switch self { case .control: "Accessibility"; case .screen: "ScreenCapture"; case .contacts: "Contacts"; case .calendar: "Calendars"; case .reminders: "Reminders" }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")!)
    }
    /// Simple yes/no prompts first; the two that open System Settings last.
    static func askForMissing() async { for a in [Access.contacts, .calendar, .reminders, .screen, .control] where !a.granted { await a.ask() } }
}

/// Starts Jarvis at login and restarts it if it ever crashes. Choosing Quit still quits.
enum AlwaysOn {
    static let label = "local.jarvis.assistant.agent"
    static var file: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist") }
    static var isOn: Bool { FileManager.default.fileExists(atPath: file.path) }

    static func set(_ on: Bool) throws {
        guard on else { try FileManager.default.removeItem(at: file); return }   // Takes effect from the next login.
        let plist: [String: Any] = ["Label": label, "ProgramArguments": [Bundle.main.executablePath!, "--background"], "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false], "ProcessType": "Interactive", "LimitLoadToSessionType": "Aqua", "AssociatedBundleIdentifiers": ["local.jarvis.assistant"]]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: file)
    }
}
