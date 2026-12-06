import AppKit
import AVFoundation
import Combine
import SwiftUI
import PauseCore

/// Opens (or brings forward) the Settings window.
@MainActor
final class SettingsWindowController {
    private let model: AppModel
    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    init(model: AppModel) {
        self.model = model
    }

    func show(section: SettingsSection = .general) {
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let host = NSHostingController(rootView: SettingsView(selection: section)
            .environmentObject(SettingsModel(app: model))
            .environmentObject(model))
        let window = NSWindow(contentViewController: host)
        window.title = "Pause Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.setContentSize(NSSize(width: 720, height: 540))
        window.isReleasedWhenClosed = false
        window.center()
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                               object: window, queue: .main) { [weak self] _ in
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
    @EnvironmentObject var model: SettingsModel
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
    @EnvironmentObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Toggle("Start Pause when I log in", isOn: $model.settings.launchAtLogin)
                Picker("Menu bar shows", selection: $model.settings.menuBarStyle) {
                    ForEach(MenuBarStyle.allCases, id: \.self) { Text($0.title).tag($0) }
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
    @EnvironmentObject var model: SettingsModel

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
            }
        }
    }
}

private struct WellnessPane: View {
    @EnvironmentObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                ForEach(NudgeKind.allCases, id: \.self) { kind in
                    // With camera checks on, they replace the timed posture reminder.
                    NudgeRow(kind: kind, setting: binding(for: kind),
                             replacedByCamera: kind == .posture && model.postureCoachActive) { model.previewNudge(kind) }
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
    var replacedByCamera = false
    let preview: () -> Void

    var body: some View {
        let nudge = Messages.nudge(kind)
        HStack(spacing: 12) {
            IconTile(symbol: nudge.symbol, color: kind == .blink ? Theme.violet : kind == .posture ? Theme.mint : Theme.sky)
            VStack(alignment: .leading, spacing: 2) {
                Text(Messages.nudgeTitle(kind)).font(.body.weight(.medium))
                Text(replacedByCamera ? "Off while camera posture checks are on." : nudge.text)
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Picker("", selection: $setting.intervalMinutes) {
                ForEach([5, 10, 15, 20, 30, 45, 60, 90], id: \.self) { Text("every \($0) min").tag($0) }
            }
            .labelsHidden()
            .frame(width: 130)
            .disabled(!setting.enabled || replacedByCamera)
            Button("Preview", action: preview)
            Toggle("", isOn: $setting.enabled).labelsHidden().toggleStyle(.switch)
                .disabled(replacedByCamera)
                .accessibilityLabel("\(Messages.nudgeTitle(kind)) reminder")
        }
        .padding(.vertical, 4)
    }
}

private struct SmartPausePane: View {
    @EnvironmentObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                LabeledContent("Right now") {
                    RightNowText()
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

}

/// The only part of Settings that follows the live status, so the rest doesn't redraw every few seconds.
private struct RightNowText: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        Text(currentState).foregroundStyle(.secondary)
    }

    private var currentState: String {
        switch app.status {
        case let .smartPaused(reason, _, _): return reason.headline
        case .away: return "You're away"
        case .paused: return "Paused by you"
        case .onBreak, .breakDone: return "On a break"
        case .working: return "Nothing detected, breaks are on"
        }
    }
}

private struct AboutPane: View {
    @EnvironmentObject var model: SettingsModel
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

/// Camera posture checks, kept to four rows.
private struct PostureCoachSection: View {
    @EnvironmentObject var model: SettingsModel
    @ObservedObject var coach: PostureCoach

