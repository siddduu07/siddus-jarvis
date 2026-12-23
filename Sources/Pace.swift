import Foundation

/// How long to wait in silence before deciding a command is finished. Clear, complete commands
/// go at once; anything that may still be going on gets a full pause, so nobody is cut off.
@MainActor
enum Pace {
    static var building = false
    static func wait(after said: String) -> TimeInterval {
        func has(_ p: String) -> Bool { said.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
        if has(#"\b(and|or|to|the|a|an|for|of|in|at|on|with|my|is|by|from|about|that|saying|called|named|it's|um|uh|then|but|set|make|change)\W*$"#) { return 2.4 }
        if has(#"^\W*(yes|yeah|yep|no|nope|stop|cancel|snooze|thank you|thanks|that's all|goodbye|bye|brightness|the brightness|volume|the volume)( please| jarvis)?\W*$"#) { return 0.6 }
        if building, !Builder.asks(said) { return has(#"^\W*(you choose|you decide|skip|undo|i'm done|done|surprise me)\W*$"#) ? 0.7 : 1.8 }   // Descriptions come with pauses.
        guard let action = Brain.quick(said)?.action else { return 2.0 }
        if action == .adjust, has(#"\d\W*$"#) { return 1.4 }   // "Change it to 8"... "30".
        switch action {
        case .time, .volume, .media, .brightness, .adjust, .lock, .screenshot, .press_keys, .window, .battery, .bluetooth, .night_shift, .wifi, .list_alarms, .list_reminders, .open_site, .publish_site, .unpublish_site, .sleep, .restart, .shutdown: return 0.7
        case .history: return History.wish(said) == .change ? 1.4 : 1.0
        case .nepal: return has(#"\d\W*$"#) ? 1.6 : 1.0
        case .open_app, .open_website, .settings_page, .weather, .open_folder, .edit_site, .cancel_alarm: return 1.0
        case .alarm, .change_time, .play_song, .complete_reminder, .click: return 1.4
        case .make_site: return 2.4   // Usually a long description.
        default: return 2.0
        }
    }
}
