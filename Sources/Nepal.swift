import Foundation

/// Nepali (Bikram Sambat) dates, festivals and other Nepal references.
struct NepaliDate: Equatable {
    var year: Int, month: Int, day: Int
    static let months = ["Baisakh", "Jestha", "Ashadh", "Shrawan", "Bhadra", "Ashwin", "Kartik", "Mangsir", "Poush", "Magh", "Falgun", "Chaitra"]
    /// Spellings, including how speech recognition may write them.
    static let spellings = ["bais?h?akh|vaishakh?|baishak|boishakh", "jestha|jeth|jyestha|jesth", "ashadh?|asar|asadh?|ashar|ashad", "shrawan|saun|sawan|srawan|shravan|sharwan", "bhadra|bhadau|bhadon", "ashwin|asoj|ashoj|aswin|asauj",
                            "kartik|karthik|kartick", "mangsir|mansir|mungsir|mangshir", "poush|paush|pous|pus", "magh|maagh", "falgun|phalgun|fagun|phagun", "chaitra|chait|chaita|chaitya"]

    /// Days in each month from 2000 BS, as days minus 29. No formula exists for these. Every year here
    /// is agreed by at least two of three published tables: nepali-datetime, bikram-sambat, nepali-date-converter.
    private static let table: [[Int]] = (
        "132321110102 223222101011 223321101011 232321110012 132321110102 223222101011 223321101011 " +
        "232321110012 222322011002 223222101011 223321101011 232321110012 222322011011 223222101011 " +
        "223321101011 232321110012 222322011011 223222101011 232321101011 232321110102 222322101011 " +
        "223222101011 232321110011 232321110102 222322101011 223222101011 232321110012 132321110102 " +
        "223222101011 223231101011 232321110012 132321110102 223222101011 223321101011 232321110012 " +
        "132322011002 223222101011 223321101011 232321110012 222322011011 223222101011 223321101011 " +
        "232321110012 222322011011 223222101011 232321101011 232321110012 222322101011 223222101011 " +
        "232321110011 232321110102 222322101011 223222101011 232321110011 232321110102 223222101011 " +
        "223231101011 232321110012 132321110102 223222101011 223321101011 232321110012 132322010102 " +
        "223222101011 223321101011 232321110012 222322011002 223222101011 223321101011 232321110012 " +
        "222322011011 223222101011 232321101011 232321110012 222322101011 223222101011 232321110011 " +
        "232321110102 222322101011 223222101011 232321110011 232321110102 223222101011 223222101011 " +
        "223221110111 232312110111 132321110111 223222110111 123312110111 132321110111 132321110111"
    ).split(separator: " ").map { $0.map { $0.wholeNumberValue! + 29 } }
    static let years = 2000..<(2000 + table.count)
    private static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    private static let start = calendar.date(from: DateComponents(year: 1943, month: 4, day: 14))!   // 1 Baisakh 2000

    static func days(in month: Int, of year: Int) -> Int? { years.contains(year) && (1...12).contains(month) ? table[year - 2000][month - 1] : nil }

    init?(year: Int, month: Int, day: Int) {
        guard let n = Self.days(in: month, of: year), (1...n).contains(day) else { return nil }
        (self.year, self.month, self.day) = (year, month, day)
    }
    /// From the calendar day a date falls on here.
    init?(_ date: Date, in local: Calendar = .current) {
        let c = local.dateComponents([.year, .month, .day], from: date)
        var left = Self.calendar.dateComponents([.day], from: Self.start, to: Self.calendar.date(from: DateComponents(year: c.year, month: c.month, day: c.day))!).day!
        guard left >= 0 else { return nil }
        for (i, row) in Self.table.enumerated() {
            let total = row.reduce(0, +)
            if left >= total { left -= total; continue }
            for (m, n) in row.enumerated() { if left < n { self.init(year: 2000 + i, month: m + 1, day: left + 1); return }; left -= n }
        }
        return nil
    }
    /// The start of that day here.
    var date: Date {
        let before = Self.table[..<(year - 2000)].reduce(0) { $0 + $1.reduce(0, +) } + Self.table[year - 2000][..<(month - 1)].reduce(0, +) + day - 1
        let d = Self.calendar.dateComponents([.year, .month, .day], from: Self.calendar.date(byAdding: .day, value: before, to: Self.start)!)
        return Calendar.current.date(from: DateComponents(year: d.year, month: d.month, day: d.day))!
    }
    var spoken: String { "\(day) \(Self.months[month - 1]) \(year)" }
}

struct Festival {
    enum When { case every(Int, Int); case on([String]) }   // A fixed Nepali month and day, or known English dates (first and last day).
    var name: String, pattern: String, when: When

