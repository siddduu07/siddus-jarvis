import Combine
import ServiceManagement
import SwiftUI

struct JarvisApp: App {
    @NSApplicationDelegateAdaptor(Background.self) private var background
    var body: some Scene {
        Window("Siddu's Jarvis", id: "main") {
            ContentView(alarms: background.jarvis.actions.alarms).environmentObject(background.jarvis)
        }
        .defaultSize(width: 420, height: 640)
        .windowStyle(.hiddenTitleBar)
        MenuBarExtra { MenuItems(jarvis: background.jarvis, alarms: background.jarvis.actions.alarms) } label: { MenuIcon(jarvis: background.jarvis) }
    }
}

/// Keeps Jarvis alive with its window closed, and opens it at login.
@MainActor
final class Background: NSObject, NSApplicationDelegate {
    let jarvis = Assistant()
    private var activity: NSObjectProtocol?
    private var watching: AnyCancellable?

    func applicationDidFinishLaunching(_ n: Notification) {
        // Never two at once: the newer copy bows out.
        let me = ProcessInfo.processInfo.processIdentifier
        if NSRunningApplication.runningApplications(withBundleIdentifier: "local.jarvis.assistant").contains(where: { $0.processIdentifier < me && !$0.isTerminated }) { exit(0) }
        let atLogin = CommandLine.arguments.contains("--background")
        // Stops macOS slowing us down in the background. The Mac can still sleep.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Listening for the wake word")
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [jarvis] _ in
            MainActor.assumeIsolated { jarvis.wokeUp() }
        }
        if AlwaysOn.isOn, SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() }   // Replaced by AlwaysOn.
        watching = jarvis.$working.removeDuplicates().sink { working in MainActor.assumeIsolated { Popup.shared.set(working) } }
        jarvis.start()
        if atLogin { DispatchQueue.main.async { NSApp.windows.filter { $0.styleMask.contains(.titled) }.forEach { $0.close() } } }
        else { NSApp.activate() }
    }
    func applicationWillTerminate(_ n: Notification) { OtherSound.turnBackUp() }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
}

struct MenuIcon: View {
    @ObservedObject var jarvis: Assistant
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Image(systemName: jarvis.micOn ? "waveform.circle.fill" : "mic.slash.circle").accessibilityLabel("Siddu's Jarvis")
            .onChange(of: jarvis.showWindow) { openWindow(id: "main"); NSApp.activate() }
    }
}

struct MenuItems: View {
    @ObservedObject var jarvis: Assistant
    @ObservedObject var alarms: Alarms
    @Environment(\.openWindow) private var openWindow
    @State private var alwaysOn = AlwaysOn.isOn
    var body: some View {
        Section(alarms.all.isEmpty ? "No alarms set" : "Alarms") {
            ForEach(alarms.all) { a in Menu(a.title) { Button(a.isTimer ? "Cancel this timer" : "Cancel this alarm") { alarms.remove([a.id]) } } }
        }
        Divider()
        Button("Show window") { openWindow(id: "main"); NSApp.activate() }
        Button(jarvis.micOn ? "Turn microphone off" : "Turn microphone on") { jarvis.toggleMic() }
        Toggle("Always on", isOn: Binding(get: { alwaysOn }, set: { try? AlwaysOn.set($0); alwaysOn = AlwaysOn.isOn }))
        if jarvis.missed != nil { Button("That was me: do what I just said") { jarvis.thatWasMe() } }
        Menu("My voice") {
            Toggle("Only listen to my voice", isOn: $jarvis.onlyMyVoice).disabled(!jarvis.voiceSet)
            Button(jarvis.voiceSet ? "Set up my voice again" : "Set up my voice") { openWindow(id: "main"); NSApp.activate(); jarvis.startVoiceSetup() }
            Button("Forget my voice") { jarvis.forgetVoice() }.disabled(!jarvis.voiceSet)
        }
        Menu("Access") {
            Button("Ask for everything missing") { Task { await Access.askForMissing() } }
            Divider()
            ForEach(Access.allCases) { a in Button((a.granted ? "✓ " : "✗ ") + a.rawValue) { a.openSettings() } }
        }
        Divider()
        Button("Quit Siddu's Jarvis") { NSApp.terminate(nil) }
    }
}

