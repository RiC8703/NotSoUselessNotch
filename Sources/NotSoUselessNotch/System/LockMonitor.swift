import AppKit

/// Reports screen lock / unlock. Distributed notifications are instant; a 250 ms
/// poll of the CG session dictionary is the safety net if one is missed.
final class LockMonitor {
    private(set) var isLocked = false
    var onChange: ((Bool) -> Void)?
    private var timer: Timer?

    func start() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.update(true)
        }
        center.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            self?.update(false)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.update(Self.sessionIsLocked())
        }
        update(Self.sessionIsLocked())
    }

    private func update(_ locked: Bool) {
        guard locked != isLocked else { return }
        isLocked = locked
        Log.write("locked = \(locked)")
        onChange?(locked)
    }

    static func sessionIsLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (dict["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }
}
