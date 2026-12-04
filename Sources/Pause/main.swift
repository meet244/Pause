import AppKit

LaunchArgs.clearSaved()

if LaunchArgs.bool("poseProbe") {
    PoseProbe.run()
    exit(0)
}

if CommandLine.arguments.contains("--probe") {
    Probe.run()
    exit(0)
}

// Only one Pause at a time: a second copy would fight the first over breaks and stats.
let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
    .filter { $0.processIdentifier != getpid() }
if Bundle.main.bundleIdentifier != nil, !others.isEmpty {
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
