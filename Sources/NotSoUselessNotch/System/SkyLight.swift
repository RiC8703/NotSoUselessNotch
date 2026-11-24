import Foundation
import CoreGraphics
import ColorSync

/// Minimal bridge to the private SkyLight framework.
///
/// Everything is resolved at runtime with dlopen/dlsym so a missing symbol
/// degrades to "feature unavailable" instead of a crash.
final class SkyLight {
    static let shared = SkyLight()

    /// Space level just above the lock screen (lock screen itself sits at ~300).
    static let levelAboveLockScreen: Int32 = 400

    private typealias MainConnectionIDFn = @convention(c) () -> Int32
    private typealias SpaceCreateFn = @convention(c) (Int32, Int32, Int32) -> UInt64
    private typealias SpaceSetAbsoluteLevelFn = @convention(c) (Int32, UInt64, Int32) -> Int32
    // These two are void in practice: their "return value" is register garbage.
    private typealias ShowSpacesFn = @convention(c) (Int32, CFArray) -> Void
    private typealias SpaceAddWindowsAndRemoveFromSpacesFn = @convention(c) (Int32, UInt64, CFArray, Int32) -> Void
    private typealias CopySpacesForWindowsFn = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    private let mainConnectionID: MainConnectionIDFn?
    private let spaceCreate: SpaceCreateFn?
    private let spaceSetAbsoluteLevel: SpaceSetAbsoluteLevelFn?
    private let showSpaces: ShowSpacesFn?
    private let addWindows: SpaceAddWindowsAndRemoveFromSpacesFn?
    private let copySpacesForWindows: CopySpacesForWindowsFn?

    private var lockSpace: UInt64?

    let missingSymbols: [String]
    var isAvailable: Bool { missingSymbols.isEmpty }

    private init() {
        let path = "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight"
        let handle = dlopen(path, RTLD_NOW)
        if handle == nil {
            Log.write("dlopen SkyLight failed: \(String(cString: dlerror()))")
        }

        var missing: [String] = []
        func sym<T>(_ name: String, _ type: T.Type) -> T? {
            guard let handle, let ptr = dlsym(handle, name) else {
                missing.append(name)
                return nil
            }
            return unsafeBitCast(ptr, to: T.self)
        }

        mainConnectionID = sym("SLSMainConnectionID", MainConnectionIDFn.self)
        spaceCreate = sym("SLSSpaceCreate", SpaceCreateFn.self)
        spaceSetAbsoluteLevel = sym("SLSSpaceSetAbsoluteLevel", SpaceSetAbsoluteLevelFn.self)
        showSpaces = sym("SLSShowSpaces", ShowSpacesFn.self)
        addWindows = sym("SLSSpaceAddWindowsAndRemoveFromSpaces", SpaceAddWindowsAndRemoveFromSpacesFn.self)
        copySpacesForWindows = sym("SLSCopySpacesForWindows", CopySpacesForWindowsFn.self)
        missingSymbols = missing
    }

    /// Creates (once) a space that sits above the lock screen and shows it.
    @discardableResult
    func ensureLockSpace() -> UInt64? {
        if let lockSpace { return lockSpace }
        guard let mainConnectionID, let spaceCreate, let spaceSetAbsoluteLevel, let showSpaces else {
            return nil
        }
        let cid = mainConnectionID()
        let space = spaceCreate(cid, 1, 0)
        guard space != 0 else {
            Log.write("SLSSpaceCreate returned 0")
            return nil
        }
        let levelErr = spaceSetAbsoluteLevel(cid, space, Self.levelAboveLockScreen)
        showSpaces(cid, [NSNumber(value: space)] as CFArray)
        Log.write("lock space \(space) created (cid \(cid)), setLevel=\(levelErr)")
        lockSpace = space
        return space
    }

    /// Moves a window (by window number) into the above-lock-screen space.
    @discardableResult
    func moveToLockSpace(windowNumber: Int) -> Bool {
        guard let space = ensureLockSpace(), let mainConnectionID, let addWindows else { return false }
        let cid = mainConnectionID()
        Log.write("window \(windowNumber) spaces before move: \(spaces(forWindow: windowNumber))")
        addWindows(cid, space, [NSNumber(value: windowNumber)] as CFArray, 7)
        let spaces = spaces(forWindow: windowNumber)
        // Custom spaces aren't reported by SLSCopySpacesForWindows; the useful signal is
        // that the window has LEFT the normal desktop spaces (a plain window reports e.g. [19, 1]).
        Log.write("window \(windowNumber) normal spaces after move: \(spaces) (empty = moved into lock space \(space))")
        return spaces.isEmpty
    }

    /// Which spaces a window belongs to (mask 7 = all space types).
    func spaces(forWindow windowNumber: Int) -> [UInt64] {
        guard let mainConnectionID, let copySpacesForWindows,
              let result = copySpacesForWindows(mainConnectionID(), 7, [NSNumber(value: windowNumber)] as CFArray)
        else { return [] }
        let array = result.takeRetainedValue() as? [NSNumber] ?? []
        return array.map { $0.uint64Value }
    }

    private typealias CopyManagedDisplaySpacesFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private lazy var copyManagedDisplaySpaces: CopyManagedDisplaySpacesFn? = {
        let path = "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight"
        guard let handle = dlopen(path, RTLD_NOW), let ptr = dlsym(handle, "SLSCopyManagedDisplaySpaces") else { return nil }
        return unsafeBitCast(ptr, to: CopyManagedDisplaySpacesFn.self)
    }()

    /// Whether the display is showing a full-screen app's space right now (space type 4).
    /// With "Displays have separate Spaces" off, every display shares the "Main" entry.
    func isFullScreenSpace(onDisplay displayID: CGDirectDisplayID) -> Bool {
        guard let mainConnectionID, let copyManagedDisplaySpaces,
              let result = copyManagedDisplaySpaces(mainConnectionID()) else { return false }
        let displays = result.takeRetainedValue() as? [[String: Any]] ?? []
        let uuid = CGDisplayCreateUUIDFromDisplayID(displayID).map {
            CFUUIDCreateString(nil, $0.takeRetainedValue()) as String
        }
        let entry = displays.first { ($0["Display Identifier"] as? String) == uuid }
            ?? displays.first { ($0["Display Identifier"] as? String) == "Main" }
            ?? (displays.count == 1 ? displays.first : nil)
        let current = entry?["Current Space"] as? [String: Any]
        return (current?["type"] as? Int) == 4
    }
}
