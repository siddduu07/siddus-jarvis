import AppKit

/// Alarms and timers. Saved, so they survive a restart of the app or the Mac.
struct Alarm: Codable, Identifiable {
    enum Repeats: String, Codable { case never, daily, weekdays }
    var id = UUID()
    var date: Date
    var repeats = Repeats.never
    var label = ""
    var isTimer = false

    var spoken: String {
        let time = date.formatted(date: .omitted, time: .shortened)
        switch repeats { case .daily: return "every day at \(time)"; case .weekdays: return "weekdays at \(time)"; case .never: return When.spoken(date) }
    }
}

@MainActor
final class Alarms: ObservableObject {
    @Published private(set) var ringing: Alarm?
    var onRing: (String) -> Void = { _ in }
    private(set) var all: [Alarm] = []
    private var timer: Timer?
    private var bell: Timer?
    private let key = "alarms"

    func load() {
        all = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Alarm].self, from: $0) } ?? []
        check()
    }
    func add(_ a: Alarm) { all.append(a); save() }
    func remove(_ ids: Set<UUID>) { all.removeAll { ids.contains($0.id) }; save() }

    private func save() {
        all.sort { $0.date < $1.date }
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: key)
        timer?.invalidate()
        guard let next = all.first else { return }
        let t = Timer(fire: next.date, interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Rings whatever is due. Also called when the Mac wakes, since nothing can ring while it sleeps.
    func check(now: Date = Date()) {
        let due = all.filter { $0.date <= now }
        all.removeAll { $0.date <= now }
        all += due.filter { $0.repeats != .never }.map { var a = $0; a.date = Self.next(after: now, like: a); return a }
        save()
        guard let a = due.last else { return }
        let name = a.label.isEmpty ? (a.isTimer ? "Your timer" : "Your \(a.date.formatted(date: .omitted, time: .shortened)) alarm") : a.label
        if now.timeIntervalSince(a.date) > 600 { onRing("\(name) went off while your Mac was asleep or switched off."); return }
        ring(a)
        onRing(a.isTimer ? "\(name) is done. Say stop." : "\(name). Say stop, or snooze.")
    }

    static func next(after now: Date, like a: Alarm) -> Date {
        let cal = Calendar.current
        var d = a.date
        repeat { d = cal.date(byAdding: .day, value: 1, to: d)! } while d <= now || (a.repeats == .weekdays && cal.isDateInWeekend(d))
        return d
    }

    private func ring(_ a: Alarm) {
        ringing = a
        let started = Date()
        NSSound(named: "Glass")?.play()
        bell?.invalidate()
        // Rings with gaps, so "stop" can be heard. Gives up after five minutes.
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if Date().timeIntervalSince(started) > 300 { self?.stop() } else { Chime.play() } }
        }
        RunLoop.main.add(t, forMode: .common)
        bell = t
    }
    func stop() { bell?.invalidate(); bell = nil; ringing = nil }
    func snooze() {
        guard var a = ringing else { return }
        stop()
        a.id = UUID(); a.repeats = .never; a.date = Date().addingTimeInterval(9 * 60)
        add(a)
    }
}

/// The loud ping.
@MainActor
enum Chime {
    private static let sound = Bundle.main.url(forResource: "ping", withExtension: "wav").flatMap { NSSound(contentsOf: $0, byReference: false) } ?? NSSound(named: "Ping")
    static func play() { sound?.stop(); sound?.play() }
}
