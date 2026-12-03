import AppKit

if UserDefaults.standard.bool(forKey: "poseProbe") {
    PoseProbe.run()
    exit(0)
}

if CommandLine.arguments.contains("--probe") {
    Probe.run()
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
