import AppKit
import CoreAudio
import AudioToolbox

/// Output volume / mute (Core Audio) and built-in display brightness (DisplayServices, private).
/// Polls while something is showing it, so changes from the keyboard show up too.
final class SystemControls: ObservableObject {
    @Published private(set) var volume: Float = 0
    @Published private(set) var muted = false
    @Published private(set) var brightness: Float?
    @Published private(set) var outputName = ""

    private var timer: Timer?
    private var users = 0

    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let displayServices = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private let getBrightnessFn: GetBrightnessFn? = dlsym(SystemControls.displayServices, "DisplayServicesGetBrightness")
        .map { unsafeBitCast($0, to: GetBrightnessFn.self) }
    private let setBrightnessFn: SetBrightnessFn? = dlsym(SystemControls.displayServices, "DisplayServicesSetBrightness")
        .map { unsafeBitCast($0, to: SetBrightnessFn.self) }

    // MARK: Watching

    /// Call when a view showing these values appears / disappears.
    func beginWatching() {
        users += 1
        guard timer == nil else { return }
        read()
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in self?.read() }
    }

    func endWatching() {
        users = max(users - 1, 0)
        if users == 0 { timer?.invalidate(); timer = nil }
    }

    private func read() {
        if let device = Self.defaultOutput() {
            if let v = Self.getFloat(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume), v != volume { volume = v }
            if let m = Self.getUInt32(device, kAudioDevicePropertyMute).map({ $0 != 0 }), m != muted { muted = m }
            let name = Self.deviceName(device) ?? ""
            if name != outputName { outputName = name }
        }
        if let getBrightnessFn {
            var value: Float = 0
            if getBrightnessFn(CGMainDisplayID(), &value) == 0, value != brightness { brightness = value }
        }
    }

    // MARK: Setting

    func setVolume(_ value: Float) {
        guard let device = Self.defaultOutput() else { return }
        var v = min(max(value, 0), 1)
        var address = Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        volume = v
        if muted, v > 0 { setMuted(false) }
    }

    func setMuted(_ on: Bool) {
        guard let device = Self.defaultOutput() else { return }
        var m: UInt32 = on ? 1 : 0
        var address = Self.address(kAudioDevicePropertyMute)
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m)
        muted = on
    }

    func setBrightness(_ value: Float) {
        guard let setBrightnessFn else { return }
        let v = min(max(value, 0), 1)
        _ = setBrightnessFn(CGMainDisplayID(), v)
        brightness = v
    }

    // MARK: Core Audio helpers

    static func defaultOutput() -> AudioDeviceID? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let ok = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr
        return ok && device != 0 ? device : nil
    }

    static func deviceName(_ device: AudioDeviceID) -> String? {
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr, let name else { return nil }
        return name.takeRetainedValue() as String
    }

    static func isBluetooth(_ device: AudioDeviceID) -> Bool {
        var transport = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr else { return false }
        return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func getFloat(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> Float? {
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        var address = address(selector)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func getUInt32(_ device: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = address(selector)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }
}
