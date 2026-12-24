import EventKit
import Foundation

/// "Set an alarm for 7", then "change it to 8": alters what was already set instead of adding another.
enum Change {
    /// The last thing set, which "it" and "the time" refer to.
    enum Item: Equatable { case alarm(UUID), reminder(String), event(String) }

    private static let things = "(?:alarms?|timers?|reminders?|tasks?|meeting|event|appointment)"
    static func has(_ s: String, _ p: String) -> Bool { s.range(of: "\\b(?:\(p))\\b", options: [.regularExpression, .caseInsensitive]) != nil }

    static func matches(_ said: String) -> Bool {
        let verbs = "change|move|shift|reschedule|update|edit|push|bring|postpone|delay|switch|adjust|extend|make|set"
        let lead = #"^\W*(?:(?:no|actually|sorry|wait|please|ok|okay|and|can you|could you|jarvis|i mean|i meant)\W+)*"#
        func m(_ p: String) -> Bool { said.range(of: lead + "(?:" + p + ")", options: [.regularExpression, .caseInsensitive]) != nil }
        // Clearly about something already set, even when no time is given.
        if m("(?:change|move|shift|reschedule|update|edit|push|bring|postpone|delay|adjust|extend|switch) (?:the |my |its |that |this )?(?:\\S+ ){0,5}?(?:time|\(things))\\b(?! zone)") { return !has(said, "web ?site|page|section|headline|title") }
        guard hasTime(said) else { return false }
        if m("(?:\(verbs)) (?:it|that|this|the time)\\b") { return true }
        if m("(?:set|make) (?:the|my|that) (?:\\S+ ){0,3}?(?:alarm|timer|reminder) to\\b") { return true }
        if m("add \\S+(?: more)? (?:minutes?|hours?|seconds?) to (?:it|that|(?:the|my) (?:timer|alarm))\\b") { return true }
        // "No, 8", "actually 8:30", "I meant 8"
        return said.range(of: #"^\W*(?:(?:no|sorry|wait)\W+)*(?:no|actually|i meant?|sorry)\W+(?:(?:no|actually|i meant?|sorry|at|for|to|make it)\W+)*\d[\d: .]*(?:[ap]\.?m\.?)?\W*(?:tomorrow|today|instead)?\W*$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static let clock = #"(\d{1,2})(?:[:.](\d{2})| ([0-5]\d))?(?: ?([ap])\.?m\b\.?)?(?![\d:])(?! ?(?:more |extra )?(?:min|sec|hour|day|week|%|percent))"#
    /// Drops the old time, so "change my 7 am alarm to 8" and "from 7 to 8" only leave the new one.
    static func withoutOldTime(_ said: String) -> String {
        said.replacingOccurrences(of: "(?i)\\b\(clock)(?= ?(?:o'clock )?\(things))|\\bfrom \(clock)", with: "", options: .regularExpression)
    }
    static func oldTime(_ said: String) -> String? {
        said.range(of: "(?i)\\b\(clock)(?= ?(?:o'clock )?\(things))|\\bfrom \(clock)", options: .regularExpression).map { String(said[$0]).replacingOccurrences(of: "(?i)from ", with: "", options: .regularExpression) }
    }
    static func hasTime(_ said: String) -> Bool { newDate(said, from: Date().addingTimeInterval(86400)) != nil || When.duration(in: said) != nil || When.repeats(in: said) != .never }

    /// The new moment, worked out from the old one: "8" keeps the day and the half of the day.
    static func newDate(_ said: String, from old: Date, now: Date = Date()) -> Date? {
        let cal = Calendar.current
        var t = withoutOldTime(said).lowercased().replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: " o'clock", with: "")
        t = t.replacingOccurrences(of: #"\bnoon\b|\bmidday\b"#, with: "12 pm", options: .regularExpression).replacingOccurrences(of: #"\bmidnight\b"#, with: "12 am", options: .regularExpression)
        if let d = When.duration(in: t) {
            if has(t, "earlier|sooner|forward|before") { return later(old.addingTimeInterval(-d), now) }
            if has(t, "later|back|more|extra|add|extend|delay|postpone|by") { return old.addingTimeInterval(d) }
            if t.range(of: #"\b(in|after) (about )?\S+ "#, options: .regularExpression) != nil { return now.addingTimeInterval(d) }
            return nil
        }
        if has(t, "january|february|march|april|may|june|july|august|september|october|november|december|jan|feb|mar|apr|jun|jul|aug|sept?|oct|nov|dec") { return When.date(in: t, now: now, daytime: true) }

        var day: Date?
        if has(t, "tomorrow") { day = cal.date(byAdding: .day, value: 1, to: now) }
        else if has(t, "today|tonight|this (morning|afternoon|evening)") { day = now }
        else if let i = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"].firstIndex(where: { has(t, $0) }) {
            day = cal.nextDate(after: now, matching: DateComponents(weekday: i + 1), matchingPolicy: .nextTime)
        }
        let was = cal.dateComponents([.hour, .minute], from: old)
        var hour = was.hour!, minute = was.minute!
        // The last time said is the new one.
        let re = try! NSRegularExpression(pattern: "(?<![\\d:.])\(clock)", options: .caseInsensitive)
        if let m = re.matches(in: t, range: NSRange(t.startIndex..., in: t)).last {
            func g(_ i: Int) -> String? { Range(m.range(at: i), in: t).map { String(t[$0]) } }
            guard let h = Int(g(1)!), h < 24 else { return nil }
            minute = (g(2) ?? g(3)).flatMap(Int.init) ?? 0
            guard minute < 60 else { return nil }
            if let half = g(4) { hour = h % 12 + (half == "p" ? 12 : 0) }
            else if h == 0 || h > 12 { hour = h }
            else if has(t, "morning") { hour = h % 12 }
            else if has(t, "afternoon|evening|tonight|night") { hour = h % 12 + 12 }
            else { hour = [h % 12, h % 12 + 12].min { abs($0 * 60 + minute - was.hour! * 60 - was.minute!) < abs($1 * 60 + minute - was.hour! * 60 - was.minute!) }! }
        } else if day == nil { return nil }
        guard let d = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day ?? old) else { return nil }
        return day == nil ? later(d, now) : d > now ? d : nil
    }
    private static func later(_ d: Date, _ now: Date) -> Date {
        var x = d
        while x <= now { x = Calendar.current.date(byAdding: .day, value: 1, to: x)! }
        return x
    }
}

extension Actions {
    /// Lets a question be answered with just "8" or "7 am". Anything longer is a new command.
    func askTime(_ question: String, _ then: @escaping (String) async -> Outcome) -> Outcome {
        Outcome(question, follow: { said in
            guard said.split(separator: " ").count <= 7, Brain.quick(said) == nil || Change.matches(said), Change.hasTime(said) else { return nil }
            return await then(said)
        })
    }

