import AppKit
import SwiftUI
import PauseCore

/// Opens (or brings forward) the Settings window.
@MainActor
final class SettingsWindowController {
    private let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) {
        self.model = model
    }

    func show(section: SettingsSection = .general) {
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let host = NSHostingController(rootView: SettingsView(selection: section).environmentObject(model))
        let window = NSWindow(contentViewController: host)
        window.title = "Pause Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.setContentSize(NSSize(width: 720, height: 540))
        window.isReleasedWhenClosed = false
        window.center()
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.window = nil }
        }
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, breaks, wellness, smartPause, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .breaks: return "Breaks"
        case .wellness: return "Wellness"
        case .smartPause: return "Smart pause"
        case .about: return "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .breaks: return "leaf.fill"
        case .wellness: return "heart.fill"
        case .smartPause: return "video.fill"
        case .about: return "info.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .general: return .gray
        case .breaks: return Theme.pink
        case .wellness: return Theme.mint
        case .smartPause: return Theme.sky
        case .about: return Theme.violet
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State var selection: SettingsSection

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selection) { section in
                Label {
                    Text(section.title).font(Theme.rounded(13.5, .medium))
                } icon: {
                    IconTile(symbol: section.symbol, color: section.color, size: 22)
                }
                .tag(section)
                .padding(.vertical, 3)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(190)
        } detail: {
            Group {
                switch selection {
                case .general: GeneralPane()
                case .breaks: BreaksPane()
                case .wellness: WellnessPane()
                case .smartPause: SmartPausePane()
                case .about: AboutPane()
                }
            }
            .formStyle(.grouped)
            .navigationTitle(selection.title)
        }
        .frame(minWidth: 680, minHeight: 500)
    }
}

// MARK: - Panes

private struct GeneralPane: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Start Pause when I log in", isOn: $model.settings.launchAtLogin)
                Picker("Menu bar shows", selection: $model.settings.menuBarShowsTime) {
                    Text("Icon and time left").tag(true)
                    Text("Icon only").tag(false)
                }
            }
            Section {
                Picker("Break strictness", selection: $model.settings.strictness) {
                    ForEach(Strictness.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(strictnessHelp)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Strictness")
            }
            Section {
                Toggle("Play sounds", isOn: $model.settings.soundsEnabled)
                LabeledContent("Volume") {
                    Slider(value: $model.settings.soundVolume, in: 0...1) { editing in
                        if !editing { Sounds.play(Sounds.breakStart, volume: model.settings.soundVolume) }
                    }
                    .frame(maxWidth: 220)
                }
                .disabled(!model.settings.soundsEnabled)
            } header: {
                Text("Sounds")
            }
        }
    }

    private var strictnessHelp: String {
        switch model.settings.strictness {
        case .casual: return "Snooze as often as you like and skip a break at any time."
        case .balanced: return "One snooze per break and three per day. Skip appears after 5 seconds."
        case .hardcore: return "No snoozing and no Skip button. In an emergency, hold Esc for 3 seconds."
        }
    }
}

private struct BreaksPane: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Picker("Work time between breaks", selection: $model.settings.workMinutes) {
                    ForEach([5, 10, 15, 20, 25, 30, 40, 45, 50, 60, 75, 90], id: \.self) { Text("\($0) minutes").tag($0) }
                }
                Picker("Short break length", selection: $model.settings.shortBreakSeconds) {
                    ForEach([10, 15, 20, 30, 45, 60, 90, 120, 180, 300], id: \.self) {
                        Text(Format.friendly(TimeInterval($0))).tag($0)
                    }
                }
                Picker("Warn me before a break", selection: $model.settings.warningSeconds) {
                    Text("Off").tag(0)
                    Text("30 seconds").tag(30)
                    Text("1 minute").tag(60)
                    Text("2 minutes").tag(120)
                }
            } header: {
                Text("Short breaks")
            } footer: {
                Text("The 20-20-20 rule: every 20 minutes, look at something 20 feet away for 20 seconds.")
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                Toggle("Take long breaks", isOn: $model.settings.longBreaksEnabled)
                Picker("Long break every", selection: $model.settings.longBreakEvery) {
                    ForEach(2...10, id: \.self) { Text("\($0) breaks").tag($0) }
                }
                .disabled(!model.settings.longBreaksEnabled)
                Picker("Long break length", selection: $model.settings.longBreakMinutes) {
                    ForEach([1, 2, 3, 5, 10, 15, 20, 30], id: \.self) { Text("\($0) minutes").tag($0) }
                }
                .disabled(!model.settings.longBreaksEnabled)
            } header: {
                Text("Long breaks")
            }
            Section {
                Toggle("Keep the break screen up until I press I'm back", isOn: $model.settings.keepBreakUntilBack)
                Button("Start a break now") { model.startBreakNow() }
            }
        }
    }
}

