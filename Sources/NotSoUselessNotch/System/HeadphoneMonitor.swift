import Foundation
import CoreAudio

/// Headphones that just connected, with whatever battery levels macOS knows.
struct HeadphoneEvent: Equatable {
    var name: String
    var left: Int?
    var right: Int?
    var caseLevel: Int?
    /// Single-battery headphones (AirPods Max, most third-party ones).
    var main: Int?

    var symbol: String {
        let n = name.lowercased()
        if n.contains("airpods max") { return "airpodsmax" }
        if n.contains("airpods pro") { return "airpodspro" }
        if n.contains("airpods") { return "airpods" }
        return "headphones"
    }

    /// The lowest bud (or the single battery): what the ring shows.
    var headline: Int? {
        let buds = [left, right].compactMap { $0 }
        return buds.min() ?? main
    }
}

/// Notices Bluetooth headphones becoming the sound output (that's when AirPods "connect" in
/// practice) and reads their battery from system_profiler. No Bluetooth permission needed.
final class HeadphoneMonitor {
    var onConnect: ((HeadphoneEvent) -> Void)?
    private var lastDevice: AudioDeviceID?

    func start() {
        lastDevice = SystemControls.defaultOutput()
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
            self?.outputChanged()
        }
    }

    private func outputChanged() {
        guard let device = SystemControls.defaultOutput(), device != lastDevice else { return }
        lastDevice = device
        guard SystemControls.isBluetooth(device), let name = SystemControls.deviceName(device) else { return }
        Log.write("headphones: \(name) connected")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let event = Self.batteryInfo(for: name) ?? HeadphoneEvent(name: name)
            DispatchQueue.main.async { self?.onConnect?(event) }
        }
    }

    /// Battery levels from `system_profiler SPBluetoothDataType -json` (what About This Mac uses).
    private static func batteryInfo(for name: String) -> HeadphoneEvent? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = json["SPBluetoothDataType"] as? [[String: Any]] else { return nil }

        func level(_ info: [String: Any], _ key: String) -> Int? {
            (info[key] as? String).flatMap { Int($0.replacingOccurrences(of: "%", with: "")) }
        }
        let wanted = name.replacingOccurrences(of: "'", with: "’").lowercased()
        for controller in controllers {
            for section in ["device_connected", "device_not_connected"] {
                for entry in controller[section] as? [[String: Any]] ?? [] {
                    for (deviceName, value) in entry {
                        guard let info = value as? [String: Any],
                              deviceName.replacingOccurrences(of: "'", with: "’").lowercased() == wanted else { continue }
                        return HeadphoneEvent(name: name,
                                              left: level(info, "device_batteryLevelLeft"),
                                              right: level(info, "device_batteryLevelRight"),
                                              caseLevel: level(info, "device_batteryLevelCase"),
                                              main: level(info, "device_batteryLevelMain"))
                    }
                }
            }
        }
        return nil
    }
}