    /// Moving festivals follow the moon, so only published dates are listed: the 2083 BS government holidays,
    /// from hamropatro.com/nepali-public-holidays/2083. Add a line's new dates when the next list comes out.
    static let all: [Festival] = [
        .init(name: "Nepali New Year", pattern: "nepali new year|naya barsha|new year in nepal", when: .every(1, 1)),
        .init(name: "Republic Day", pattern: "republic day|ganatantra", when: .every(2, 15)),
        .init(name: "Constitution Day", pattern: "constitution day|sambidhan", when: .every(6, 3)),
        .init(name: "Prithvi Jayanti", pattern: "prithvi jayanti|prithvi jayanthi|national unity day", when: .every(9, 27)),
        .init(name: "Maghe Sankranti", pattern: "maghe? sankranti", when: .every(10, 1)),
        .init(name: "Martyrs' Day", pattern: "martyrs'? ?day|sahid diwas", when: .every(10, 16)),
        .init(name: "Democracy Day", pattern: "democracy day|prajatantra", when: .every(11, 7)),
        .init(name: "Buddha Jayanti", pattern: "buddha (?:jayanti|purnima)", when: .on(["2026-05-01"])),
        .init(name: "Janai Purnima", pattern: "janai purnima|raksha ?bandhan|rakhi", when: .on(["2026-08-28"])),
        .init(name: "Gai Jatra", pattern: "gai ?jatra", when: .on(["2026-08-29"])),
        .init(name: "Krishna Janmashtami", pattern: "janmashtami|krishna ashtami|gaura", when: .on(["2026-09-04"])),
        .init(name: "Teej", pattern: "teej|haritalika", when: .on(["2026-09-14"])),
        .init(name: "Indra Jatra", pattern: "indra ?jatra", when: .on(["2026-09-25"])),
        .init(name: "Ghatasthapana", pattern: "ghatasthapana", when: .on(["2026-10-11"])),
        .init(name: "Vijaya Dashami", pattern: "vijaya dashami|dashain tika", when: .on(["2026-10-21"])),
        .init(name: "Dashain", pattern: "dash?ain|dasain|dashera|dussehra|dasai|dashai", when: .on(["2026-10-17", "2026-10-23"])),
        .init(name: "Laxmi Puja", pattern: "la(?:x|ksh)mi puja|diwali|deepawali", when: .on(["2026-11-08"])),
        .init(name: "Bhai Tika", pattern: "bhai ?(?:tika|dooj)", when: .on(["2026-11-11"])),
        .init(name: "Tihar", pattern: "tihar|tyohar|tiha", when: .on(["2026-11-08", "2026-11-12"])),
        .init(name: "Chhath", pattern: "chh?ath?(?: puja| parva)?", when: .on(["2026-11-15", "2026-11-16"])),
        .init(name: "Udhauli", pattern: "udhauli", when: .on(["2026-12-24"])),
        .init(name: "Tamu Lhosar", pattern: "tamu l?ho?sar", when: .on(["2026-12-30"])),
        .init(name: "Sonam Lhosar", pattern: "(?:sonam|gyalpo)? ?l?ho?sar", when: .on(["2027-02-07"])),
        .init(name: "Saraswati Puja", pattern: "saraswati puja|basanta panchami", when: .on(["2027-02-11"])),
        .init(name: "Maha Shivaratri", pattern: "shiv?a?ratri", when: .on(["2027-03-06"])),
        .init(name: "Holi", pattern: "holi|fagu purnima|phagu purnima", when: .on(["2027-03-21", "2027-03-22"])),
        .init(name: "Ghode Jatra", pattern: "ghode ?jatra", when: .on(["2027-04-06"])),
    ]

    private static func day(_ s: String) -> Date { let p = s.split(separator: "-").compactMap { Int($0) }; return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))! }
    /// First and last day: the coming one, or for moving festivals the last known one.
    func dates(from today: Date) -> (first: Date, last: Date)? {
        switch when {
        case .every(let m, let d):
            guard let now = NepaliDate(today) else { return nil }
            return [now.year, now.year + 1].compactMap { NepaliDate(year: $0, month: m, day: d)?.date }.first { $0 >= today }.map { ($0, $0) }
        case .on(let list): return (Self.day(list[0]), Self.day(list.last!))
        }
    }
}

