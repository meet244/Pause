import AppKit
import Combine
import PauseCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var model: AppModel!
    private var statusItem: StatusItemController!
    private var warning: WarningPanelController!
    private var overlay: BreakOverlayController!
    private let pill = NudgePillController()
    private var settingsWindow: SettingsWindowController!
    private var welcome: WelcomeWindowController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = AppModel()
        statusItem = StatusItemController(model: model)
        warning = WarningPanelController(model: model)
        overlay = BreakOverlayController(model: model)
        model.onNudge = { [pill] kind in pill.show(kind) }
        settingsWindow = SettingsWindowController(model: model)
        model.onOpenSettings = { [weak self] in self?.settingsWindow.show() }
        welcome = WelcomeWindowController(model: model)
        model.start()
        welcome.showIfNeeded()
        if let raw = LaunchArgs.string("openSettings"), let section = SettingsSection(rawValue: raw) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.settingsWindow.show(section: section) }
        }
        if let name = LaunchArgs.string("previewNudge"), let kind = NudgeKind(rawValue: name) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.model.previewNudge(kind) }
        }
        if LaunchArgs.bool("showPopover") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.statusItem.togglePopover() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.saveStats()
    }
}

/// Owns the break scheduler and everything feeding it; the UI observes this.
@MainActor
final class AppModel: ObservableObject {
    static let settingsKey = "settings"
    static let statsURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Pause/stats.json")

    @Published var settings: PauseSettings {
        didSet { settingsChanged(from: oldValue) }
    }
    @Published private(set) var status: SchedulerStatus
    @Published private(set) var stats: StatsStore
    @Published private(set) var currentStretch: TimeInterval = 0
    @Published private(set) var snoozesLeftToday: Int?
    @Published private(set) var canSnooze = true
    @Published private(set) var now = Date()

    /// UI hooks, set by the window controllers.
    var onNudge: ((NudgeKind) -> Void)?

    /// Camera posture checks.
    let posture = PostureCoach()
    private var postureClock = PostureCheckClock()
    /// The "check due, waiting" reason is logged once per wait.
    private var loggedCheckWait = false
    var onOpenSettings: (() -> Void)?

    private var scheduler: BreakScheduler
    private var nudges = NudgeScheduler()
    private let idle = IdleMonitor()
    private let smart = SmartPauseMonitor()
    private var timer: Timer?
    private var started = false
    private var watchers = Set<String>()
    private var lastSave = Date()
    /// What was last written to disk, so an unchanged minute isn't saved again.
    private var savedStats: StatsStore?
    private var lastTick = Date()
    /// Keeps macOS from napping Pause, so the break timer never runs late.
    private var activity: NSObjectProtocol?

