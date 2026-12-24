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

    /// The time an alarm is for: "7", "seven thirty", "half past six tomorrow", "Monday at 7", "5 minutes".
    static func alarm(in said: String, now: Date = Date()) -> Date? {
        let cal = Calendar.current
        var t = said.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        func sub(_ p: String, _ r: String) { t = t.replacingOccurrences(of: p, with: r, options: .regularExpression) }
        func has(_ p: String) -> Bool { t.range(of: "\\b(?:\(p))\\b", options: .regularExpression) != nil }
        for (i, w) in ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"].enumerated() { sub("\\b\(w)\\b", "\(i + 1)") }
        sub(#"\b(twenty|thirty|forty|fifty)[ -]([1-9])\b"#, "$1$2")
        for (w, n) in ["fifteen": 15, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50] { for k in 0..<10 { sub("\\b\(w)\(k == 0 ? "" : String(k))\\b", "\(n + k)") } }
        sub(#" ?o'? ?clock"#, ""); sub(#"\b(\d{1,2}):? (?:o|oh|0) ?([1-9])\b"#, "$1:0$2")
        sub(#"\bhalf past (\d{1,2})\b"#, "$1:30"); sub(#"\b(?:a )?quarter past (\d{1,2})\b"#, "$1:15"); sub(#"\bhalf an hour\b"#, "30 minutes"); sub(#"\ban hour\b"#, "1 hour")
        for h in 1...12 { sub("\\b(?:a )?quarter to \(h)\\b", "\(h == 1 ? 12 : h - 1):45") }
        sub(#"\b(?:12 )?(?:noon|midday)\b"#, "12 pm"); sub(#"\b(?:12 )?midnight\b"#, "12 am")
        sub(#"\b(0?[1-9]|1\d|2[0-3])([0-5]\d)\b(?! ?(?:min|sec|hour))"#, "$1:$2")   // "730" is how 7:30 is often heard.
        if has("january|february|march|april|may|june|july|august|september|october|november|december") || t.range(of: #"\d(?:st|nd|rd|th)\b"#, options: .regularExpression) != nil { return date(in: said, now: now) }

        let re = try! NSRegularExpression(pattern: #"(\b(?:for|at|by|to|around|about|alarms?|up) )?\b(\d{1,2})(?:[:.]([0-5]\d)| ([0-5]\d))?(?: ?([ap])\.? ?m\b\.?)?(?![\d:])(?! ?(?:more |extra )?(?:min|sec|hour|day|week|alarm|%|percent))"#)
        let all = re.matches(in: t, range: NSRange(t.startIndex..., in: t))
        func g(_ m: NSTextCheckingResult, _ i: Int) -> String? { Range(m.range(at: i), in: t).map { String(t[$0]) } }
        guard let m = all.first(where: { g($0, 5) != nil }) ?? all.first(where: { g($0, 1) != nil }) ?? all.last else { return duration(in: t).map { now.addingTimeInterval($0) } }
        guard let h = g(m, 2).flatMap(Int.init), h < 24 else { return nil }
        let minute = (g(m, 3) ?? g(m, 4)).flatMap(Int.init) ?? 0
        let am = h % 12, pm = h % 12 + 12, hours: [Int]
        if let half = g(m, 5) { hours = [half == "p" ? pm : am] }
        else if h == 0 || h > 12 { hours = [h] }
        else if has("morning|dawn") || has("wake|waking|get up") && (4...11).contains(h) && !has("afternoon|evening|tonight|night|nap") { hours = [am] }
        else if has("night|tonight") { hours = [h == 12 || h <= 4 ? am : pm] }
        else if has("afternoon|evening") { hours = [pm] }
        else { hours = [am, pm] }
        func at(_ day: Date, _ hour: Int) -> Date { cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)! }
        // On another day a plain "7" means the morning, and "12" means noon.
        let plain = hours.count == 1 ? hours[0] : h == 12 ? 12 : am
        if has("day after tomorrow") { return at(cal.date(byAdding: .day, value: 2, to: now)!, plain) }
        if has("tomorrow") { return at(cal.date(byAdding: .day, value: 1, to: now)!, plain) }
        for (i, d) in ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"].enumerated() where has(d) {
            for k in 0...7 { let x = at(cal.date(byAdding: .day, value: k, to: now)!, plain); if cal.component(.weekday, from: x) == i + 1, x > now { return x } }
        }
        return hours.compactMap { cal.nextDate(after: now, matching: DateComponents(hour: $0, minute: minute, second: 0), matchingPolicy: .nextTime) }.min()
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