    func change(_ said: String) async -> Outcome {
        let wantsAlarm = Change.has(said, "alarms?"), wantsTimer = Change.has(said, "timers?")
        let wantsReminder = Change.has(said, "reminders?|tasks?"), wantsEvent = Change.has(said, "meeting|event|appointment")
        if !wantsAlarm, !wantsTimer {
            if wantsReminder || !wantsEvent, case .reminder(let id)? = recent, let r = reminder(id) {
                var other = false   // Another reminder named out loud wins over the latest one.
                if wantsReminder, !named(r.title, in: said) { other = await anyNamed(said) }
                if !other { return await changeReminder(r, said) }
            }
            if wantsReminder {
                guard let r = await reminderNamed(in: said) else { return Outcome("Which reminder? Say, for example: change the reminder to call mum to 6 PM.") }
                return await changeReminder(r, said)
            }
            if case .event(let id)? = recent, let e = event(id) { return changeEvent(e, said) }
            if wantsEvent { return Outcome("I can only move an event I've just added. Open Calendar for the others.") }
        }
        var list = alarms.all
        if wantsAlarm || wantsTimer { list = list.filter { $0.isTimer == wantsTimer } }
        // "Set my alarm to 7" with none set means a new one.
        if list.isEmpty, wantsAlarm, Change.has(said, "set|make|put"), When.alarm(in: said) != nil { return setAlarm(said) }
        guard !list.isEmpty else { return Outcome(wantsTimer ? "You have no timers running." : wantsAlarm ? "You have no alarms set." : "There's nothing set for me to change.") }
        if let old = Change.oldTime(said) {
            func clock(_ d: Date) -> DateComponents { Calendar.current.dateComponents([.hour, .minute], from: d) }
            guard let hit = list.first(where: { a in Change.newDate(old, from: a.date).map { clock($0) == clock(a.date) } ?? false }) else { return Outcome("I can't find one at \(old.trimmingCharacters(in: .whitespaces)).") }
            return changeAlarm(hit, said)
        }
        if case .alarm(let id)? = recent, let a = list.first(where: { $0.id == id }) { return changeAlarm(a, said) }
        if list.count == 1 { return changeAlarm(list[0], said) }
        return Outcome("You have \(list.count): \(list.prefix(5).map(\.spoken).joined(separator: ", ")). Say, for example: change the 7 AM alarm to 8.")
    }

