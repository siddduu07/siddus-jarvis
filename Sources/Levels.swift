import Foundation

/// Brightness and volume, including follow-ups such as "lower it more", "again" and "a bit higher".
enum Levels {
    enum Kind { case brightness, volume }

    private static func has(_ s: String, _ p: String) -> Bool { s.range(of: "\\b(?:\(p))\\b", options: [.regularExpression, .caseInsensitive]) != nil }

    /// "up", "down by 20", "to 40", "a bit more" -> the new level. `last` is the way it went before, for "more" and "again".
    static func target(_ said: String, now: Int, last: Int) -> Int? {
        let n = said.range(of: #"\d+"#, options: .regularExpression).flatMap { Int(said[$0]) }
        let up = has(said, "up|raise|increase|higher|brighter|brighten|louder|boost"), down = has(said, "down|lower|decrease|reduce|dim|dimmer|darker|quieter|softer|less")
        let way = up == down ? 0 : up ? 1 : -1
        let v: Int
        if let n, !has(said, "by") , way == 0 || has(said, "to|at") { v = n }
        else if has(said, "max|maximum|full|all the way") { v = way < 0 ? 0 : 100 }
        else if has(said, "min|minimum|lowest") { v = 0 }
        else if has(said, "half") { v = 50 }
        else {
            let go = way != 0 ? way : has(said, "more|again|further|keep going|too|another") ? last : 0
            guard go != 0 else { return nil }
            v = now + go * (n ?? (has(said, "a bit|a little|slightly|little|bit") ? 7 : has(said, "a lot|much|way") ? 30 : 15))
        }
        return max(0, min(100, v))
    }

    /// A command that says "brightness" itself.
    static func isBrightness(_ said: String) -> Bool {
        has(said, "brightness|brighter|brighten|dimmer|dim the screen|dim (?:it|my screen)|(?:screen|it) (?:a (?:bit|little) )?darker") && !has(said, "what|how|why|web ?site|page|settings") && target(said, now: 50, last: 0) != nil
    }

    /// "It" without a name: means whichever was changed last.
    static func isFollowUp(_ said: String) -> Bool {
        let s = said.trimmingCharacters(in: CharacterSet(charactersIn: " .?!,"))
        let filler = "(?:please|jarvis|now|even|still|just|no|ok|okay|and|yes|a|an|bit|little|lot|much|slightly|more|again|further|some|another|percent|%|by|to|at|it|that|once|time|level|the|\\d+%?|way|all|max|maximum|minimum|full|half)"
        let core = "(?:lower|raise|increase|decrease|reduce|higher|louder|quieter|softer|boost|less|more|again|keep going|(?:turn|bring|take|put|go|move) (?:it |that )?(?:back )?(?:up|down)|up|down|(?:set|make|put|change|turn) (?:it|that)(?: (?:higher|lower|louder|quieter))?)"
        return s.range(of: "^(?:\(filler)[ ,]+)*\(core)(?:[ ,]+(?:\(filler)|higher|lower|up|down))*$", options: [.regularExpression, .caseInsensitive]) != nil && target(s, now: 50, last: 1) != nil
    }
}

extension Actions {
    func brightness(_ said: String) -> Outcome {
        var from = 0
        let level = Control.brightness { now in
            from = Int((now * 100).rounded())
            return Float(Levels.target(said, now: from, last: self.levelWay) ?? from) / 100
        }
        guard let level else { return Outcome("I can't change this screen's brightness.") }
        let now = Int((level * 100).rounded())
        noteLevel(.brightness, from: from, to: now)
        if now == from, now >= 100 || now <= 5 { return Outcome(now <= 5 ? "Brightness is already at its lowest." : "Brightness is already at its highest.") }
        return Outcome("Brightness at \(now).")
    }
    func noteLevel(_ kind: Levels.Kind, from: Int, to: Int) {
        level = kind
        if to != from { undo = .level(brightness: kind == .brightness, from: from); levelWay = to > from ? 1 : -1 }
    }
    /// "Lower it more": repeats on whatever was last changed, or asks which.
    func adjust(_ said: String) async -> Outcome {
        switch level {
        case .brightness: return brightness(said)
        case .volume: return await volume(said.lowercased())
        case nil:
            guard Levels.target(said, now: 50, last: 0) != nil else { return Outcome(await brain.chat(said)) }
            return Outcome("The brightness or the volume?", follow: { [self] answer in
                if answer.range(of: #"\bbright"#, options: [.regularExpression, .caseInsensitive]) != nil { return brightness(said) }
                if answer.range(of: #"\b(volume|sound)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { return await volume(said.lowercased()) }
                return nil
            })
        }
    }
}
