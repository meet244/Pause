import AppKit
import CoreAudio
import CoreMediaIO
import Darwin
import IOKit.pwr_mgt
import PauseCore

/// Keyboard/mouse idle time, screen lock and display sleep.
final class IdleMonitor {
    private(set) var screenLocked = false
    private(set) var displaysAsleep = false
    /// Last time macOS said it was going to sleep or had woken up.
    private var lastSleepEvent = Date.distantPast
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init() {
        let distributed = DistributedNotificationCenter.default()
        let workspace = NSWorkspace.shared.notificationCenter
        observe(distributed, "com.apple.screenIsLocked") { $0.screenLocked = true }
        observe(distributed, "com.apple.screenIsUnlocked") { $0.screenLocked = false }
        observe(workspace, NSWorkspace.screensDidSleepNotification.rawValue) { $0.displaysAsleep = true }
        observe(workspace, NSWorkspace.screensDidWakeNotification.rawValue) { $0.displaysAsleep = false }
        observe(workspace, NSWorkspace.willSleepNotification.rawValue) { $0.lastSleepEvent = Date() }
        observe(workspace, NSWorkspace.didWakeNotification.rawValue) { $0.lastSleepEvent = Date() }
    }

    deinit {
        for (center, token) in observers { center.removeObserver(token) }
    }

    private func observe(_ center: NotificationCenter, _ name: String, _ change: @escaping (IdleMonitor) -> Void) {
        let token = center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
            if let self { change(self) }
        }
        observers.append((center, token))
    }

    /// Seconds since the last keyboard, mouse or trackpad input.
    var idleSeconds: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// Seconds since the last key press.
    var secondsSinceTyping: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
    }

    var lockedOrAsleep: Bool { screenLocked || displaysAsleep }

    /// Whether the Mac slept (or woke) after `date`. A long timer gap without this is not sleep.
    func slept(since date: Date) -> Bool { lastSleepEvent >= date }
}

/// Camera and microphone "in use by any app" checks. No permission needed.
enum MeetingDetector {
    static func cameraInUse() -> Bool {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, &size) == 0,
              size > 0 else { return false }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, size, &used,
                                        &devices) == 0 else { return false }
        return devices.contains { device in
            var running: UInt32 = 0
            var runningSize: UInt32 = 0
            var runningAddress = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
            let status = CMIOObjectGetPropertyData(device, &runningAddress, 0, nil,
                                                   UInt32(MemoryLayout<UInt32>.size), &runningSize, &running)
            return status == 0 && running != 0
        }
    }

    /// Whether an app is recording from a microphone. Asks per app (macOS 14.2+), so music playing
    /// through a headset with a mic doesn't count; older macOS falls back to "any input device running".
    static func micInUse() -> Bool {
        if #available(macOS 14.2, *) { return appIsRecording() }
        return inputDeviceRunning()
    }

    @available(macOS 14.2, *)
    private static func appIsRecording() -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == 0,
              size > 0 else { return false }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size,
                                         &processes) == 0 else { return false }
        let own = getpid()
        var name = [CChar](repeating: 0, count: 256)
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        return processes.contains { process in
            var running: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            var runningAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningInput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectGetPropertyData(process, &runningAddress, 0, nil, &runningSize, &running) == 0,
                  running != 0 else { return false }
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            var pidAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectGetPropertyData(process, &pidAddress, 0, nil, &pidSize, &pid) == 0,
                  pid > 0, pid != own else { return false }
            // System services (and anything whose path can't be read) never count as a call.
            let pathOK = proc_pidpath(pid, &path, UInt32(path.count)) > 0
            let nameOK = proc_name(pid, &name, UInt32(name.count)) > 0
            return DetectionRules.isAppRecording(executablePath: pathOK ? String(cString: path) : nil,
                                                 name: nameOK ? String(cString: name) : "")
        }
    }

    private static func inputDeviceRunning() -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == 0
        else { return false }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size,
                                         &devices) == 0 else { return false }
        return devices.contains { device in
            var inputAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain)
            var streamsSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &inputAddress, 0, nil, &streamsSize) == 0,
                  streamsSize > 0 else { return false }
            var running: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            var runningAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            return AudioObjectGetPropertyData(device, &runningAddress, 0, nil, &runningSize, &running) == 0
                && running != 0
        }
    }
}

/// Names of every running process (no permission needed).
enum ScreenShareDetector {
    static func runningProcessNames() -> Set<String> {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) * 2)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { return [] }
        var names = Set<String>()
        var buffer = [CChar](repeating: 0, count: 256)
        for pid in pids.prefix(Int(filled)) where pid > 0 {
            if proc_name(pid, &buffer, UInt32(buffer.count)) > 0 {
                names.insert(String(cString: buffer))
            }
        }
        return names
    }
}