enum Nepal {
    private static func has(_ s: String, _ p: String) -> Bool { s.range(of: "\\b(?:\(p))\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    private static let anyMonth = NepaliDate.spellings.joined(separator: "|")
    private static let money = ["dollars?|usd|bucks": "USD", "euros?": "EUR", "pounds?|sterling": "GBP", "yen": "JPY", "yuan|rmb": "CNY", "dirhams?": "AED", "riyals?": "SAR", "ringgits?": "MYR", "won": "KRW"]

    static func matches(_ s: String) -> Bool {
        if has(s, "remind|reminder|alarm|note|message|email|search|google|news|website|web ?site|play|calendar|open|weather") { return false }
        return kind(s) != nil
    }
    private enum Kind { case toNepali, toEnglish, festival(Festival), next, isHoliday, clock, money, emergency }
    private static func kind(_ s: String) -> Kind? {
        let nepali = has(s, "nepali|nepalese|nepal|bikram ?samb[aeu]t|bikram|b\\.?s\\.?|miti|gate")
        if nepali, has(s, "ambulance|police|fire brigade|fire department|emergency"), has(s, "number|call|phone") { return .emergency }
        if has(s, "nepali rupees?|nepalese rupees?|npr|in nepal|rupees|nepali (?:money|currency)|rate"), money.keys.contains(where: { has(s, $0) }), has(s, "how much|rate|price|convert|in|to|worth"), has(s, "nepali|nepalese|nepal|npr|rupees") { return .money }
        if has(s, "indian rupees?|inr|ic"), has(s, "nepali|nepalese|npr") { return .money }
        if has(s, "\(anyMonth)"), s.range(of: "(?i)\\b\\d{1,2}(?:st|nd|rd|th)?\\s+(?:of\\s+)?(?:\(anyMonth))\\b|\\b(?:\(anyMonth))\\s+\\d", options: .regularExpression) != nil { return .toEnglish }
        if has(s, "when|how (?:many days|long)|what (?:day|date)|days (?:until|till|to|left)|is it|date of"), let f = Festival.all.first(where: { has(s, $0.pattern) }) { return .festival(f) }
        if nepali, has(s, "next|coming|upcoming"), has(s, "holidays?|festivals?") { return .next }
        if nepali, has(s, "today|tomorrow"), has(s, "holiday|festival") { return .isHoliday }
        if has(s, "time"), has(s, "nepal|nepali|nepalese"), !has(s, "best time|time to visit|first time") { return .clock }
        if nepali, has(s, "january|february|march|april|may|june|july|august|september|october|november|december"), s.contains(where: \.isNumber), !has(s, "holiday|festival") { return .toNepali }
        if nepali, has(s, "date|day|miti|gate|convert|b\\.?s\\.?|bikram ?samb[aeu]t"), !has(s, "holiday|festival") { return .toNepali }
        return nil
    }

    static func answer(_ said: String, now: Date = Date()) async -> String? {
        let cal = Calendar.current, today = cal.startOfDay(for: now)
        func english(_ d: Date) -> String { d.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "en_GB"))) }
        func weekday(_ d: Date) -> String { d.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "en_GB"))) }
        func gap(_ d: Date) -> Int { cal.dateComponents([.day], from: today, to: d).day! }
        func away(_ d: Date) -> String { let n = gap(d); return n == 0 ? "today" : n == 1 ? "tomorrow" : "in \(n) days" }
        func both(_ d: Date) -> String { "\(weekday(d)), \(english(d))" + (NepaliDate(d).map { ", which is \($0.spoken)" } ?? "") }

        switch kind(said) {
        case nil: return nil
        case .emergency: return "In Nepal, call 100 for the police, 101 for the fire brigade and 102 for an ambulance."
        case .clock:
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.timeZone = TimeZone(identifier: "Asia/Kathmandu"); f.dateFormat = "h:mm a 'on' EEEE"
            return "In Nepal it's \(f.string(from: now))."
        case .toNepali:
            var day = today, name = "Today"
            if has(said, "tomorrow") { day = cal.date(byAdding: .day, value: 1, to: today)!; name = "Tomorrow" }
            else if has(said, "yesterday") { day = cal.date(byAdding: .day, value: -1, to: today)!; name = "Yesterday" }
            else if said.contains(where: \.isNumber) {
                let text = said.replacingOccurrences(of: #"(?i)(\d)(st|nd|rd|th)\b( of)?"#, with: "$1", options: .regularExpression)
                let det = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
                guard let d = det.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))?.date else { return "Say the English date with its month, for example: what's 15 August 1998 in Nepali?" }
                day = cal.startOfDay(for: d); name = english(d)
            }
            guard let n = NepaliDate(day) else { return "I can only convert dates from 1943 to 2034." }
            return name.first!.isNumber ? "\(name) is \(n.spoken), a \(weekday(day))." : "\(name) \(name == "Yesterday" ? "was" : "is") \(n.spoken), \(weekday(day)). In English that's \(english(day))."
        case .toEnglish:
            guard let m = NepaliDate.spellings.firstIndex(where: { has(said, $0) }), let r = said.range(of: "(?i)\\b(?:\(NepaliDate.spellings[m]))\\b", options: .regularExpression) else { return nil }
            func numbers(_ s: Substring) -> [Int] { s.split { !$0.isNumber }.compactMap { Int($0) } }
            let before = numbers(said[..<r.lowerBound]), after = numbers(said[r.upperBound...])
            let all = before + after
            guard let day = (before.last { $0 <= 32 }) ?? after.first(where: { $0 <= 32 }) else { return "Which day of \(NepaliDate.months[m])?" }
            let year = all.first { $0 >= 1900 } ?? NepaliDate(today)?.year ?? 0
            guard NepaliDate.years.contains(year) else { return "I can only convert Nepali years from 2000 to \(NepaliDate.years.last!)." }
            guard let n = NepaliDate(year: year, month: m + 1, day: day) else { return "\(NepaliDate.months[m]) \(year) only has \(NepaliDate.days(in: m + 1, of: year)!) days." }
            return "\(n.spoken) is \(weekday(n.date)), \(english(n.date))."
        case .festival(let f):
            guard let d = f.dates(from: today) else { return nil }
            if d.last < today { return "\(f.name) was on \(both(d.first)). I don't have its next date yet." }
            if d.first == d.last { return "\(f.name) is \(away(d.first)): \(both(d.first))." }
            return d.first <= today ? "\(f.name) is on now, until \(both(d.last))." : "\(f.name) starts \(away(d.first)): \(both(d.first)). It ends on \(weekday(d.last)), \(english(d.last))."
        case .next:
            let list = upcoming(today).prefix(3)
            return list.isEmpty ? nil : "Coming up in Nepal: " + list.map { "\($0.0.name) \(away($0.1)), on \($0.1.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "en_GB"))))" }.joined(separator: "; ") + "."
        case .isHoliday:
            let day = has(said, "tomorrow") ? cal.date(byAdding: .day, value: 1, to: today)! : today, word = has(said, "tomorrow") ? "Tomorrow" : "Today"
            let on = Festival.all.filter { f in f.dates(from: today).map { $0.first <= day && day <= $0.last } ?? false }.map(\.name)
            return on.isEmpty ? "I don't have a Nepali festival listed for \(word.lowercased())." : "\(word) is \(on.joined(separator: " and ")) in Nepal."
        case .money: return await convert(said, now: now)
        }
    }

    static func upcoming(_ today: Date) -> [(Festival, Date)] {
        Festival.all.compactMap { f in f.dates(from: today).flatMap { $0.first >= today ? (f, $0.first) : nil } }.sorted { $0.1 < $1.1 }
    }

    /// Official rates from Nepal Rastra Bank.
    private static func convert(_ said: String, now: Date) async -> String? {
        let amount = said.replacingOccurrences(of: ",", with: "").range(of: #"\d+(\.\d+)?"#, options: .regularExpression).flatMap { Double(said.replacingOccurrences(of: ",", with: "")[$0]) } ?? 1
        let code = has(said, "indian|inr") ? "INR" : money.first { has(said, $0.key) }?.value ?? "USD"
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        var c = URLComponents(string: "https://www.nrb.org.np/api/forex/v1/rates")!
        c.queryItems = ["page": "1", "per_page": "10", "from": f.string(from: now.addingTimeInterval(-6 * 86400)), "to": f.string(from: now)].map { URLQueryItem(name: $0.key, value: $0.value) }
        struct Reply: Decodable { struct Data: Decodable { var payload: [Day] }; struct Day: Decodable { var date: String; var rates: [Rate] }; struct Rate: Decodable { var currency: Currency; var buy: String; var sell: String }; struct Currency: Decodable { var iso3: String; var name: String; var unit: Int }; var data: Data }
        guard let (d, _) = try? await URLSession.shared.data(for: URLRequest(url: c.url!, timeoutInterval: 10)), let r = try? JSONDecoder().decode(Reply.self, from: d),
              let day = r.data.payload.max(by: { $0.date < $1.date }), let rate = day.rates.first(where: { $0.currency.iso3 == code }), let sell = Double(rate.sell) else { return "I couldn't get today's rate from Nepal Rastra Bank." }
        let each = sell / Double(rate.currency.unit)
        // "500 nepali rupees in dollars" goes the other way.
        let back = said.range(of: #"(?i)\d[\d,.]*\s*(nepali|nepalese|npr|rupees)"#, options: .regularExpression) != nil && !has(said, "indian")
        func n(_ x: Double) -> String { x.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US"))) }
        let name = ["USD": "US dollars", "EUR": "euros", "GBP": "British pounds", "INR": "Indian rupees", "JPY": "Japanese yen", "CNY": "Chinese yuan", "AED": "UAE dirhams", "SAR": "Saudi riyals", "MYR": "Malaysian ringgit", "KRW": "Korean won"][code] ?? rate.currency.name
        return (back ? "\(n(amount)) Nepali rupees is about \(n(amount / each)) \(name)" : "\(n(amount)) \(name) is about \(n(amount * each)) Nepali rupees") + ", at Nepal Rastra Bank's selling rate."
    }
}
