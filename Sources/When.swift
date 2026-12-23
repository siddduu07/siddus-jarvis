import Foundation

/// Reads times out of what was actually said, rather than trusting the model with dates.
enum When {
    private static let words = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
                                "eight": 8, "nine": 9, "ten": 10, "fifteen": 15, "twenty": 20, "thirty": 30, "forty-five": 45, "sixty": 60, "ninety": 90]

    /// "1 hour and 30 minutes" -> 5400
    static func duration(in s: String) -> TimeInterval? {
        var t = s.lowercased().replacingOccurrences(of: "half an hour", with: "30 minutes")
            .replacingOccurrences(of: "an hour and a half", with: "90 minutes").replacingOccurrences(of: "a minute and a half", with: "90 seconds")
        t = t.replacingOccurrences(of: #"(\S+) and a half (hour|minute)s?"#, with: "$1 $2 30 half$2", options: .regularExpression)
        let num = "\\d+(?:\\.\\d+)?|" + words.keys.sorted { $0.count > $1.count }.joined(separator: "|")
        let re = try! NSRegularExpression(pattern: "\\b(\(num))[ -](halfhour|halfminute|second|sec|minute|min|hour|day)s?\\b")
        let units: [String: Double] = ["second": 1, "sec": 1, "minute": 60, "min": 60, "hour": 3600, "day": 86400, "halfhour": 60, "halfminute": 1]
        var total = 0.0
        for m in re.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
            let n = String(t[Range(m.range(at: 1), in: t)!]), u = String(t[Range(m.range(at: 2), in: t)!])
            total += (Double(n) ?? Double(words[n] ?? 0)) * (units[u] ?? 0)
        }
        return total > 0 ? total : nil
    }

    static func repeats(in s: String) -> Alarm.Repeats {
        func has(_ p: String) -> Bool { s.range(of: "\\b(?:\(p))\\b", options: [.regularExpression, .caseInsensitive]) != nil }
        return has("every ?day|daily|every (morning|evening|night)|each day") ? .daily : has("(every )?weekdays?|every week ?day") ? .weekdays : .never
    }

    /// "for 7" or "at 7:30", which the system date reader misses: the next time a clock shows that.
    private static func clock(in s: String, now: Date, daytime: Bool) -> Date? {
        let re = try! NSRegularExpression(pattern: "\\b(?:at|for|by) (\\d{1,2})(?:[:. ](\\d{2}))?(?: ?([ap])\\.?m\\b\\.?)?(?! ?(?:min|sec|hour|day|%|percent))", options: .caseInsensitive)
        guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        func g(_ i: Int) -> String? { Range(m.range(at: i), in: s).map { String(s[$0]) } }
        guard let h = g(1).flatMap(Int.init), h < 24 else { return nil }
        let min = g(2).flatMap(Int.init) ?? 0
        var hours: [Int] = g(3).map { [h % 12 + ($0.lowercased() == "p" ? 12 : 0)] } ?? (h == 0 || h > 12 ? [h] : [h % 12, h % 12 + 12])
        // For plans, a plain "5" means the afternoon; an alarm for 5 may well be early.
        if daytime, g(3) == nil, (1...7).contains(h) { hours = [h + 12] }
        let tomorrow = s.range(of: #"\btomorrow\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        if tomorrow { return Calendar.current.date(bySettingHour: hours[0], minute: min, second: 0, of: now.addingTimeInterval(86400)) }
        return hours.compactMap { Calendar.current.nextDate(after: now, matching: DateComponents(hour: $0, minute: min, second: 0), matchingPolicy: .nextTime) }.min()
    }

    static func date(in s: String, now: Date = Date(), daytime: Bool = false) -> Date? {
        if s.range(of: #"\b(in|after)\b"#, options: [.regularExpression, .caseInsensitive]) != nil,
           s.range(of: #"\b(in|after) (about )?(\d|a |an |one|two|three|four|five|six|seven|eight|nine|ten|fifteen|twenty|thirty|forty|sixty|half)"#, options: [.regularExpression, .caseInsensitive]) != nil,
           let d = duration(in: s) { return now.addingTimeInterval(d) }
        let det = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
        guard let d = det.firstMatch(in: s, range: NSRange(s.startIndex..., in: s))?.date else { return clock(in: s, now: now, daytime: daytime) }
        // "at 5" said in the evening means tomorrow.
        return d < now && now.timeIntervalSince(d) < 86400 ? Calendar.current.date(byAdding: .day, value: 1, to: d) : d
    }

    /// Removes the time and "remind me to" from a title: "call mum tomorrow at 5 pm" -> "call mum"
    static func strip(_ title: String) -> String {
        var t = title
        let det = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
        for m in det.matches(in: t, range: NSRange(t.startIndex..., in: t)).reversed() { t.removeSubrange(Range(m.range, in: t)!) }
        for p in [#"\b(in|after) (about )?(half an hour|an hour and a half|(\S+ )(and a half )?(second|minute|hour|day)s?)( and \S+ (second|minute|hour)s?)?\b"#,
                  #"^\W*(please )?(remind me|set a reminder|add a reminder|schedule|add|put|book|create|set|make)\b( to| about| that| for)?"#, #"^\W*(me )?(a |an )?(new )?(reminder|task|to-?do)\b( to| about| that| for|:)?"#, #"\b(every ?day|daily|every (morning|evening|night|weekday)|on weekdays|weekdays)\b"#, #"\b(to|on|in) (my |the )?(calendar|reminders?( list)?|tasks?( list)?|to-?dos?( list)?|shopping list)\b"#, #"\b(at|by) \d{1,2}([:.]\d{2})?( ?[ap]\.?m\.?)?(?!\w)( tomorrow| today)?"#, #"^\W*(to|a|an) "#, #"\b(on|at|for|by|this|next)\W*$"#] {
            t = t.replacingOccurrences(of: p, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return t.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,."))
    }

    static func spoken(_ d: Date) -> String {
        let cal = Calendar.current
        let time = d.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(d) { return "today at \(time)" }
        if cal.isDateInTomorrow(d) { return "tomorrow at \(time)" }
        return "\(d.formatted(.dateTime.weekday(.wide).day().month(.wide))) at \(time)"
    }
    static func spoken(_ s: TimeInterval) -> String {
        let f = DateComponentsFormatter(); f.unitsStyle = .full; f.allowedUnits = [.day, .hour, .minute, .second]
        return f.string(from: s) ?? "\(Int(s)) seconds"
    }
}
