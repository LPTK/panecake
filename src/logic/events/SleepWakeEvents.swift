import Cocoa

class SleepWakeEvents {
    private static let lock = NSLock()
    private static var screenIsLocked = false
    private static var screensAreAsleep = false

    /// background thumbnail captures are pointless while nobody can see the screen, and the burst of window
    /// events around sleep/wake/unlock is exactly when they pile up; the switcher recaptures everything on open
    static var screenIsUnavailable: Bool {
        lock.lock()
        defer { lock.unlock() }
        return screenIsLocked || screensAreAsleep
    }

    static func observe() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(handleWake), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(handleScreensDidSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(handleScreensDidWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        // delivered immediately: by default, distributed notifications wait until the app is active, which it rarely is
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(handleScreenLocked), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil, suspensionBehavior: .deliverImmediately)
        distributed.addObserver(self, selector: #selector(handleScreenUnlocked), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, suspensionBehavior: .deliverImmediately)
        // seed the state in case the app (re)starts while already locked, so we don't capture-storm until the first unlock
        if let dict = CGSessionCopyCurrentDictionary() as? [String: Any], (dict["CGSSessionScreenIsLocked"] as? Bool) == true {
            setScreenIsLocked(true)
        }
    }

    @objc private static func handleWake(_ notification: Notification) {
        Logger.info { "" }
        reEnableAllTaps()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { reEnableAllTaps() }
    }

    @objc private static func handleScreensDidSleep(_ notification: Notification) {
        setScreensAreAsleep(true)
    }

    @objc private static func handleScreensDidWake(_ notification: Notification) {
        setScreensAreAsleep(false)
        // display sleep, like system sleep, suspends our event taps long enough for macOS to disable them with
        // kCGEventTapDisabledByTimeout; we re-enable them on resume (#5723)
        handleWake(notification)
    }

    @objc private static func handleScreenLocked(_ notification: Notification) {
        setScreenIsLocked(true)
    }

    @objc private static func handleScreenUnlocked(_ notification: Notification) {
        setScreenIsLocked(false)
        // a locked/idle screen can let macOS disable our event taps (kCGEventTapDisabledByTimeout); re-enable on unlock (#5723)
        reEnableAllTaps()
    }

    private static func setScreensAreAsleep(_ value: Bool) {
        Logger.info { "screensAreAsleep:\(value)" }
        lock.lock()
        screensAreAsleep = value
        lock.unlock()
    }

    private static func setScreenIsLocked(_ value: Bool) {
        Logger.info { "screenIsLocked:\(value)" }
        lock.lock()
        screenIsLocked = value
        lock.unlock()
    }

    private static func reEnableAllTaps() {
        TrackpadEvents.reEnableTapIfNeeded()
        ScrollwheelEvents.reEnableTapIfNeeded()
        KeyboardEvents.reEnableTapIfNeeded()
        CursorEvents.reEnableTapIfNeeded()
    }
}