    var body: some View {
        Section {
            LabeledContent("Posture checks") {
                HStack(spacing: 12) {
                    Picker("", selection: $model.settings.postureCheckMinutes) {
                        ForEach([2, 5, 10, 15, 30], id: \.self) { Text("every \($0) min").tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!model.settings.postureCoachEnabled)
                    Toggle("", isOn: Binding(
                        get: { model.settings.postureCoachEnabled },
                        set: { on in Task { await model.setPostureCoach(on) } }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityLabel("Posture checks")
                }
            }
            Picker("Sensitivity", selection: $model.settings.postureSensitivity) {
                ForEach(PostureSensitivity.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(!model.settings.postureCoachEnabled)
            Picker("Too close under", selection: distanceBinding) {
                Text("Off").tag(0)
                ForEach(Array(stride(from: 30, through: 80, by: 5)), id: \.self) { Text("\($0) cm").tag($0) }
            }
            .disabled(!model.settings.postureCoachEnabled)
            HStack(spacing: 10) {
                // "… 3m ago" stays fresh without redrawing the whole window.
                TimelineView(.periodic(from: .now, by: 30)) { _ in Text(status) }
                    .foregroundStyle(coach.problem == nil ? Color.secondary : Color.orange)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(coach.problem ?? "")
                Spacer(minLength: 8)
                if cameraAccessOff {
                    Button("Open Camera Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                    }
                }
                Button("Calibrate") { Task { await model.calibratePosture() } }
                    .disabled(coach.activity != .idle)
                Button("Check now") { Task { await model.checkPosture() } }
                    .disabled(coach.activity != .idle || model.settings.postureBaseline == nil)
            }
        } header: {
            Text("Posture coach")
        }
    }

    private var cameraAccessOff: Bool {
        AVCaptureDevice.authorizationStatus(for: .video) == .denied
            || AVCaptureDevice.authorizationStatus(for: .video) == .restricted
    }

    /// 0 = distance check off.
    private var distanceBinding: Binding<Int> {
        Binding(
            get: { model.settings.checkScreenDistance ? model.settings.minScreenDistanceCm : 0 },
            set: { value in
                var s = model.settings
                s.checkScreenDistance = value > 0
                if value > 0 { s.minScreenDistanceCm = value }
                model.settings = s
            })
    }

    private var status: String {
        switch coach.activity {
        case .calibrating: return "Sit up straight…"
        case .checking: return "Checking…"
        case .correcting: return "Fixing posture…"
        case .idle: break
        }
        if let problem = coach.problem, coach.lastVerdict == nil {
            if cameraAccessOff { return "Camera access is off" }
            return problem.hasPrefix("Couldn't see") ? "Couldn't see you" : "Camera problem"
        }
        guard model.settings.postureBaseline != nil else { return "Not calibrated" }
        guard let verdict = coach.lastVerdict, let date = coach.lastCheck else { return "No checks yet" }
        let what = verdict.isGood ? "Good" : verdict.issues.first!.advice
        let distance = coach.lastDistance.map { " · \(Int($0.rounded())) cm" } ?? ""
        return "\(what)\(distance) · \(Format.compact(Date().timeIntervalSince(date))) ago"
    }
}

/// What Settings edits: a copy of the app's settings that only changes when the settings do,
/// so the window isn't redrawn by every timer tick of the app model.
@MainActor
final class SettingsModel: ObservableObject {
    let app: AppModel
    @Published var settings: PauseSettings {
        didSet { if app.settings != settings { app.settings = settings } }
    }
    private var cancellable: AnyCancellable?

    init(app: AppModel) {
        self.app = app
        settings = app.settings
        // Changes made elsewhere (menu, calibration) flow back in, after the app has stored them.
        // Copy the app's current settings, not the (possibly older) delivered value: two quick
        // changes would otherwise bounce back and forth between the window and the app forever.
        cancellable = app.$settings
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.settings != self.app.settings else { return }
                self.settings = self.app.settings
            }
    }

    var posture: PostureCoach { app.posture }
    var postureCoachActive: Bool { settings.postureCoachEnabled && settings.postureBaseline != nil }
    func previewNudge(_ kind: NudgeKind) { app.previewNudge(kind) }
    func setPostureCoach(_ on: Bool) async { await app.setPostureCoach(on) }
    func calibratePosture() async { await app.calibratePosture() }
    func checkPosture() async { await app.checkPosture() }
    func resetToday() { app.resetToday() }
}
