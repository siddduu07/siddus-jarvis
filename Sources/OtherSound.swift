import AudioToolbox
import CoreAudio
import Foundation

/// Videos, music and calls playing on this Mac, which the microphone hears too.
@MainActor
enum OtherSound {
    /// Short system sounds and speech helpers don't count.
    private static let ignored = #"^(systemsoundserverd|com\.apple\.(PowerChime|universalaccessd|CoreSpeech|assistantd|SiriNCService|accessibility\..*|audiomxd|mediaremoted|controlcenter|speech\..*))$"#

    /// True while another app is playing sound and the speakers aren't muted.
    static var playing: Bool {
        if let v = volume, v <= 0.001 || muted, savedVolume == nil { return false }
        return !apps.isEmpty
    }
    static var apps: [String] {
        var a = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard number(id, kAudioProcessPropertyIsRunningOutput) == 1, number(id, kAudioProcessPropertyPID) != UInt32(getpid()) else { return nil }
            var b = address(kAudioProcessPropertyBundleID), n = UInt32(MemoryLayout<CFString?>.size), name: Unmanaged<CFString>?
            guard AudioObjectGetPropertyData(id, &b, 0, nil, &n, &name) == noErr else { return "unknown" }
            let s = name?.takeRetainedValue() as String? ?? ""
            return s.range(of: ignored, options: .regularExpression) == nil ? s : nil
        }
    }

    // MARK: Turning it down while the user talks

    private static let key = "volumeBeforeListening"
    private static var savedVolume: Float? {
        get { UserDefaults.standard.object(forKey: key) as? Float }
        set { UserDefaults.standard.set(newValue, forKey: key) }   // Saved, so a crash can't leave the Mac quiet.
    }
    static func turnDown() {
        guard savedVolume == nil, playing, let v = volume, v > 0.05 else { return }
        savedVolume = v
        volume = v * 0.25
    }
    static func turnBackUp() {
        guard let old = savedVolume else { return }
        savedVolume = nil
        // Leave it alone if the user has changed the volume meanwhile.
        if let now = volume, abs(now - old * 0.25) < 0.04 { volume = old }
    }

    static var volume: Float? {
        get {
            var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput), v: Float = 0, n: UInt32 = 4
            return AudioObjectGetPropertyData(output, &a, 0, nil, &n, &v) == noErr ? v : nil
        }
        set {
            guard var v = newValue else { return }
            var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
            AudioObjectSetPropertyData(output, &a, 0, nil, 4, &v)
        }
    }
    private static var muted: Bool { number(output, kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput) == 1 }
    private static var output: AudioObjectID { number(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice) ?? 0 }
    private static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static func number(_ id: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var a = address(s, scope), v: UInt32 = 0, n: UInt32 = 4
        return AudioObjectGetPropertyData(id, &a, 0, nil, &n, &v) == noErr ? v : nil
    }
}
