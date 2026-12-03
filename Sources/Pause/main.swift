import AppKit

if CommandLine.arguments.contains("--probe") {
    Probe.run()
    exit(0)
}
print("Pause")
