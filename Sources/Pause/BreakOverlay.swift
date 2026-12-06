import AppKit
import Combine
import SwiftUI
import PauseCore

/// A full-screen, borderless window that sits above everything on one display.
final class BreakWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Shared state for the break windows (Esc-hold progress for Hardcore).
final class OverlayState: ObservableObject {
    @Published var holdProgress: Double = 0
    /// The Esc hint only shows for a few seconds after a key press or click.
    @Published var hintVisible = false
    /// True while a skipped break plays its finish (ring sweeps closed, number rolls to 0).
    @Published var completing = false
}

/// Shows the blurred full-screen break on every display while a break is on.
@MainActor
final class BreakOverlayController {
    static let holdToExit: TimeInterval = 3
    static let fade: TimeInterval = 0.6
    /// How long the ring takes to sweep closed when you skip.
    static let completeDuration: TimeInterval = 0.6

    private let model: AppModel
    private let state = OverlayState()
    private var windows: [BreakWindow] = []
    private var cancellable: AnyCancellable?
    private var focusCancellable: AnyCancellable?
    private var keyMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var current: (kind: BreakKind, title: String, started: Date)?
    private var lastEscape: Date?
    private var holdTimer: Timer?
    private var holdStarted: Date?
    private var hideHintWork: DispatchWorkItem?
    /// The app you were using when the break started; it gets focus back afterwards.
    private var previousApp: NSRunningApplication?
    /// The last stretch prompt shown, so the next break gets a different one.
    private var lastTitle: String?

    init(model: AppModel) {
        self.model = model
        cancellable = model.$status
            .map { status -> BreakKind? in
                switch status {
                case let .onBreak(kind, _, _, _), let .breakDone(kind): return kind
                default: return nil
                }
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] kind in
                if let kind { self?.show(kind) } else { self?.hide() }
            }
        // While a break is up, take focus back if another app grabs it, so Esc always reaches us.
        focusCancellable = model.$now
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.keepFocus() }
    }

    private func keepFocus() {
        guard current != nil, !windows.isEmpty, !NSApp.isActive else { return }
        NSApp.activate(ignoringOtherApps: true)
        let mouse = NSEvent.mouseLocation
        (windows.first { $0.frame.contains(mouse) } ?? windows.first)?.makeKeyAndOrderFront(nil)
    }

    private func show(_ kind: BreakKind) {
        let title = Messages.breakTitle(kind, excluding: lastTitle)
        lastTitle = title
        current = (kind, title, Date())
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.processIdentifier == getpid() ? nil : front
        buildWindows(fade: true)
        NSApp.activate(ignoringOtherApps: true)
        installKeyMonitor()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.buildWindows(fade: false) }
        }
    }

    private func buildWindows(fade: Bool) {
        guard let current else { return }
        windows.forEach { $0.orderOut(nil) }
        windows = []
        let mouse = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            let window = BreakWindow(screen: screen)
            let view = BreakView(overlay: state, kind: current.kind, title: current.title,
                                 started: current.started,
                                 skip: { [weak self] in self?.skipAnimated() })
                .environmentObject(model)
            window.contentView = NSHostingView(rootView: view)
            window.alphaValue = fade ? 0 : 1
            window.orderFrontRegardless()
            if screen.frame.contains(mouse) { window.makeKey() }
            windows.append(window)
        }
        if windows.first(where: { $0.isKeyWindow }) == nil { windows.first?.makeKey() }
        if fade {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Self.fade
                windows.forEach { $0.animator().alphaValue = 1 }
            }
        }
    }

    private func hide() {
        current = nil
        stopHold()
        hideHintWork?.cancel()
        state.hintVisible = false
        state.completing = false
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        let closing = windows
        windows = []
        let returnTo = previousApp
        previousApp = nil
        guard !closing.isEmpty else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Self.fade
            closing.forEach { $0.animator().alphaValue = 0 }
        }, completionHandler: {
            closing.forEach { $0.orderOut(nil) }
            // Give the keyboard back, so typing continues where you left off.
            if let returnTo, !returnTo.isTerminated, NSApp.isActive { returnTo.activate() }
        })
    }

    // MARK: - Keyboard

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .leftMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                if event.type == .keyDown || event.type == .leftMouseDown { self?.revealHint() }
                // keyCode is only valid on key events; reading it from a click throws and drops the click.
                if event.type != .leftMouseDown, event.keyCode == 53 { self?.handleEscape(event) } // Esc
            }
            // Swallow keys during a break (no beeps); let clicks through to the buttons.
            return event.type == .leftMouseDown ? event : nil
        }
    }

    /// Skip with a finish: the ring sweeps closed and the number rolls to 0, then the break ends and fades out.
    func skipAnimated() {
        guard case let .onBreak(_, _, _, skipIn?) = model.status, skipIn <= 0, !state.completing else { return }
        state.completing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.completeDuration + 0.1) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.model.skipBreak()
                if case .onBreak = self.model.status { self.state.completing = false }
            }
        }
    }

    private func revealHint() {
        state.hintVisible = true
        hideHintWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.holdStarted == nil else { return }
                self.state.hintVisible = false
            }
        }
        hideHintWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: work)
    }

    private func handleEscape(_ event: NSEvent) {
        if case .breakDone = model.status {
            if event.type == .keyDown { model.finishBreak() }
            return
        }
        if model.isHardcore {
            if event.type == .keyDown, !event.isARepeat { startHold() }
            if event.type == .keyUp { stopHold() }
            return
        }
        guard event.type == .keyDown, !event.isARepeat else { return }
        if let last = lastEscape, Date().timeIntervalSince(last) < 0.8 {
            lastEscape = nil
            skipAnimated()
        } else {
            lastEscape = Date()
        }
    }

    private func startHold() {
        holdStarted = Date()
        holdTimer?.invalidate()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.holdTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        holdTimer = timer
    }

    private func holdTick() {
        guard let holdStarted else { return }
        let progress = Date().timeIntervalSince(holdStarted) / Self.holdToExit
        state.holdProgress = min(1, progress)
        if progress >= 1 {
            stopHold()
            model.emergencyExit()
        }
    }

    private func stopHold() {
        holdTimer?.invalidate()
        holdTimer = nil
        holdStarted = nil
        state.holdProgress = 0
        if current != nil { revealHint() }
    }
}

