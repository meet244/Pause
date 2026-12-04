import AppKit
import SwiftUI
import PauseCore

/// A floating panel that takes key focus (without activating Pause), so Esc reaches it.
final class KeyPanel: FloatingPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// The big panel that grows out of the camera notch when posture or distance is off.
@MainActor
final class CorrectionPanelController {
    private var panel: KeyPanel?

    func show(coach: PostureCoach) {
        guard panel == nil else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        // Covers well over half the screen, hanging from the top centre (the notch).
        let size = CGSize(width: max(640, visible.width * 0.62), height: max(460, visible.height * 0.7))
        let panel = KeyPanel(level: .statusBar)
        panel.hasShadow = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.onCancel = { [weak coach] in MainActor.assumeIsolated { coach?.later() } }
        panel.contentView = NSHostingView(rootView: CorrectionView(coach: coach))
        panel.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 6,
                              width: size.width, height: size.height), display: true)
        coach.panelVisible = false
        panel.orderFrontRegardless()
        panel.makeKey()
        self.panel = panel
        DispatchQueue.main.async {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.78)) { coach.panelVisible = true }
        }
    }

    /// Shrinks the panel back up into the notch, then removes it.
    func dismiss(coach: PostureCoach, completion: @escaping () -> Void) {
        guard let panel else {
            completion()
            return
        }
        self.panel = nil
        withAnimation(.easeIn(duration: 0.4)) { coach.panelVisible = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            panel.orderOut(nil)
            completion()
        }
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
                PoseOverlay(sample: coach.liveSample)
                if coach.correctionDone {
                    Color.black.opacity(0.35)
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 96, weight: .semibold))
                        .foregroundStyle(Theme.mint)
                        .transition(.scale.combined(with: .opacity))
                }
            }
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
        .overlay(alignment: .topTrailing) {
            if !coach.correctionDone {
                Button("Later") { coach.later() }
                    .buttonStyle(HoverPillButtonStyle(height: 34, outlined: true))
                    .keyboardShortcut(.cancelAction)
                    .padding(16)
            }
        }
        .scaleEffect(coach.panelVisible || reduceMotion ? 1 : 0.08, anchor: .top)
        .opacity(coach.panelVisible ? 1 : 0)
        .environment(\.colorScheme, .dark)
        .animation(.easeInOut(duration: 0.25), value: title)
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: coach.correctionDone)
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
