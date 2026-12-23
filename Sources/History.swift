import EventKit
import Foundation

/// What Jarvis has done, so it can be asked about, changed or taken back later. Kept only on this Mac.
struct Deed: Codable, Identifiable {
    /// How to take it back.
    enum Undo: Codable {
        case alarms(added: [UUID], removed: [Alarm])
        case level(brightness: Bool, from: Int)
        case reminder(id: String, title: String, new: Bool, due: Date?, done: Bool)
        case event(id: String, title: String, new: Bool, start: Date)
        case file(from: String, trash: String)
        case say(String)   // The opposite command.
    }
    var id = UUID()
    var date = Date()
    var action: String
    var said: String
    var undo: Undo?
    var undone = false
}

@MainActor
final class History {
    enum Wish: Equatable { case list, undo, change, again, forget }
    static var file = URL.applicationSupportDirectory.appendingPathComponent("Siddus Jarvis/history.json")
    private(set) var all: [Deed] = []

    init() { all = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode([Deed].self, from: $0) } ?? []; Brain.inApp = all.last.map { $0.undo == nil || $0.date < Date().addingTimeInterval(-600) } ?? true }

    func add(_ d: Deed) { all.append(d); save(); Brain.inApp = d.undo == nil }
    func markUndone(_ id: UUID) { if let i = all.firstIndex(where: { $0.id == id }) { all[i].undone = true; save() } }
    func forget() { all = []; try? FileManager.default.removeItem(at: Self.file) }
    private func save() {
        all = Array(all.filter { $0.date > Date().addingTimeInterval(-30 * 86400) }.suffix(200))
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(all).write(to: Self.file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
    }

    // MARK: Understanding

    nonisolated private static func has(_ s: String, _ p: String) -> Bool { s.range(of: "\\b(?:\(p))\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    nonisolated private static let things = "alarms?|timers?|reminders?|tasks?|events?|meetings?|appointments?|brightness|screen|volume|sound|files?|dark mode|night shift"
    nonisolated private static let did = "(?:that |which )?(?:i|you|we)(?:'ve| have| had)? (?:just |already )?(?:set|added|made|created|put|asked|did|changed|moved|cancell?ed|deleted|removed|turned)"

    nonisolated static func wish(_ raw: String) -> Wish? {
        let s = raw.replacingOccurrences(of: "\u{2019}", with: "'").trimmingCharacters(in: CharacterSet(charactersIn: " .?!,"))
        func m(_ p: String) -> Bool { s.range(of: "^(?:(?:please|ok|okay|hey|jarvis|and|now|no|wait|actually|can you|could you|will you|i want you to)[ ,]+)*(?:\(p))$", options: [.regularExpression, .caseInsensitive]) != nil }
        if has(s, "browser|browsing|chrome|safari|web ?site|page|clipboard|history of") { return nil }
        if m("(?:clear|delete|forget|erase|wipe) (?:your|my|the|our) (?:whole |entire )?(?:history|past actions|recent actions|past commands)") { return .forget }
        if m("(?:do|repeat) (?:that|the (?:last|previous) (?:thing|one|command|action)|the same(?: thing)?)(?: (?:you did|once more|again|over|one more time))*") && has(s, "again|repeat|same|once more|one more time") { return .again }
        if m("undo(?: (?:that|it|this|everything you just did|what you (?:just )?did|the (?:last|previous) (?:thing|one|action|command)(?: you did)?|(?:the |my |your )?(?:last |latest |previous )?(?:\\S+ ){0,2}?(?:\(things))(?: (?:change|\(did)).*)?))?(?: (?:please|again))?")
            || m("(?:take|bring|put|get|change|turn|set|restore) (?:that|it|(?:the |my )(?:\\S+ ){0,2}?(?:\(things))(?: \(did).*)?) back(?: (?:to )?(?:how|the way|what|where) (?:it|they) (?:was|were)(?: before)?| again| please)?")
            || m("(?:take|bring|put|get|turn) back (?:that|it|(?:the |my )(?:\\S+ ){0,2}?(?:\(things)))(?: \(did).*)?") || m("(?:cancel|delete|remove|take away) (?:the |my )(?:\\S+ ){0,2}?(?:\(things)) \(did).*")
            || m("(?:restore|reverse|revert) (?:that|it|(?:the |my )(?:\\S+ ){0,2}?(?:\(things))|the (?:last|previous) (?:thing|change|action))(?: \(did).*)?") { return .undo }
        if has(s, "(?:\(things)) \(did)|(?:first|second|previous|older|other|last) (?:alarm|timer|reminder|task|event|meeting)"), m("(?:change|move|shift|reschedule|update|edit|push|bring|postpone|delay|make|set|adjust|extend) .+") { return .change }
        if m("what (?:did|have) (?:you|i|we) (?:do|done|did|ask(?:ed)?(?: you)?(?: to do| for)?|set|change|changed|been doing)\\b.*|what(?:'s| is| was| were) (?:the |your |my )?(?:last|latest|previous|recent) (?:thing|things|command|commands|action|actions)\\b.*|(?:show|tell|read|open|list|give)(?: me)? (?:about )?(?:your|my|the|our)? ?(?:history|past (?:actions|commands|tasks)|(?:recent|previous|last) (?:actions|commands|things))\\b.*|(?:your|my) history|what (?:alarms?|reminders?|timers?) did (?:i|you|we) .*") { return .list }
        return nil
    }

    /// Those that fit what was said, newest first.
    func find(_ said: String, now: Date = Date()) -> [Deed] {
        let cal = Calendar.current, today = cal.startOfDay(for: now)
        func w(_ p: String) -> Bool { Self.has(said, p) }
        var list = Array(all.reversed())
        func between(_ a: Date, _ b: Date) { list = list.filter { $0.date >= a && $0.date < b } }
        // Only words about when it was done, not the new time: "the alarm I set yesterday to 8 tomorrow".
        if w("yesterday") { between(cal.date(byAdding: .day, value: -1, to: today)!, today) }
        else if w("last night") { between(today.addingTimeInterval(-6 * 3600), today.addingTimeInterval(4 * 3600)) }
        else if w("(?:set|added|made|created|did|do|done|changed|put)(?: \\S+){0,2}? this morning") { between(today, today.addingTimeInterval(12 * 3600)) }
        else if w("(?:set|added|made|created|did|do|done|changed|put)(?: \\S+){0,2}? (?:today|this afternoon|this evening)") { between(today, now.addingTimeInterval(1)) }
        for (p, a) in [("alarms?", ["alarm", "cancel_alarm"]), ("timers?", ["timer"]), ("reminders?|tasks?", ["reminder", "complete_reminder"]), ("events?|meetings?|appointments?", ["calendar_add"]), ("brightness|screen", ["brightness"]), ("volume|sound", ["volume"]), ("files?", ["trash_file"]), ("dark mode", ["dark_mode"]), ("night shift", ["night_shift"])] where w(p) {
            list = list.filter { d in a.contains(d.action) || a.contains("brightness") && d.isLevel(brightness: true) || a.contains("volume") && d.isLevel(brightness: false) || (a.contains("alarm") || a.contains("timer")) && ["change_time", "adjust"].contains(d.action) && d.isAlarm(timer: a.contains("timer")) || a.contains("reminder") && d.isReminder || a.contains("calendar_add") && d.isEvent }
            break
        }
        if w("second[- ]last|before that|(?:second|previous|one before)") , list.count > 1, !w("previous (?:thing|action|command)") { list.removeFirst() }
        if w("first") { list.reverse() }
        return list
    }
}

extension Deed {
    func isLevel(brightness: Bool) -> Bool { if case .level(let b, _)? = undo { return b == brightness }; return false }
    var isReminder: Bool { if case .reminder? = undo { return true }; return false }
    var isEvent: Bool { if case .event? = undo { return true }; return false }
    func isAlarm(timer: Bool) -> Bool { if case .alarms(_, let r)? = undo { return r.contains { $0.isTimer == timer } }; return false }
    /// "4:50 PM, you asked me to set an alarm for 7"
    var spoken: String {
        let c = Calendar.current, t = date.formatted(date: .omitted, time: .shortened)
        let when = c.isDateInToday(date) ? "At \(t)" : c.isDateInYesterday(date) ? "Yesterday at \(t)" : "On \(date.formatted(.dateTime.weekday(.wide).day().month(.wide))) at \(t)"
        return "\(when): \(said)\(undone ? ", which I then undid" : "")."
    }
}

extension Actions {
    /// Not worth remembering: nothing was changed.
    private static let idle: Set<Action> = [.chat, .lookup, .time, .weather, .battery, .list_reminders, .list_alarms, .calendar_today, .nepal, .find_file, .history, .open_site]
    /// These may hold private words, so only what kind of thing it was is kept.
    private static let hidden: [Action: String] = [.type_text: "type something", .message: "send a message", .email: "write an email", .note: "take a note", .click: "click something", .web_search: "search the web"]

    func run(_ s: Step, said: String) async -> Outcome { await track(s.action, said) { await self.perform(s, said: said) } }

    /// Does something and remembers it, including what is only done after a "yes" or an answer.
    private func track(_ action: Action, _ said: String, _ work: () async -> Outcome) async -> Outcome {
        if Self.idle.contains(action) { return await work() }
        let before = alarms.all
        undo = nil
        var o = await work()
        remember(action, said, before, o.reply, waiting: o.confirm != nil || o.follow != nil)
        if let c = o.confirm { o.confirm = { [self] in
            let before = alarms.all; undo = nil
            let r = await c(); remember(action, said, before, r, waiting: false); return r
        } }
        if let f = o.follow { o.follow = { [self] answer in
            var gone = false
            let r = await track(action, said) { if let x = await f(answer) { return x }; gone = true; return Outcome("I can't") }
            return gone ? nil : r
        } }
        return o
    }

    private func remember(_ action: Action, _ said: String, _ before: [Alarm], _ reply: String, waiting: Bool) {
        let old = Set(before.map(\.id)), now = Set(alarms.all.map(\.id))
        let same = { (a: Alarm, b: Alarm) in a.date == b.date && a.repeats == b.repeats }
        let removed = before.filter { a in !now.contains(a.id) && (a.date > Date() || a.repeats != .never) || alarms.all.contains { $0.id == a.id && !same($0, a) } }
        let added = alarms.all.filter { a in !old.contains(a.id) || removed.contains { $0.id == a.id } }.map(\.id)
        if [.alarm, .timer, .cancel_alarm, .change_time, .adjust].contains(action), !added.isEmpty || !removed.isEmpty { undo = .alarms(added: added, removed: removed) }
        if action == .volume, undo == nil { undo = reply == "Muted." ? .say("unmute") : reply == "Sound is back on." ? .say("mute") : nil }
        defer { undo = nil }
        if undo == nil {   // Nothing measurable changed, so go by the reply.
            if [.adjust, .brightness, .volume, .change_time].contains(action) { return }
            if waiting || reply.hasSuffix("?") || reply.range(of: #"(?i)\b(couldn't|can't|cannot|need (?:access|permission)|don't|haven't|no \w+ (?:set|running)|nothing|already at|not sure|afraid|didn't|say, for example)\b"#, options: .regularExpression) != nil { return }
            if [.dark_mode, .night_shift, .bluetooth, .wifi].contains(action) {
                let on = said.range(of: #"(?i)\bon\b|\benable\b"#, options: .regularExpression) != nil, off = said.range(of: #"(?i)\boff\b|\bdisable\b"#, options: .regularExpression) != nil
                let thing = [Action.dark_mode: "dark mode", .night_shift: "night shift", .bluetooth: "bluetooth", .wifi: "wifi"][action]!
                if on != off { undo = .say("turn \(on ? "off" : "on") \(thing)") }
            }
        }
        let words = Self.hidden[action] ?? said.replacingOccurrences(of: #"(?i)^\W*(?:(?:please|ok|okay|hey|jarvis|can you|could you|and)\W+)+|[ .?!,]+$"#, with: "", options: .regularExpression)
        history.add(Deed(action: action.rawValue, said: words, undo: undo))
    }

    // MARK: Asking about it, taking it back, changing it

    func recall(_ said: String) async -> Outcome {
        switch History.wish(said) {
        case .forget:
            let n = history.all.count
            guard n > 0 else { return Outcome("My history is already empty.") }
            return Outcome("Shall I forget all \(n) things I remember doing? This can't be undone.") { [self] in history.forget(); return "Forgotten." }
        case .again:
            guard let d = history.all.last(where: { !$0.undone && !Self.hidden.values.contains($0.said) }), let s = Brain.quick(d.said) else { return Outcome("There's nothing I can repeat. Please say the whole thing.") }
            return await run(s, said: d.said)
        case .undo: return await takeBack(said)
        case .change: return await changePast(said)
        default:
            let found = history.find(said)
            guard !found.isEmpty else { return Outcome(history.all.isEmpty ? "I haven't done anything yet that I keep a record of." : "I don't have anything like that in my history.") }
            let one = said.range(of: #"(?i)\b(last|latest|previous) (thing|command|action|one)\b(?!s)"#, options: .regularExpression) != nil
            let some = found.prefix(one ? 1 : 5)
            return Outcome(some.map(\.spoken).joined(separator: " ") + (found.count > some.count && !one ? " And \(found.count - some.count) more before that." : ""))
        }
    }

    private func takeBack(_ said: String) async -> Outcome {
        let list = history.find(said).filter { !$0.undone }
        guard let newest = list.first else { return Outcome("I can't find that in my history.") }
        let named = said.range(of: #"(?i)\b(alarm|timer|reminder|task|event|meeting|appointment|brightness|screen|volume|sound|file|mode|shift)"#, options: .regularExpression) != nil
        // "Undo that" means the very last thing. Don't quietly take back something older instead.
        guard let d = named ? list.first(where: { $0.undo != nil }) : newest, let how = d.undo else { return Outcome("I can't take that back: \(newest.said).") }
        if d.id != history.all.last(where: { !$0.undone })?.id {
            return Outcome("\(d.spoken) Shall I undo that?") { [self] in await reverse(d, how) }
        }
        return Outcome(await reverse(d, how))
    }

    private func reverse(_ d: Deed, _ how: Deed.Undo) async -> String {
        var done = ""
        switch how {
        case .alarms(let added, let removed):
            let back = removed.compactMap { a -> Alarm? in
                if a.date > Date() { return a }
                guard a.repeats != .never else { return nil }
                var b = a; b.date = Alarms.next(after: Date(), like: a); return b
            }
            let there = alarms.all.filter { added.contains($0.id) }
            if back.isEmpty, there.isEmpty { return removed.isEmpty ? "It's already gone." : "That time has already passed." }
            if back.isEmpty, !removed.isEmpty { return "The old time has already passed, so I've left it as it is." }
            alarms.remove(Set(added + back.map(\.id))); back.forEach { alarms.add($0) }
            if let b = back.last { recent = .alarm(b.id) }
            let word = (back.first ?? there.first)!.isTimer ? "timer" : "alarm"
            done = back.isEmpty ? "I've removed that \(word)." : "Your \(word) is back to \(back.map(\.spoken).joined(separator: ", "))."
        case .level(let isBrightness, let from):
            let r = isBrightness ? brightness("set the brightness to \(from)").reply : await volume("set the volume to \(from)").reply
            guard r.contains(" at \(from)") || r.contains("already") else { return r }
            done = "\(isBrightness ? "Brightness" : "Volume") is back at \(from)."
        case .reminder(let id, let title, let new, let due, let wasDone):
            guard let r = events.calendarItem(withIdentifier: id) as? EKReminder else { return "I can't find that reminder any more." }
            do {
                if new { try events.remove(r, commit: true) } else {
                    r.isCompleted = wasDone
                    if let due { schedule(r, at: due, repeats: .never) } else { r.dueDateComponents = nil; (r.alarms ?? []).forEach { r.removeAlarm($0) } }
                    try events.save(r, commit: true); recent = .reminder(id)
                }
            } catch { return "I couldn't change that reminder." }
            done = new ? "I've removed the reminder: \(title)." : "The reminder \(title) is back to how it was."
        case .event(let id, let title, let new, let start):
            guard let e = events.event(withIdentifier: id) else { return "I can't find that event any more." }
            do {
                if new { try events.remove(e, span: .thisEvent) } else { let n = e.endDate.timeIntervalSince(e.startDate); e.startDate = start; e.endDate = start.addingTimeInterval(n); try events.save(e, span: .thisEvent) }
            } catch { return "I couldn't change that event." }
            done = new ? "I've removed \(title) from your calendar." : "\(title) is back to \(When.spoken(start))."
        case .file(let from, let trash):
            guard !FileManager.default.fileExists(atPath: from) else { return "There's already a file with that name where it was." }
            do { try FileManager.default.moveItem(atPath: trash, toPath: from) } catch { return "I couldn't get it back. Look for it in the Trash." }
            done = "\((from as NSString).lastPathComponent) is back where it was."
        case .say(let command):
            guard let s = Brain.quick(command) else { return "I can't take that back." }
            let o = await perform(s, said: command)
            if let c = o.confirm { done = await c() } else { done = o.reply }
        }
        history.markUndone(d.id); undo = nil
        return done
    }

    /// "Move the alarm I set this morning to 8": finds which one, then changes it as usual.
    private func changePast(_ said: String) async -> Outcome {
        for d in history.find(said) where !d.undone {
            switch d.undo {
            case .alarms(let added, _): guard let id = added.first(where: { i in alarms.all.contains { $0.id == i } }) else { continue }; recent = .alarm(id)
            case .reminder(let id, _, _, _, _): guard let r = events.calendarItem(withIdentifier: id) as? EKReminder, !r.isCompleted else { continue }; recent = .reminder(id)
            case .event(let id, _, _, _): guard events.event(withIdentifier: id) != nil else { continue }; recent = .event(id)
            default: continue
            }
            let plain = said.replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: #"(?i) (?:that |which )?(?:i|you|we)(?:'ve| have| had)? (?:just |already )?(?:set|added|made|created|put|asked for|changed|moved)(?: up| in)?(?: (?:earlier today|earlier|before|this morning|this afternoon|this evening|yesterday(?: (?:morning|evening))?|last night|today|first|last))?"#, with: "", options: .regularExpression)
            return await track(.change_time, said) { await self.change(plain.replacingOccurrences(of: #"(?i)\b(first|second|previous|older|other|last) (?=alarm|timer|reminder|task|event|meeting)"#, with: "", options: .regularExpression)) }
        }
        return Outcome("I can't find that one any more. Ask me what I've done, and I'll tell you.")
    }
}