struct ContentView: View {
    @EnvironmentObject var jarvis: Assistant
    @ObservedObject var alarms: Alarms
    @State private var typed = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 14) {
            Button { jarvis.tapOrb() } label: { Orb(state: jarvis.state, level: jarvis.level) }
                .buttonStyle(.plain).frame(width: 190, height: 190).padding(.top, 34)
                .help("Click to talk without saying “Jarvis”, or to stop me speaking")
                .accessibilityLabel("Talk to Jarvis")
            Text(jarvis.hearing.isEmpty ? jarvis.state.rawValue : jarvis.hearing)
                .font(.title3.weight(.medium)).multilineTextAlignment(.center).lineLimit(3).padding(.horizontal)
            if alarms.ringing != nil {
                HStack {
                    Button("Stop") { jarvis.submit("stop") }.buttonStyle(.borderedProminent)
                    Button("Snooze") { jarvis.submit("snooze") }.buttonStyle(.bordered)
                }.controlSize(.large)
            }
            if !alarms.all.isEmpty {
                VStack(spacing: 6) {
                    ForEach(alarms.all.prefix(4)) { a in
                        HStack(spacing: 10) {
                            Image(systemName: a.isTimer ? "timer" : "alarm.fill").foregroundStyle(.cyan)
                            Text(a.title).font(.callout.weight(.medium)).lineLimit(1)
                            Spacer()
                            Button { alarms.remove([a.id]) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                                .buttonStyle(.plain).help(a.isTimer ? "Cancel this timer" : "Cancel this alarm").accessibilityLabel("Cancel \(a.title)")
                        }
                    }
                    if alarms.all.count > 4 { Text("and \(alarms.all.count - 4) more, under the menu bar icon").font(.caption).foregroundStyle(.secondary) }
                }.padding(12).background(Color.cyan.opacity(0.1), in: RoundedRectangle(cornerRadius: 12)).padding(.horizontal, 18)
            }
            if let step = jarvis.setupStep {
                VStack(spacing: 8) {
                    Text("Read this aloud (\(step + 1) of \(Assistant.setupPhrases.count))").font(.callout).foregroundStyle(.secondary)
                    Text(Assistant.setupPhrases[step]).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                    Button("Cancel") { jarvis.cancelVoiceSetup() }
                }.padding(16).frame(maxWidth: .infinity).background(Color.cyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 12)).padding(.horizontal, 18)
            } else if !jarvis.voiceSet {
                Button("Set up “only my voice”") { jarvis.startVoiceSetup() }.buttonStyle(.bordered)
            } else {
                HStack(spacing: 12) {
                    Toggle("Only listen to my voice", isOn: $jarvis.onlyMyVoice).toggleStyle(.switch).controlSize(.small)
                    Spacer()
                    Button("Set up again") { jarvis.startVoiceSetup() }.controlSize(.small).help("Read five lines aloud so Jarvis knows your voice better")
                }.font(.callout).padding(.horizontal, 24)
            }
            if jarvis.missed != nil { Button("That was me") { jarvis.thatWasMe() }.buttonStyle(.borderedProminent) }
            if !jarvis.notice.isEmpty { Text(jarvis.notice).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 24) }
            if let p = jarvis.problem {
                Text(p).font(.callout).foregroundStyle(.orange).multilineTextAlignment(.center).padding(.horizontal, 24).textSelection(.enabled)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(jarvis.lines) { l in
                            Text(l.text).textSelection(.enabled).padding(.horizontal, 12).padding(.vertical, 8)
                                .background(l.mine ? Color.cyan.opacity(0.22) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                                .frame(maxWidth: .infinity, alignment: l.mine ? .trailing : .leading).id(l.id)
                        }
                    }.padding(.horizontal, 18)
                }
                .defaultScrollAnchor(.bottom, for: .sizeChanges)   // Keeps the newest reply in view.
                .onChange(of: jarvis.lines.count) { withAnimation { proxy.scrollTo(jarvis.lines.last?.id, anchor: .bottom) } }
            }
            HStack(spacing: 10) {
                Button { jarvis.toggleMic() } label: { Image(systemName: jarvis.micOn ? "mic.fill" : "mic.slash.fill").frame(width: 22) }
                    .buttonStyle(.plain).font(.title3).foregroundStyle(jarvis.micOn ? .cyan : .secondary)
                    .help(jarvis.micOn ? "Turn the microphone off" : "Turn the microphone on")
                    .accessibilityLabel(jarvis.micOn ? "Turn microphone off" : "Turn microphone on")
                TextField("Or type a command", text: $typed).textFieldStyle(.plain).focused($typing)
                    .onSubmit { jarvis.submit(typed); typed = "" }
                    .padding(10).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }.padding([.horizontal, .bottom], 18)
        }
        .frame(minWidth: 340, minHeight: 500)
        .background(Color(red: 0.03, green: 0.05, blue: 0.09))
        .preferredColorScheme(.dark)
    }
}

struct Orb: View {
    let state: Assistant.State
    let level: Float
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still || state == .off)) { t in
            let time = t.date.timeIntervalSinceReferenceDate
            Canvas { g, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2), r = size.width / 2 - 6
                let busy = state == .thinking ? 3.0 : state == .off ? 0 : 1.0
                let pulse = state == .speaking ? 0.5 + 0.5 * abs(sin(time * 7)) : state == .listening ? 0.35 + Double(level) * 0.65 : 0.25
                let tint = state == .off ? Color.gray : state == .thinking ? .orange : .cyan
                for (i, k) in [1.0, 0.84, 0.68].enumerated() {
                    let start = time * busy * (i % 2 == 0 ? 0.6 : -0.9) + Double(i)
                    for seg in 0..<3 {
                        var p = Path()
                        let a = start + Double(seg) * 2 * .pi / 3
                        p.addArc(center: c, radius: r * k, startAngle: .radians(a), endAngle: .radians(a + 1.5 - Double(i) * 0.25), clockwise: false)
                        g.stroke(p, with: .color(tint.opacity(0.85 - Double(i) * 0.2)), style: StrokeStyle(lineWidth: i == 0 ? 2 : 4, lineCap: .round))
                    }
                }
                let core = r * (0.28 + 0.22 * pulse)
                let box = CGRect(x: c.x - core * 1.5, y: c.y - core * 1.5, width: core * 3, height: core * 3)
                g.fill(Path(ellipseIn: box), with: .radialGradient(Gradient(colors: [.white.opacity(0.95), tint.opacity(0.7), tint.opacity(0)]), center: c, startRadius: 0, endRadius: core * 1.5))
            }
        }.contentShape(Circle())
    }
}