private struct WellnessPane: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                ForEach(NudgeKind.allCases, id: \.self) { kind in
                    NudgeRow(kind: kind, setting: binding(for: kind)) { model.previewNudge(kind) }
                }
            } header: {
                Text("Small reminders")
            } footer: {
                Text("Nudges appear at the top of the screen for a few seconds. They don't show during meetings, while paused, or right before a break.")
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            PostureCoachSection(coach: model.posture)
        }
    }

    private func binding(for kind: NudgeKind) -> Binding<NudgeSetting> {
        Binding(get: { model.settings.nudge(kind) }, set: { model.settings.nudges[kind] = $0 })
    }
}

private struct NudgeRow: View {
    let kind: NudgeKind
    @Binding var setting: NudgeSetting
    let preview: () -> Void

    var body: some View {
        let nudge = Messages.nudge(kind)
        HStack(spacing: 12) {
            IconTile(symbol: nudge.symbol, color: kind == .blink ? Theme.violet : kind == .posture ? Theme.mint : Theme.sky)
            VStack(alignment: .leading, spacing: 2) {
                Text(Messages.nudgeTitle(kind)).font(.body.weight(.medium))
                Text(nudge.text).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Picker("", selection: $setting.intervalMinutes) {
                ForEach([5, 10, 15, 20, 30, 45, 60, 90], id: \.self) { Text("Every \($0) min").tag($0) }
            }
            .labelsHidden()
            .frame(width: 130)
            .disabled(!setting.enabled)
            Button("Preview", action: preview)
            Toggle("", isOn: $setting.enabled).labelsHidden().toggleStyle(.switch)
        }
        .padding(.vertical, 4)
    }
}

private struct SmartPausePane: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                LabeledContent("Right now") {
                    Text(currentState).foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle("Meetings and calls", isOn: $model.settings.pauseForMeetings)
                Picker("Detect a meeting when", selection: $model.settings.meetingTrigger) {
                    Text("The camera is on").tag(MeetingTrigger.camera)
                    Text("The camera or microphone is on").tag(MeetingTrigger.cameraOrMic)
                }
                .disabled(!model.settings.pauseForMeetings)
                Toggle("Screen sharing or recording", isOn: $model.settings.pauseForScreenSharing)
                Toggle("Video playing in the front app", isOn: $model.settings.pauseForVideo)
            } header: {
                Text("Hold breaks while")
            } footer: {
                Text("The timer keeps running. When you're done, Pause waits 30 seconds, then shows the break.")
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                Picker("Treat me as away after", selection: $model.settings.idleThresholdMinutes) {
                    ForEach([1, 2, 3, 5, 10, 15, 30], id: \.self) { Text("\($0) min without input").tag($0) }
                }
                Toggle("Count time away as a break", isOn: $model.settings.countAwayAsBreak)
            } header: {
                Text("Stepping away")
            } footer: {
                Text("Locking your Mac or letting it sleep also counts as being away.")
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var currentState: String {
        switch model.status {
        case let .smartPaused(reason, _, _): return reason.headline
        case .away: return "You're away"
        case .paused: return "Paused by you"
        case .onBreak, .breakDone: return "On a break"
        case .working: return "Nothing detected, breaks are on"
        }
    }
}

private struct AboutPane: View {
    @EnvironmentObject var model: AppModel
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    AppGlyph(size: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Pause").font(Theme.rounded(22, .bold))
                        Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")")
                            .foregroundStyle(.secondary)
                        Text("Look away, blink, breathe. Your eyes will thank you.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
            }
            Section {
                LabeledContent("Stats are stored in") {
                    Text("~/Library/Application Support/Pause").foregroundStyle(.secondary).textSelection(.enabled)
                }
                Button("Reset today's stats…", role: .destructive) { confirmReset = true }
            }
            Section {
                Button("Quit Pause") { NSApp.terminate(nil) }
            }
        }
        .confirmationDialog("Reset today's stats?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { model.resetToday() }
        } message: {
            Text("Today's screen time, breaks and score will start from zero. This can't be undone.")
        }
    }
}