    private func changeAlarm(_ old: Alarm, _ said: String) -> Outcome {
        var a = old
        let word = a.isTimer ? "timer" : "alarm", repeats = When.repeats(in: said)
        if a.isTimer, let d = When.duration(in: said), !Change.has(said, "earlier|sooner|later|more|extra|add|extend|by") {
            a.date = Date().addingTimeInterval(d)   // "Make it ten minutes" starts again from now.
            if a.label.hasPrefix("Your ") { a.label = "Your \(When.spoken(d)) timer" }
        } else if let d = Change.newDate(said, from: a.date) {
            a.date = d
            if a.isTimer, a.label.hasPrefix("Your ") { a.label = "Your timer" }
        } else if repeats == .never, !Change.has(said, "only once|just once|once") {
            return askTime("What time should I change your \(word) to? It's set for \(a.spoken).") { [self] in changeAlarm(old, $0) }
        }
        if repeats != .never { a.repeats = repeats } else if Change.has(said, "only once|just once|once") { a.repeats = .never }
        if a.repeats == .weekdays, Calendar.current.isDateInWeekend(a.date) { a.date = Alarms.next(after: Date(), like: a) }
        alarms.remove([old.id]); alarms.add(a)
        recent = .alarm(a.id)
        return Outcome(a.isTimer ? "Changed. Your timer now has \(When.spoken(a.date.timeIntervalSinceNow.rounded())) left." : "Changed. Your alarm is now \(a.spoken).")
    }

    private func reminder(_ id: String) -> EKReminder? { (events.calendarItem(withIdentifier: id) as? EKReminder).flatMap { $0.isCompleted ? nil : $0 } }
    private func event(_ id: String) -> EKEvent? { events.event(withIdentifier: id) }
    private func named(_ title: String?, in said: String) -> Bool { title.map { !$0.isEmpty && said.localizedCaseInsensitiveContains($0) } ?? false }
    private func anyNamed(_ said: String) async -> Bool { await openReminders().contains { named($0.title, in: said) } }
    private func reminderNamed(in said: String) async -> EKReminder? {
        guard (try? await events.requestFullAccessToReminders()) == true else { return nil }
        let open = await openReminders()
        return open.filter { named($0.title, in: said) }.max { $0.title.count < $1.title.count } ?? (open.count == 1 ? open[0] : nil)
    }

    private func changeReminder(_ r: EKReminder, _ said: String) async -> Outcome {
        // The title may hold numbers of its own ("buy 5 apples"), so don't read a time from it.
        let words = said.replacingOccurrences(of: r.title ?? "", with: "", options: .caseInsensitive)
        let old = r.dueDateComponents.flatMap { Calendar.current.date(from: $0) }, repeats = When.repeats(in: words)
        guard let when = old.map({ Change.newDate(words, from: $0) }) ?? Change.newDate(words, from: Calendar.current.date(bySettingHour: 14, minute: 0, second: 0, of: Date())!) ?? (repeats != .never ? old : nil) else {
            return askTime("What time should I change \(r.title ?? "it") to?") { [self] in await changeReminder(r, $0) }
        }
        schedule(r, at: when, repeats: repeats)
        do { try events.save(r, commit: true) } catch { return Outcome("I couldn't change that reminder.") }
        recent = .reminder(r.calendarItemIdentifier); undo = .reminder(id: r.calendarItemIdentifier, title: r.title ?? "", new: false, due: old, done: false)
        return Outcome("Changed. I'll remind you \(Alarm(date: when, repeats: repeats).spoken): \(r.title ?? "").")
    }

    private func changeEvent(_ e: EKEvent, _ said: String) -> Outcome {
        guard let start = Change.newDate(said, from: e.startDate) else { return askTime("What time should I move \(e.title ?? "it") to?") { [self] in changeEvent(e, $0) } }
        let was = e.startDate!
        let length = e.endDate.timeIntervalSince(e.startDate)
        e.startDate = start; e.endDate = start.addingTimeInterval(length)
        do { try events.save(e, span: .thisEvent) } catch { return Outcome("I couldn't move that event.") }
        recent = e.eventIdentifier.map { .event($0) }; if let id = e.eventIdentifier { undo = .event(id: id, title: e.title ?? "", new: false, start: was) }
        return Outcome("Changed. \(e.title ?? "It") is now \(When.spoken(start)).")
    }

    func schedule(_ r: EKReminder, at when: Date, repeats: Alarm.Repeats) {
        r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: when)
        (r.alarms ?? []).forEach { r.removeAlarm($0) }
        r.addAlarm(EKAlarm(absoluteDate: when))
        guard repeats != .never else { return }   // An existing repeat stays as it is.
        (r.recurrenceRules ?? []).forEach { r.removeRecurrenceRule($0) }
        r.addRecurrenceRule(repeats == .daily ? EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)
            : EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, daysOfTheWeek: [.monday, .tuesday, .wednesday, .thursday, .friday].map { EKRecurrenceDayOfWeek($0) },
                               daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: nil))
    }
}