    init() {
        var loaded = PauseSettings()
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey),
           let decoded = try? JSONDecoder().decode(PauseSettings.self, from: data) {
            loaded = decoded
        }
        let debug = LaunchArgs.int("debugWorkSeconds")
        if debug > 0 { loaded.debugWorkSeconds = debug }
        // Match what macOS actually has, in case the login item was removed in System Settings.
        loaded.launchAtLogin = LoginItem.isEnabled
        settings = loaded
        var store = StatsStore.load(from: Self.statsURL)
        store.prune(keepingDays: 30, now: Date())
        stats = store
        scheduler = BreakScheduler(settings: loaded, now: Date())
        status = scheduler.status
        publish()
    }

    func start() {
        // The big posture panel never opens over a break, the "almost time" pop-up, a call or a pause.
        posture.mayInterrupt = { [weak self] in
            guard let self else { return false }
            return self.postureCoachActive && self.scheduler.nudgesAllowed && self.smart.reason == nil
        }
        // "Later" puts the next check off for a while.
        posture.onLater = { [weak self] in self?.postureClock.nobodySeen() }
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Pause keeps the break timer on time")
        started = true
        scheduleNextTick()
    }

    /// Views that count up from the clock (the menu bar panel) ask for once-a-second ticks while open.
    func setWatching(_ id: String, _ on: Bool) {
        if on { watchers.insert(id) } else { watchers.remove(id) }
        scheduleNextTick()
    }

    /// One-shot timer: once a second near a break or on one, every few seconds otherwise.
    private func scheduleNextTick() {
        guard started else { return }
        timer?.invalidate()
        let interval = TickPlan.interval(for: scheduler.status, warningSeconds: settings.warningSeconds,
                                         watching: !watchers.isEmpty, now: Date())
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // Generous tolerance lets macOS batch the wake-ups; countdowns redraw on their own exact seconds.
        // Ticks aimed at a menu bar minute change stay tight; regular ones can drift a little.
        timer.tolerance = interval >= TickPlan.slow ? 1 : interval.truncatingRemainder(dividingBy: 1) != 0 ? 0.1 : 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: - Derived

    var todayKey: String { StatsStore.key(for: now) }
    var today: DayStats { stats.day(todayKey) }

    func score(for key: String) -> ScreenScore {
        let isToday = key == todayKey
        return ScreenScore.compute(stats.day(key), currentStretch: isToday ? currentStretch : 0,
                                   interval: settings.workInterval)
    }

    var isHardcore: Bool { settings.strictness == .hardcore }

    /// The next break's length class, also while it's held by a call.
    var nextBreakKind: BreakKind { scheduler.nextKind }

    // MARK: - Loop

    private func tick() {
        let now = Date()
        let previousTick = lastTick
        lastTick = now
        let reason = smart.poll(settings: settings, cameraIsOurs: posture.cameraRecentlyOurs, now: now)
        let input = SchedulerInput(idleSeconds: idle.idleSeconds,
                                   screenLocked: idle.lockedOrAsleep,
                                   smartPause: reason,
                                   videoPlaying: smart.videoPlaying,
                                   sleptSinceLastTick: idle.slept(since: previousTick),
                                   secondsSinceTyping: idle.secondsSinceTyping)
        let events = scheduler.tick(now: now, input: input)
        let active = scheduler.lastTickActiveSeconds
        if active != 0 {
            stats.modify(on: now) { $0.screenTime = max(0, $0.screenTime + active) }
        }
        // With camera checks on, they replace the timed "sit up straight" nudge.
        var nudgeSettings = settings
        if postureCoachActive { nudgeSettings.nudges[.posture]?.enabled = false }
        if let kind = nudges.tick(activeSeconds: active, settings: nudgeSettings, allowed: scheduler.nudgesAllowed) {
            showNudge(kind)
        }
        let checkAllowed = postureCoachActive && scheduler.nudgesAllowed && reason == nil
            && posture.activity == .idle && input.idleSeconds < 30
        if postureCoachActive, !checkAllowed, !loggedCheckWait,
           postureClock.secondsUntilNext(intervalMinutes: settings.postureCheckMinutes) <= Int(active) {
            loggedCheckWait = true
            let why = reason != nil ? "on hold (\(reason!.rawValue))"
                : posture.activity != .idle ? "camera busy"
                : input.idleSeconds >= 30 ? "no keyboard or mouse in the last 30 s"
                : "a break is close or on"
            PauseLog.write("posture: check due, waiting: \(why)")
        }
        if postureClock.tick(activeSeconds: active, intervalMinutes: settings.postureCheckMinutes,
                             allowed: checkAllowed) {
            loggedCheckWait = false
            PauseLog.write("posture: check starting")
            Task { await checkPosture() }
        }
        process(events, now: now)
        if now.timeIntervalSince(lastSave) >= 60 { saveStats() }
    }

    private func process(_ events: [SchedulerEvent], now: Date = Date()) {
        for event in events {
            switch event {
            case .breakStarted:
                playSound(Sounds.breakStart)
                posture.stopCorrection()
            case .warningStarted, .smartPauseStarted, .wentAway:
                posture.stopCorrection()
            case .breakCountdownFinished:
                playSound(Sounds.breakEnd)
            case .breakEnded(_, .interrupted, _):
                break   // a call started; the break comes back after it
            case let .breakEnded(_, reason, stretch):
                stats.modify(on: now) {
                    if reason == .completed { $0.breaksTaken += 1 } else { $0.breaksSkipped += 1 }
                    $0.recordStretch(stretch, interval: settings.workInterval)
                }
                nudges.resetAll()
                if reason == .completed, !settings.keepBreakUntilBack { playSound(Sounds.breakEnd) }
            case .snoozed:
                stats.modify(on: now) { $0.snoozes += 1 }
            case let .returned(natural, _, stretch):
                if natural {
                    stats.modify(on: now) {
                        $0.naturalBreaks += 1
                        $0.recordStretch(stretch, interval: settings.workInterval)
                    }
                    nudges.resetAll()
                }
            case .newDay:
                stats.prune(keepingDays: 30, now: now)
            default:
                break
            }
        }
        publish(now: now)
        scheduleNextTick()
    }

    private func publish(now: Date = Date()) {
        // Only touch what changed: every assignment wakes every view watching the model.
        let newStatus = scheduler.status
        // The clock moves with the status; on its own only where a view counts up from it (away)
        // or the break screen keeps its focus (on a break).
        let clockNeeded: Bool
        switch newStatus {
        case .away, .onBreak, .breakDone: clockNeeded = true
        default: clockNeeded = false
        }
        let newDay = !Calendar.current.isDate(self.now, inSameDayAs: now)
        if status != newStatus || clockNeeded || newDay { self.now = now }
        if status != newStatus { status = newStatus }
        if currentStretch != scheduler.currentStretch { currentStretch = scheduler.currentStretch }
        if snoozesLeftToday != scheduler.snoozesLeftToday { snoozesLeftToday = scheduler.snoozesLeftToday }
        if canSnooze != scheduler.canSnooze { canSnooze = scheduler.canSnooze }
    }

    // MARK: - Actions

    func startBreakNow() { process(scheduler.startBreakNow(now: Date())) }

    @discardableResult
    func snooze(minutes: Int) -> SnoozeResult {
        let (result, events) = scheduler.snooze(by: TimeInterval(minutes * 60), now: Date())
        process(events)
        return result
    }

    func skipBreak() { process(scheduler.skipBreak(now: Date())) }
    func emergencyExit() { process(scheduler.emergencyExit(now: Date())) }
    func finishBreak() { process(scheduler.finishBreak(now: Date())) }

    func pause(for duration: TimeInterval?) {
        posture.stopCorrection()
        let now = Date()
        process(scheduler.pause(until: duration.map { now.addingTimeInterval($0) }, now: now))
    }

    func pauseUntilTomorrow() {
        posture.stopCorrection()
        let cal = Calendar.current
        let tomorrow = cal.startOfDay(for: cal.date(byAdding: .day, value: 1, to: Date())!)
        process(scheduler.pause(until: tomorrow, now: Date()))
    }

    func resume() { process(scheduler.resume(now: Date())) }

    func previewNudge(_ kind: NudgeKind) { showNudge(kind) }

    // MARK: - Posture coach

    var postureCoachActive: Bool { settings.postureCoachEnabled && settings.postureBaseline != nil }

    /// Turning the coach on asks for camera access first.
    func setPostureCoach(_ on: Bool) async {
        guard on else {
            settings.postureCoachEnabled = false
            posture.stopCorrection()
            return
        }
        if await PostureCamera.requestAccess() {
            settings.postureCoachEnabled = true
            postureClock.reset()
            // Checks need a "sitting well" reference: take it now if there isn't one yet.
            if settings.postureBaseline == nil { await calibratePosture() }
        } else {
            posture.problem = "Camera access is off. Allow Pause in System Settings → Privacy & Security → Camera."
            settings.postureCoachEnabled = false
        }
    }

    /// Saves how you sit right now as your good posture.
    func calibratePosture() async {
        guard await PostureCamera.requestAccess() else {
            posture.problem = "Camera access is off. Allow Pause in System Settings → Privacy & Security → Camera."
            return
        }
        if let metrics = await posture.calibrate() {
            var s = settings
            s.postureBaseline = metrics
            // Calibrating also sets how close is too close, from where you're sitting now.
            if let minimum = PostureEvaluator.suggestedMinimumDistance(calibratedAt: metrics.distanceCm) {
                s.minScreenDistanceCm = minimum
            }
            settings = s
            postureClock.reset()
        }
    }

    /// One camera check now. Silent when posture is good; opens the live correction panel when it isn't.
    func checkPosture() async {
        guard let baseline = settings.postureBaseline else { return }
        guard await PostureCamera.requestAccess() else {
            posture.problem = "Camera access is off. Allow Pause in System Settings → Privacy & Security → Camera."
            return
        }
        // Don't take the camera from a call, and don't put a live mirror on a call that might be sharing the screen.
        // (A camera light from Pause's own check a moment ago doesn't count.)
        if !posture.cameraRecentlyOurs, MeetingDetector.cameraInUse() {
            PauseLog.write("posture: skipped, another app is using the camera")
            return
        }
        if MeetingDetector.micInUse() {
            PauseLog.write("posture: skipped, an app is recording from the microphone")
            return
        }
        let minDistance = settings.checkScreenDistance ? Double(settings.minScreenDistanceCm) : nil
        guard let verdict = await posture.check(baseline: baseline, sensitivity: settings.postureSensitivity,
                                                minDistance: minDistance)
        else {
            if posture.lastFoundNobody {
                // Typing or moving the mouse means you're here: the camera just missed you, so try again soon.
                // Only an untouched Mac backs off (twice as long each time).
                if idle.idleSeconds < 10 {
                    postureClock.retry(in: 60, intervalMinutes: settings.postureCheckMinutes)
                    PauseLog.write("posture: couldn't see you (you're active), trying again in 1 min")
                } else {
                    postureClock.nobodySeen()
                    PauseLog.write("posture: nobody in view, next check in "
                        + "\(postureClock.currentIntervalMinutes(base: settings.postureCheckMinutes)) min")
                }
            } else if posture.lastLookedAway {
                postureClock.retry(in: 60, intervalMinutes: settings.postureCheckMinutes)
                PauseLog.write("posture: looking at another screen, trying again in 1 min")
            } else {
                PauseLog.write("posture: no result (\(posture.problem ?? "camera busy"))")
            }
            return
        }
        PauseLog.write("posture: \(verdict.isGood ? "good" : "needs fixing: " + verdict.issues.map(\.rawValue).joined(separator: ", "))"
            + (posture.lastDistance.map { ", \(Int($0)) cm" } ?? ""))
        postureClock.personSeen()
        stats.modify(on: Date()) {
            $0.postureChecks += 1
            if verdict.isGood { $0.postureGood += 1 }
        }
        if !verdict.isGood {
            playSound(Sounds.nudge)   // the correction panel is already up
        }
    }


    func openSettings() { onOpenSettings?() }

    func resetToday() {
        stats.days[todayKey] = nil
        saveStats()
        publish()
    }

    func saveStats() {
        lastSave = Date()
        guard stats != savedStats else { return }
        if (try? stats.save(to: Self.statsURL)) != nil { savedStats = stats }
    }

    // MARK: - Helpers

    private func showNudge(_ kind: NudgeKind) {
        playSound(Sounds.nudge)
        onNudge?(kind)
    }

    private func playSound(_ name: String) {
        if settings.soundsEnabled { Sounds.play(name, volume: settings.soundVolume) }
    }

    private func settingsChanged(from old: PauseSettings) {
        guard settings != old else { return }
        var persisted = settings
        persisted.debugWorkSeconds = nil
        if let data = try? JSONEncoder().encode(persisted) {
            UserDefaults.standard.set(data, forKey: Self.settingsKey)
        }
        scheduler.settings = settings
        smart.invalidate()
        scheduleNextTick()
        if settings.launchAtLogin != old.launchAtLogin {
            do {
                try LoginItem.set(settings.launchAtLogin)
            } catch {
                // Couldn't change it: show the real state instead of a switch that lies.
                DispatchQueue.main.async { [weak self] in self?.settings.launchAtLogin = LoginItem.isEnabled }
            }
        }
        publish()
    }
}
