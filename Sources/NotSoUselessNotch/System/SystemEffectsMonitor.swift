import AppKit
import CoreAudio
import AudioToolbox

/// Notices the *effects* of media/system keys (volume, mute, brightness, player state), so
/// TypingDetector can tell "pressed a media key" apart from "typing the password". We can't see
/// the keys themselves while locked, but we can see what they changed.
final class SystemEffectsMonitor {
    private(set) var lastChange = Date.distantPast

    private var lastVolume: Float32?
    private var lastMute: UInt32?
    private var lastBrightness: Float?

    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private let getBrightness: GetBrightnessFn? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW),
              let sym = dlsym(handle, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(sym, to: GetBrightnessFn.self)
    }()

    /// Call when a player reports a change (play/pause/next keys act through the player).
    func noteExternalChange(_ what: String) {
        lastChange = Date()
    }

    /// Cheap enough to call on every 40 ms tick.
    func poll(now: Date = Date()) {
        let volume = Self.outputVolume()
        let mute = Self.outputMute()
        var brightness: Float?
        if let getBrightness {
            var value: Float = 0
            if getBrightness(CGMainDisplayID(), &value) == 0 { brightness = value }
        }

        if changed(lastVolume, volume) || changed(lastMute, mute) || changed(lastBrightness, brightness) {
            lastChange = now
        }
        lastVolume = volume
        lastMute = mute
        lastBrightness = brightness
    }

    private func changed<T: Equatable>(_ old: T?, _ new: T?) -> Bool {
        guard let old, let new else { return false }
        return old != new
    }

    // MARK: Core Audio

    private static func defaultOutputDevice() -> AudioDeviceID? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr ? device : nil
    }

    private static func outputVolume() -> Float32? {
        guard let device = defaultOutputDevice() else { return nil }
        var volume = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr ? volume : nil
    }

    private static func outputMute() -> UInt32? {
        guard let device = defaultOutputDevice() else { return nil }
        var mute = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &mute) == noErr ? mute : nil
    }
}