/// Camera posture checks: on/off, how often, how strict, calibrate, check now.
private struct PostureCoachSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var coach: PostureCoach

    var body: some View {
        Section {
            Toggle("Check my posture with the camera", isOn: Binding(
                get: { model.settings.postureCoachEnabled },
                set: { on in Task { await model.setPostureCoach(on) } }))
            Picker("Check every", selection: $model.settings.postureCheckMinutes) {
                ForEach([2, 5, 10, 15, 30], id: \.self) { Text("\($0) minutes").tag($0) }
            }
            .disabled(!model.settings.postureCoachEnabled)
            Picker("Sensitivity", selection: $model.settings.postureSensitivity) {
                ForEach(PostureSensitivity.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(!model.settings.postureCoachEnabled)
            Toggle("Warn me when I'm too close to the screen", isOn: $model.settings.checkScreenDistance)
                .disabled(!model.settings.postureCoachEnabled)
            Picker("Minimum distance", selection: $model.settings.minScreenDistanceCm) {
                ForEach([40, 45, 50, 55, 60, 65, 70], id: \.self) { Text("\($0) cm").tag($0) }
            }
            .disabled(!model.settings.postureCoachEnabled || !model.settings.checkScreenDistance)
            LabeledContent("Your good posture") {
                HStack(spacing: 10) {
                    Text(calibrationText).foregroundStyle(.secondary)
                    Button(coach.activity == .calibrating ? "Hold still…" : "Calibrate") {
                        Task { await model.calibratePosture() }
                    }
                    .disabled(coach.activity != .idle)
                }
            }
            LabeledContent("Last check") {
                HStack(spacing: 10) {
                    Text(lastCheckText).foregroundStyle(.secondary)
                    Button(coach.activity == .checking ? "Checking…" : "Check now") {
                        Task { await model.checkPosture() }
                    }
                    .disabled(coach.activity != .idle || model.settings.postureBaseline == nil)
                }
            }
            if model.postureCoachActive {
                LabeledContent("Next check") {
                    Text(nextCheckText).foregroundStyle(.secondary)
                }
            }
            if let problem = coach.problem {
                Text(problem)
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Posture coach")
        } footer: {
            Text("Every few minutes the camera turns on for about 2 seconds. Apple's on-device pose detector finds your eyes and shoulders, and Pause keeps only a few numbers about where they are, never a picture. Sit up straight, then click Calibrate. While this is on, it replaces the timed posture reminder. Checks only run while you're using the mouse or keyboard, and wait longer each time nobody is in view. Checks are silent when your posture is good. If anything is off, or you're too close, a panel opens and watches live until you've fixed it. Distance is an estimate from the space between your eyes (about 6.3 cm for most people).")
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var nextCheckText: String {
        let left = "in \(Format.friendly(TimeInterval(model.postureSecondsUntilNext))) of screen time"
        let interval = model.postureIntervalNow
        if interval > model.settings.postureCheckMinutes {
            return "\(left) (every \(interval) min while you're not in view)"
        }
        return left
    }

    private var calibrationText: String {
        if coach.activity == .calibrating { return "Sit up straight" }
        return model.settings.postureBaseline == nil ? "Not set yet" : "Saved"
    }

    private var lastCheckText: String {
        guard let verdict = coach.lastVerdict, let date = coach.lastCheck else { return "None yet" }
        let ago = Format.friendly(Date().timeIntervalSince(date))
        let distance = coach.lastDistance.map { ", \(Int($0.rounded())) cm" } ?? ""
        let what = verdict.isGood ? "Good (\(verdict.score))" : "\(verdict.issues.first!.advice) (\(verdict.score))"
        return "\(what)\(distance), \(ago) ago"
    }
}
