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
}

/// Shows the blurred full-screen break on every display while a break is on.
@MainActor
final class BreakOverlayController {
    static let holdToExit: TimeInterval = 3
    static let fade: TimeInterval = 0.6

    private let model: AppModel
    private let state = OverlayState()
    private var windows: [BreakWindow] = []
    private var cancellable: AnyCancellable?
    private var focusCancellable: AnyCancellable?
    private var keyMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var current: (kind: BreakKind, title: String, subtitle: String, started: Date)?
    private var lastEscape: Date?
    private var holdTimer: Timer?
    private var holdStarted: Date?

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
            .receive(on: RunLoop.main)
            .sink { [weak self] kind in
                if let kind { self?.show(kind) } else { self?.hide() }
            }
        // While a break is up, take focus back if another app grabs it, so Esc always reaches us.
        focusCancellable = model.$now
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.keepFocus() }
    }

    private func keepFocus() {
        guard current != nil, !windows.isEmpty, !NSApp.isActive else { return }
        NSApp.activate(ignoringOtherApps: true)
        let mouse = NSEvent.mouseLocation
        (windows.first { $0.frame.contains(mouse) } ?? windows.first)?.makeKeyAndOrderFront(nil)
    }

    private func show(_ kind: BreakKind) {
        current = (kind, Messages.breakTitle(kind), Messages.breakSubtitle(kind), Date())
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
                                 subtitle: current.subtitle, started: current.started)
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
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        let closing = windows
        windows = []
        guard !closing.isEmpty else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Self.fade
            closing.forEach { $0.animator().alphaValue = 0 }
        }, completionHandler: {
            closing.forEach { $0.orderOut(nil) }
        })
    }

    // MARK: - Keyboard

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard event.keyCode == 53 else { return event } // Esc
            MainActor.assumeIsolated { self?.handleEscape(event) }
            return nil
        }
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
            model.skipBreak()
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
    }
}

struct BreakView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var overlay: OverlayState
    let kind: BreakKind
    let title: String
    let subtitle: String
    let started: Date
    @State private var mouseHolding = false

    /// Hardcore only: after 10 s, offer the emergency exit (hold Esc, or hold this hint).
    private var showsEmergencyHint: Bool {
        if case .onBreak(_, _, _, nil) = model.status { return model.now.timeIntervalSince(started) >= 10 }
        return false
    }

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
                Text(isDone ? "Break complete" : title)
                    .font(.system(size: 54, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                Text(isDone ? "Nicely done. Come back when you're ready." : subtitle)
                    .font(Theme.rounded(20))
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 560)
                    .padding(.top, 14)
                ring
                    .padding(.top, 44)
                controls
                    .frame(height: 60)
                    .padding(.top, 36)
            }
            .padding(40)

            VStack {
                Spacer()
                if showsEmergencyHint {
                    Text(mouseHolding ? "Keep holding to exit…" : footer)
                        .font(Theme.rounded(13))
                        .foregroundStyle(mouseHolding ? Theme.text : Theme.tertiary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(mouseHolding ? Theme.fillStrong : Theme.fill))
                        .contentShape(Capsule())
                        .onLongPressGesture(minimumDuration: BreakOverlayController.holdToExit, maximumDistance: 40) {
                            model.emergencyExit()
                        } onPressingChanged: { mouseHolding = $0 }
                        .padding(.bottom, 40)
                } else {
                    Text(footer)
                        .font(Theme.rounded(13))
                        .foregroundStyle(Theme.tertiary)
                        .padding(.bottom, 44)
                }
            }
        }
        .ignoresSafeArea()
        .foregroundStyle(Theme.text)
        .environment(\.colorScheme, .dark)
    }

    private var ring: some View {
        let progress = isDone ? 1 : max(0, min(1, (total - remaining) / total))
        return ZStack {
            Circle()
                .stroke(Color.white.opacity(0.12), lineWidth: 14)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(AngularGradient(colors: [Theme.gold, Theme.pink, Theme.violet, Theme.gold], center: .center),
                        style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1), value: progress)
            VStack(spacing: 4) {
                if isDone {
                    Text("Done")
                        .font(.system(size: 96, weight: .semibold, design: .rounded))
                } else {
                    RollingText(text: Format.clock(remaining),
                                font: .system(size: 96, weight: .semibold, design: .rounded))
                }
                Text(kind == .long ? "long break" : "short break")
                    .font(Theme.rounded(18))
                    .foregroundStyle(Theme.tertiary)
            }
        }
        .frame(width: 380, height: 380)
    }

    @ViewBuilder private var controls: some View {
        switch model.status {
        case .breakDone:
            Button("I'm back") { model.finishBreak() }
                .buttonStyle(PillButtonStyle(prominent: true, height: 40))
        case let .onBreak(_, _, _, skipIn):
            if let skipIn {
                Button(skipIn > 0 ? "Skip in \(Int(skipIn.rounded(.up)))s" : "Skip") { model.skipBreak() }
                    .buttonStyle(PillButtonStyle(height: 40))
                    .disabled(skipIn > 0)
            } else if overlay.holdProgress > 0 {
                VStack(spacing: 8) {
                    Text("Keep holding Esc to exit")
                        .font(Theme.rounded(14))
                        .foregroundStyle(Theme.secondary)
                    Capsule().fill(Color.white.opacity(0.15))
                        .frame(width: 180, height: 6)
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color.white).frame(width: 180 * overlay.holdProgress, height: 6)
                        }
                }
            }
        default:
            EmptyView()
        }
    }

    private var footer: String {
        switch model.status {
        case .breakDone:
            return "Press Esc or click I'm back"
        case let .onBreak(_, _, _, skipIn):
            if skipIn != nil { return "Press Esc twice to skip" }
            return model.now.timeIntervalSince(started) >= 10 ? "Emergency? Hold Esc, or press and hold here, for 3 seconds" : ""
        default:
            return ""
        }
    }
}
