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
        model.onWelcomeBack = { [pill] in pill.show(symbol: "sun.max.fill", text: Messages.welcomeBack, color: Theme.gold) }
        model.onPostureAdvice = { [pill] text in pill.showPosture(text) }
        settingsWindow = SettingsWindowController(model: model)
        model.onOpenSettings = { [weak self] in self?.settingsWindow.show() }
        welcome = WelcomeWindowController(model: model)
        model.start()
        welcome.showIfNeeded()
        if let raw = UserDefaults.standard.string(forKey: "openSettings"), let section = SettingsSection(rawValue: raw) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.settingsWindow.show(section: section) }
        }
        if let name = UserDefaults.standard.string(forKey: "previewNudge"), let kind = NudgeKind(rawValue: name) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.model.previewNudge(kind) }
        }
        if UserDefaults.standard.bool(forKey: "showPopover") {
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
    var onEvents: (([SchedulerEvent]) -> Void)?
    var onNudge: ((NudgeKind) -> Void)?
    var onWelcomeBack: (() -> Void)?
    /// Shows the posture card with this advice (from a camera check).
    var onPostureAdvice: ((String) -> Void)?

    /// Camera posture checks.
    let posture = PostureCoach()
    private var postureClock = PostureCheckClock()
    var onOpenSettings: (() -> Void)?

    private var scheduler: BreakScheduler
    private var nudges = NudgeScheduler()
    private let idle = IdleMonitor()
    private let smart = SmartPauseMonitor()
    private var timer: Timer?
    private var lastSave = Date()
    private var lastTick = Date()
    /// Keeps macOS from napping Pause, so the break timer never runs late.
    private var activity: NSObjectProtocol?

    init() {
        var loaded = PauseSettings()
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey),
           let decoded = try? JSONDecoder().decode(PauseSettings.self, from: data) {
            loaded = decoded
        }
        let debug = UserDefaults.standard.integer(forKey: "debugWorkSeconds")
        if debug > 0 { loaded.debugWorkSeconds = debug }
        settings = loaded
        var store = StatsStore.load(from: Self.statsURL)
        store.prune(keepingDays: 30, now: Date())
        stats = store
        scheduler = BreakScheduler(settings: loaded, now: Date())
        status = scheduler.status
        publish()
    }

    func start() {
        posture.willUseCamera = { [weak self] in self?.smart.ignoreCamera(for: 14) }
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Pause keeps the break timer on time")
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.1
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

    // MARK: - Loop

    private func tick() {
        let now = Date()
        let previousTick = lastTick
        lastTick = now
        let reason = smart.poll(settings: settings, now: now)
        let input = SchedulerInput(idleSeconds: idle.idleSeconds,
                                   screenLocked: idle.lockedOrAsleep,
                                   smartPause: reason,
                                   videoPlaying: smart.videoPlaying,
                                   sleptSinceLastTick: idle.slept(since: previousTick))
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
        if postureClock.tick(activeSeconds: active, intervalMinutes: settings.postureCheckMinutes,
                             allowed: checkAllowed) {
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
            case .breakCountdownFinished:
                playSound(Sounds.breakEnd)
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
                    onWelcomeBack?()
                }
            case .newDay:
                stats.prune(keepingDays: 30, now: now)
            default:
                break
            }
        }
        publish(now: now)
        if !events.isEmpty { onEvents?(events) }
    }

    private func publish(now: Date = Date()) {
        self.now = now
        status = scheduler.status
        currentStretch = scheduler.currentStretch
        snoozesLeftToday = scheduler.snoozesLeftToday
        canSnooze = scheduler.canSnooze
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
        let now = Date()
        process(scheduler.pause(until: duration.map { now.addingTimeInterval($0) }, now: now))
    }

    func pauseUntilTomorrow() {
        let cal = Calendar.current
        let tomorrow = cal.startOfDay(for: cal.date(byAdding: .day, value: 1, to: Date())!)
        process(scheduler.pause(until: tomorrow, now: Date()))
    }

    func resume() { process(scheduler.resume(now: Date())) }

    func previewNudge(_ kind: NudgeKind) { showNudge(kind) }

    // MARK: - Posture coach

    var postureCoachActive: Bool { settings.postureCoachEnabled && settings.postureBaseline != nil }

    /// Minutes between checks right now (longer after checks that found nobody).
    var postureIntervalNow: Int { postureClock.currentIntervalMinutes(base: settings.postureCheckMinutes) }

    /// Active screen time left until the next check.
    var postureSecondsUntilNext: Int { postureClock.secondsUntilNext(intervalMinutes: settings.postureCheckMinutes) }

    /// Turning the coach on asks for camera access first.
    func setPostureCoach(_ on: Bool) async {
        guard on else {
            settings.postureCoachEnabled = false
            return
        }
        if await PostureCamera.requestAccess() {
            settings.postureCoachEnabled = true
            postureClock.reset()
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
            settings.postureBaseline = metrics
            // Calibrating also sets how close is too close, from where you're sitting now.
            if let minimum = PostureEvaluator.suggestedMinimumDistance(calibratedAt: metrics.distanceCm) {
                settings.minScreenDistanceCm = minimum
            }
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
        // Don't take the camera from a call that's using it.
        guard !MeetingDetector.cameraInUse() else { return }
        let minDistance = settings.checkScreenDistance ? Double(settings.minScreenDistanceCm) : nil
        guard let verdict = await posture.check(baseline: baseline, sensitivity: settings.postureSensitivity,
                                                minDistance: minDistance)
        else {
            // Nobody in front of the camera: wait twice as long before the next check.
            if posture.lastFoundNobody { postureClock.nobodySeen() }
            return
        }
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
        try? stats.save(to: Self.statsURL)
        lastSave = Date()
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
        if settings.launchAtLogin != old.launchAtLogin {
            try? LoginItem.set(settings.launchAtLogin)
        }
        publish()
    }
}