struct BreakView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var overlay: OverlayState
    let kind: BreakKind
    let title: String
    let started: Date
    let skip: () -> Void
    @State private var mouseHolding = false

    private var remaining: TimeInterval {
        if case let .onBreak(_, remaining, _, _) = model.status { return remaining }
        return 0
    }

    private var total: TimeInterval {
        if case let .onBreak(_, _, total, _) = model.status { return total }
        return 1
    }

    private var isDone: Bool {
        if case .breakDone = model.status { return true }
        return false
    }

    var body: some View {
        ZStack {
            VisualEffect(material: .fullScreenUI, blending: .behindWindow)
            Color.black.opacity(0.4)
            RadialGradient(colors: [Theme.violet.opacity(0.35), .clear], center: .top, startRadius: 0, endRadius: 800)
            RadialGradient(colors: [Color(red: 0.98, green: 0.55, blue: 0.35).opacity(0.22), .clear],
                           center: .bottom, startRadius: 0, endRadius: 700)

            VStack(spacing: 0) {
                Spacer(minLength: 40)
                Text(isDone ? "Break complete" : title)
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.text.opacity(0.95))
                    .multilineTextAlignment(.center)
                ring
                    .padding(.top, 52)
                Spacer(minLength: 40)
                controls
                    .frame(height: 44)
                hint
                    .frame(height: 34)
                    .padding(.top, 14)
                    .padding(.bottom, 22)
            }
            .padding(.horizontal, 40)
        }
        .ignoresSafeArea()
        .foregroundStyle(Theme.text)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Countdown

    private var ring: some View {
        let progress = isDone || overlay.completing ? 1 : max(0, min(1, (total - remaining) / total))
        return ZStack {
            Circle()
                .stroke(Color.white.opacity(0.08), lineWidth: 8)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(AngularGradient(colors: [Theme.gold, Theme.pink, Theme.violet, Theme.gold], center: .center),
                        style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: Theme.pink.opacity(0.55), radius: 14)
                // Drawn as one GPU layer (with room for the glow), so the moving ring stays cheap.
                .padding(24)
                .drawingGroup()
                .padding(-24)
                .animation(overlay.completing ? .easeInOut(duration: BreakOverlayController.completeDuration)
                                              : .linear(duration: 1), value: progress)
            VStack(spacing: 0) {
                if isDone {
                    Image(systemName: "checkmark")
                        .font(.system(size: 92, weight: .light, design: .rounded))
                        .foregroundStyle(Theme.mint)
                        .accessibilityLabel("Break complete")
                } else {
                    CountdownTimeline(endsAt: model.now.addingTimeInterval(remaining)) { left in
                        VStack(spacing: 0) {
                            // One size for the whole break, so the number doesn't jump at the last minute.
                            RollingText(text: Format.breakClock(overlay.completing ? 0 : left),
                                        font: .system(size: kind == .long ? 136 : 160, weight: .light, design: .rounded))
                            Text(kind == .short ? "look far away" : left < 60 ? "seconds" : "minutes")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .tracking(3)
                                .textCase(.uppercase)
                                .foregroundStyle(Theme.tertiary)
                                .padding(.top, -6)
                        }
                    }
                }
            }
        }
        .frame(width: 400, height: 400)
    }

    // MARK: Buttons

    @ViewBuilder private var controls: some View {
        switch model.status {
        case .breakDone:
            Button("I'm back") { model.finishBreak() }
                .buttonStyle(PillButtonStyle(prominent: true, height: 40))
        case let .onBreak(_, _, _, skipIn?):
            Button(skipIn > 0 ? "Skip in \(Int(skipIn.rounded(.up)))s" : "Skip") { skip() }
                .buttonStyle(HoverPillButtonStyle(height: 40))
                .disabled(skipIn > 0)
                .opacity(overlay.completing ? 0 : 1)
                .animation(.easeOut(duration: 0.2), value: overlay.completing)
        default:
            EmptyView()
        }
    }

    // MARK: Esc hint (only after a key press or click)

    @ViewBuilder private var hint: some View {
        let visible = !overlay.completing && (overlay.hintVisible || mouseHolding || overlay.holdProgress > 0)
        Group {
            switch model.status {
            case .breakDone:
                hintLine("Press", key: "esc", "to finish")
            case .onBreak(_, _, _, .some):
                hintLine("Press", key: "esc", "twice to skip")
            case .onBreak(_, _, _, nil):
                emergencyHint
            default:
                EmptyView()
            }
        }
        .opacity(visible ? 1 : 0)
        .animation(.easeOut(duration: 0.25), value: visible)
    }

    private func hintLine(_ before: String, key: String, _ after: String) -> some View {
        HStack(spacing: 7) {
            Text(before)
            KeyCap(label: key)
            Text(after)
        }
        .font(Theme.rounded(14))
        .foregroundStyle(Theme.secondary)
    }

    /// Hardcore: hold Esc, or press and hold this line with the mouse, for 3 seconds.
    private var emergencyHint: some View {
        VStack(spacing: 8) {
            if overlay.holdProgress > 0 || mouseHolding {
                hintLine("Keep holding", key: overlay.holdProgress > 0 ? "esc" : "click", "to exit")
            } else {
                hintLine("Hold", key: "esc", "or press and hold here to exit")
            }
            if overlay.holdProgress > 0 {
                Capsule().fill(Color.white.opacity(0.12))
                    .frame(width: 160, height: 3)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Color.white).frame(width: 160 * overlay.holdProgress, height: 3)
                    }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: BreakOverlayController.holdToExit, maximumDistance: 40) {
            model.emergencyExit()
        } onPressingChanged: { mouseHolding = $0 }
    }
}

/// A highlighted key label, e.g. "esc".
private struct KeyCap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.18)))
    }
}

/// Plain text that gains a soft pill background only while hovered.
struct HoverPillButtonStyle: ButtonStyle {
    var height: CGFloat = 40
    /// Shows a thin outline even when not hovered, so the button is easy to find.
    var outlined = false

    func makeBody(configuration: Configuration) -> some View {
        HoverBody(configuration: configuration, height: height, outlined: outlined)
    }

    private struct HoverBody: View {
        let configuration: ButtonStyleConfiguration
        let height: CGFloat
        let outlined: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(Theme.rounded(15, .semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(.white.opacity(!isEnabled ? 0.3 : hovering || outlined ? 1 : 0.6))
                .padding(.horizontal, 20)
                .frame(height: height)
                .background(Capsule().fill(Color.white.opacity(hovering && isEnabled ? 0.16 : 0)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(outlined ? 0.35 : 0)))
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(Capsule())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.15), value: hovering)
        }
    }
}
