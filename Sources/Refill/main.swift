import AppKit

MainActor.assumeIsolated {
    #if REFILL_TESTING
    if TestRun.start() { return }
    #endif
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
