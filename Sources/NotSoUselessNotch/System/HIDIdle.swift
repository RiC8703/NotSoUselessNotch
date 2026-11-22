import Foundation
import IOKit

/// Seconds since the last input of any kind (keyboard, mouse, trackpad), from IOHIDSystem.
/// Unlike the CGEventSource key counters, this keeps updating while the screen is locked.
enum HIDIdle {
    static func seconds() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let value = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString,
                                                          kCFAllocatorDefault, 0)?.takeRetainedValue(),
              let number = value as? NSNumber else { return nil }
        return number.doubleValue / 1_000_000_000 // nanoseconds
    }
}