/// Power assertions, used to spot video playback in the front app.
enum VideoDetector {
    static func assertions() -> [PowerAssertion] {
        var unmanaged: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess,
              let byProcess = unmanaged?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        return byProcess.flatMap { pid, list in
            list.map {
                PowerAssertion(pid: pid.int32Value,
                               processName: $0["Process Name"] as? String ?? "",
                               type: $0["AssertType"] as? String ?? "",
                               onBehalfOf: ($0["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value)
            }
        }
    }
}

/// Decides whether breaks should be held right now. Polls at most every 5 seconds.
final class SmartPauseMonitor {
    static let pollInterval: TimeInterval = 5
    private(set) var reason: SmartPauseReason?
    /// Checked on every poll, even with the video smart pause off: watching isn't being away.
    private(set) var videoPlaying = false
    private var lastPoll = Date.distantPast
    /// A short burst of mic use (dictation, voice apps) isn't a call.
    private var mic = MicSteadiness()

    /// `cameraIsOurs`: Pause's own posture camera is on (or just went off). That isn't a meeting.
    func poll(settings: PauseSettings, cameraIsOurs: Bool, now: Date = Date()) -> SmartPauseReason? {
        // A "meeting" from a poll a moment ago may have been our own camera: check again right away.
        if cameraIsOurs, reason == .meeting { lastPoll = .distantPast }
        // A little early is fine: with 5-second ticks a strict check would skip every other poll.
        guard now.timeIntervalSince(lastPoll) >= Self.pollInterval - 1 else { return reason }
        lastPoll = now
        videoPlaying = Self.frontAppIsPlayingVideo()
        let micOn = settings.pauseForMeetings && settings.meetingTrigger == .cameraOrMic && MeetingDetector.micInUse()
        let micCall = mic.update(micOn: micOn, now: now)
        reason = Self.currentReason(settings: settings, videoPlaying: videoPlaying, micCall: micCall,
                                    ignoreCamera: cameraIsOurs)
        return reason
    }

    /// Forces a fresh check on the next poll (e.g. after settings change).
    func invalidate() { lastPoll = .distantPast }

    static func frontAppIsPlayingVideo() -> Bool {
        DetectionRules.isVideoPlaying(VideoDetector.assertions(),
                                      frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                                      ownPID: getpid())
    }

    /// `micCall`: the mic has been on long enough to be a call (nil = just check whether it's on now).
    static func currentReason(settings: PauseSettings, videoPlaying: Bool? = nil, micCall: Bool? = nil,
                              ignoreCamera: Bool = false) -> SmartPauseReason? {
        if settings.pauseForMeetings {
            if !ignoreCamera, MeetingDetector.cameraInUse() { return .meeting }
            if settings.meetingTrigger == .cameraOrMic, micCall ?? MeetingDetector.micInUse() { return .meeting }
        }
        if settings.pauseForScreenSharing,
           DetectionRules.isScreenSharing(runningProcessNames: ScreenShareDetector.runningProcessNames()) {
            return .screenSharing
        }
        if settings.pauseForVideo, videoPlaying ?? frontAppIsPlayingVideo() {
            return .video
        }
        return nil
    }
}

/// `Pause --probe`: prints what the detectors see, once a second for 5 seconds.
enum Probe {
    static func run() {
        let idle = IdleMonitor()
        var settings = PauseSettings()
        settings.pauseForVideo = true
        settings.meetingTrigger = .cameraOrMic
        for _ in 0..<5 {
            let names = ScreenShareDetector.runningProcessNames()
            let front = NSWorkspace.shared.frontmostApplication
            print(String(format: "idle %.1fs", idle.idleSeconds),
                  "locked:", idle.lockedOrAsleep,
                  "camera:", MeetingDetector.cameraInUse(),
                  "mic:", MeetingDetector.micInUse(),
                  "sharing:", DetectionRules.isScreenSharing(runningProcessNames: names),
                  "video:", DetectionRules.isVideoPlaying(VideoDetector.assertions(),
                                                          frontmostPID: front?.processIdentifier, ownPID: getpid()),
                  "front:", front?.localizedName ?? "-",
                  "processes:", names.count,
                  "reason:", SmartPauseMonitor.currentReason(settings: settings).map(\.rawValue) ?? "nil")
            RunLoop.main.run(until: Date().addingTimeInterval(1))
        }
    }
}
