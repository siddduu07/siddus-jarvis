import AppKit

/// Control panel actions: settings pages, Bluetooth and Night Shift.
enum Settings {
    /// Spoken names of System Settings pages.
    static let pages: [(String, String)] = [
        ("wi-?fi|network|internet", "com.apple.wifi-settings-extension"), ("bluetooth", "com.apple.BluetoothSettings"),
        ("sound|audio|volume", "com.apple.Sound-Settings.extension"), ("displays?|screen|brightness|night shift", "com.apple.Displays-Settings.extension"),
        ("battery|power", "com.apple.Battery-Settings.extension"), ("notifications?", "com.apple.Notifications-Settings.extension"),
        ("focus|do not disturb", "com.apple.Focus-Settings.extension"), ("keyboard", "com.apple.Keyboard-Settings.extension"),
        ("mouse", "com.apple.Mouse-Settings.extension"), ("trackpad", "com.apple.Trackpad-Settings.extension"),
        ("wallpaper|background", "com.apple.Wallpaper-Settings.extension"), ("privacy|security|privacy and security", "com.apple.settings.PrivacySecurity.extension"),
        ("appearance|theme", "com.apple.Appearance-Settings.extension"), ("general", "com.apple.systempreferences.GeneralSettings"),
        ("(?:software )?updates?", "com.apple.Software-Update-Settings.extension"), ("storage", "com.apple.settings.Storage"),
        ("printers?", "com.apple.Print-Scan-Settings.extension"), ("accessibility", "com.apple.Accessibility-Settings.extension"),
        ("date|time|date and time", "com.apple.Date-Time-Settings.extension"), ("users?|accounts?", "com.apple.Users-Groups-Settings.extension"),
    ]
    static func page(_ name: String) -> URL? {
        pages.first { name.range(of: "^(?:\($0.0))$", options: [.regularExpression, .caseInsensitive]) != nil }.flatMap { URL(string: "x-apple.systempreferences:\($0.1)") }
    }

    // macOS has no public way to do these two, so they use the same private calls its own controls do.
    static func bluetooth(_ on: Bool) async -> Bool {
        typealias Set = @convention(c) (Int32) -> Void
        typealias Get = @convention(c) () -> Int32
        guard let h = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_NOW),
              let s = dlsym(h, "IOBluetoothPreferenceSetControllerPowerState"), let g = dlsym(h, "IOBluetoothPreferenceGetControllerPowerState") else { return false }
        unsafeBitCast(s, to: Set.self)(on ? 1 : 0)
        for _ in 0..<20 {
            if (unsafeBitCast(g, to: Get.self)() == 1) == on { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return false
    }

    static func nightShift(_ on: Bool) -> Bool {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW) != nil,
              let type = NSClassFromString("CBBlueLightClient") as? NSObject.Type else { return false }
        let client = type.init(), sel = NSSelectorFromString("setEnabled:")
        guard client.responds(to: sel), let imp = client.method(for: sel) else { return false }
        typealias Fn = @convention(c) (NSObject, Selector, Bool) -> Bool
        return unsafeBitCast(imp, to: Fn.self)(client, sel, on)
    }
}
