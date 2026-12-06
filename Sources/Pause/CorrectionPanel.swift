import AppKit
import SwiftUI
import PauseCore

/// A full-screen window over everything (like the break screen) that takes key focus, so Esc reaches it.
final class CorrectionWindow: NSWindow {
    var onCancel: (() -> Void)?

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
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// Posture correction blocks every screen, like a break, until posture is fixed, Later is pressed,
/// you walk away, or it gives up after 90 seconds.
@MainActor
final class CorrectionPanelController {
    private var windows: [CorrectionWindow] = []
    /// The app you were using; it gets focus back afterwards.
    private var previousApp: NSRunningApplication?

    func show(coach: PostureCoach) {
        guard windows.isEmpty else { return }
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.processIdentifier == getpid() ? nil : front
        let mouse = NSEvent.mouseLocation
        let main = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        coach.panelVisible = false
        for screen in NSScreen.screens {
            let window = CorrectionWindow(screen: screen)
            window.onCancel = { [weak coach] in MainActor.assumeIsolated { coach?.later() } }
            window.contentView = NSHostingView(rootView: CorrectionScreen(coach: coach, showsCard: screen == main))
            window.orderFrontRegardless()
            windows.append(window)
            if screen == main { window.makeKey() }
        }
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.78)) { coach.panelVisible = true }
        }
    }

    /// Shrinks the card back up into the notch and fades the screens, then removes them.
    func dismiss(coach: PostureCoach, completion: @escaping () -> Void) {
        guard !windows.isEmpty else {
            completion()
            return
        }
        let closing = windows
        windows = []
        let returnTo = previousApp
        previousApp = nil
        withAnimation(.easeIn(duration: 0.4)) { coach.panelVisible = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            closing.forEach { $0.orderOut(nil) }
            // A break screen (or other full-screen panel) took over meanwhile: leave the focus with it.
            let otherPanelUp = NSApp.windows.contains { $0.isVisible && $0.level >= .screenSaver }
            if let returnTo, !returnTo.isTerminated, !otherPanelUp { returnTo.activate() }
            completion()
        }
    }
}

/// One screen of the correction: blurred backdrop, the card (on the screen you're using), and Later.
struct CorrectionScreen: View {
    @ObservedObject var coach: PostureCoach
    let showsCard: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack {
                VisualEffect(material: .fullScreenUI, blending: .behindWindow)
                Color.black.opacity(0.4)
                if showsCard {
                    CorrectionView(coach: coach)
                        .frame(width: max(640, geo.size.width * 0.62), height: max(460, geo.size.height * 0.72))
                }
            }
            .overlay(alignment: .topTrailing) {
                // Always a way out, in case something's off (then fix it or recalibrate in Settings).
                if !coach.correctionDone {
                    Button("Later") { coach.later() }
                        .buttonStyle(HoverPillButtonStyle(height: 36, outlined: true))
                        .keyboardShortcut(.cancelAction)
                        .padding(.top, 28)
                        .padding(.trailing, 28)
                }
            }
        }
        .ignoresSafeArea()
        .opacity(coach.panelVisible ? 1 : 0)
        .environment(\.colorScheme, .dark)
    }
}

struct CorrectionView: View {
    @ObservedObject var coach: PostureCoach
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var title: String {
        if coach.correctionDone { return "That's better" }
        return coach.liveVerdict?.issues.first?.advice ?? "Hold it there…"
    }

    private var progress: Double {
        if coach.correctionDone { return 1 }
        return coach.liveVerdict.map(PostureRecovery.progress(of:)) ?? 0
    }

    private var accent: Color { coach.correctionDone ? Theme.mint : Theme.gold }

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Color.black
                CameraPreview(session: coach.session)
                if let still = coach.successStill {
                    // A soft, blurred still of you: the camera is off, but the picture doesn't go black.
                    Color.clear
                        .overlay(
                            Image(decorative: still, scale: 1)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .scaleEffect(x: -1, y: 1)   // mirrored, like the live view
                                .blur(radius: 28, opaque: true)
                        )
                        .overlay(Color.black.opacity(0.15))
                        .clipped()
                        .transition(.opacity)
                }
                PoseOverlay(sample: coach.liveSample)
                    .opacity(coach.correctionDone ? 0 : 1)
                if coach.correctionDone {
                    successMark
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.5), value: coach.successStill != nil)
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(accent.opacity(0.9), lineWidth: 3))
            .layoutPriority(1)

            Text(title)
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.text)
                .id(title)
                .transition(.opacity)

            meter
        }
        .padding(.horizontal, 28)
        .padding(.top, 26)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VisualEffect(material: .hudWindow))
        .background(Color.black.opacity(0.3))
        .clipShape(RoundedRectangle(cornerRadius: 40, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 40, style: .continuous).strokeBorder(Theme.stroke))
        .scaleEffect(coach.panelVisible || reduceMotion ? 1 : 0.08, anchor: .top)
        .opacity(coach.panelVisible ? 1 : 0)
        .environment(\.colorScheme, .dark)
        .animation(.easeInOut(duration: 0.25), value: title)
        .animation(.spring(response: 0.5, dampingFraction: 0.68), value: coach.correctionDone)
    }

    /// The tick: a mint disc with a soft glow, springing in over the blurred still.
    private var successMark: some View {
        ZStack {
            Circle()
                .fill(Theme.mint.opacity(0.22))
                .frame(width: 150, height: 150)
            Circle()
                .fill(Theme.mint)
                .frame(width: 104, height: 104)
                .shadow(color: Theme.mint.opacity(0.55), radius: 22)
            Image(systemName: "checkmark")
                .font(.system(size: 46, weight: .bold, design: .rounded))
                .foregroundStyle(Color.black.opacity(0.82))
                .symbolEffect(.bounce, options: .speed(0.8), value: coach.correctionDone)
        }
    }

    /// Live distance (when it's being checked) and a bar that fills as posture improves.
    private var meter: some View {
        HStack(spacing: 16) {
            if let distance = coach.liveDistance, let minimum = coach.minDistance {
                // Too close: red, with the distance to aim for. Far enough: plain white.
                let tooClose = distance < minimum
                VStack(alignment: .leading, spacing: 1) {
                    RollingText(text: "\(Int(distance.rounded())) cm",
                                font: .system(size: 22, weight: .semibold, design: .rounded),
                                color: tooClose ? Theme.red : Theme.text)
                    if tooClose {
                        Text("aim for \(Int(minimum))+ cm")
                            .font(Theme.rounded(12))
                            .foregroundStyle(Theme.tertiary)
                            .transition(.opacity)
                    }
                }
                .fixedSize()
                .animation(.easeOut(duration: 0.2), value: tooClose)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule()
                        .fill(LinearGradient(colors: [Theme.gold, Theme.mint], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(10, geo.size.width * progress))
                        .animation(.easeOut(duration: 0.35), value: progress)
                }
            }
            .frame(height: 10)
        }
        .frame(maxWidth: 560)
    }
}
