import AppKit
import SwiftUI

/// The small floating wave at the top of the screen from when a request has been said until its answer is finished.
/// Clicks pass straight through it, and it never takes the keyboard.
@MainActor
final class Popup {
    static let shared = Popup()
    private static let size: CGFloat = 76
    private var panel: NSPanel?
    private var shownAt = Date.distantPast
    private var hiding: Task<Void, Never>?

    func set(_ working: Bool) { working ? show() : hide() }

    private func show() {
        hiding?.cancel(); hiding = nil
        guard panel == nil, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let s = Self.size, area = screen.visibleFrame   // Below the menu bar and the notch.
        let p = NSPanel(contentRect: NSRect(x: screen.frame.midX - s / 2, y: area.maxY - s - 4, width: s, height: s),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.level = .statusBar; p.ignoresMouseEvents = true; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.contentView = NSHostingView(rootView: WaveBubble())
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; p.animator().alphaValue = 1 }
        panel = p; shownAt = Date()
    }

    /// Stays for at least a second, so quick tasks don't just flicker.
    private func hide() {
        guard panel != nil, hiding == nil else { return }
        let wait = max(0, 1 - Date().timeIntervalSince(shownAt))
        hiding = Task {
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let p = panel else { return }
            panel = nil; hiding = nil
            await NSAnimationContext.runAnimationGroup { $0.duration = 0.25; p.animator().alphaValue = 0 }
            p.close()
        }
    }
    /// Keeps the popup out of Jarvis's own screenshots.
    func hideNow() -> Bool { let was = panel != nil && hiding == nil; hiding?.cancel(); hiding = nil; panel?.close(); panel = nil; return was }
}

struct WaveBubble: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { t in
            let time = t.date.timeIntervalSinceReferenceDate
            Canvas { g, size in
                let circle = CGRect(origin: .zero, size: size)
                g.fill(Path(ellipseIn: circle), with: .linearGradient(Gradient(colors: [Color(red: 0.07, green: 0.13, blue: 0.22), Color(red: 0.02, green: 0.04, blue: 0.09)]),
                                                                       startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                g.clip(to: Path(ellipseIn: circle))
                for (i, color) in [Color.blue, .cyan, .white].enumerated() {
                    let line = StrokeStyle(lineWidth: 2.6 - Double(i) * 0.6, lineCap: .round)
                    g.stroke(Self.wave(i, time: time, size: size), with: .color(color.opacity(0.95 - Double(i) * 0.1)), style: line)
                }
            }
            .frame(width: 54, height: 54)
            .overlay(Circle().strokeBorder(Color.cyan.opacity(0.55), lineWidth: 1))
            .shadow(color: .cyan.opacity(0.45), radius: 6)
            .offset(y: still ? 0 : sin(time * 1.8) * 3)   // Floats gently.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }

    /// One line, tallest in the middle and flat at the edges.
    private static func wave(_ i: Int, time: Double, size: CGSize) -> Path {
        let k = Double(i), swell = 0.75 + 0.25 * sin(time * 2.1 + k)
        let height = size.height * (0.24 - k * 0.05) * swell, turns = Double.pi * (2.4 + k * 0.7), shift = time * (3.2 + k * 1.3)
        var p = Path()
        for x in stride(from: 0.0, through: size.width, by: 1) {
            let u = x / size.width
            let y = size.height / 2 + sin(u * turns + shift) * height * sin(u * Double.pi)
            if x == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
        }
        return p
    }
}
