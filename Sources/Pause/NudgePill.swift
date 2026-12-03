import AppKit
import SwiftUI
import PauseCore

/// A small pill that slides in at the top for a few seconds (nudges, "welcome back").
@MainActor
final class NudgePillController {
    static let visibleFor: TimeInterval = 4
    private var panel: FloatingPanel?
    private var hideWork: DispatchWorkItem?

    func show(symbol: String, text: String, color: Color = Theme.violet) {
        present(NudgeView(symbol: symbol, text: text, color: color), for: Self.visibleFor)
    }

    /// Slides any small view in at the top centre, then fades it out after `duration`.
    private func present<Content: View>(_ content: Content, for duration: TimeInterval) {
        hideWork?.cancel()
        panel?.orderOut(nil)

        let panel = FloatingPanel(level: .statusBar)
        let host = NSHostingView(rootView: content)
        host.frame.size = host.fittingSize
        panel.contentView = host
        panel.placeTopCenter(gap: 10)
        let target = panel.frame
        panel.setFrame(target.offsetBy(dx: 0, dy: 24), display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.35
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = 1
        }
        self.panel = panel

        let work = DispatchWorkItem { [weak self, weak panel] in
            guard let panel else { return }
            panel.fadeOut()
            if self?.panel === panel { self?.panel = nil }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    func show(_ kind: NudgeKind) {
        if kind == .blink {
            present(BlinkEyesView(), for: BlinkEyesView.duration)
            return
        }
        let nudge = Messages.nudge(kind)
        let color: Color = kind == .blink ? Theme.violet : kind == .posture ? Theme.mint : Theme.sky
        show(symbol: nudge.symbol, text: nudge.text, color: color)
    }
}

private struct NudgeView: View {
    let symbol: String
    let text: String
    let color: Color
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: [color, color.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                .frame(width: 36, height: 36)
                .overlay(
                    Image(systemName: symbol)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .symbolEffect(.pulse, options: .repeating, isActive: pulse)
                )
            Text(text)
                .font(Theme.rounded(15.5, .semibold))
                .foregroundStyle(Theme.text)
                .fixedSize()
        }
        .padding(.leading, 8)
        .padding(.trailing, 20)
        .padding(.vertical, 8)
        .background(VisualEffect(material: .hudWindow))
        .background(Color.black.opacity(0.2))
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Theme.stroke))
        .environment(\.colorScheme, .dark)
        .onAppear { pulse = true }
    }
}

/// Blink nudge: two eyes pop in and blink a few times, with a short line underneath.
struct BlinkEyesView: View {
    static let duration: TimeInterval = 4.4

    @State private var shown = false
    /// 1 = open, near 0 = closed.
    @State private var lid: CGFloat = 1

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 20) {
                eye
                eye
            }
            .frame(height: 34)
            .background(
                RadialGradient(colors: [Theme.violet.opacity(0.45), Theme.pink.opacity(0.15), .clear],
                               center: .center, startRadius: 0, endRadius: 60)
                    .frame(width: 140, height: 90)
            )
            Text("Blink slowly")
                .font(Theme.rounded(14, .semibold))
                .foregroundStyle(Theme.text.opacity(0.9))
        }
        .padding(.horizontal, 34)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .background(VisualEffect(material: .hudWindow))
        .background(Color.black.opacity(0.2))
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Theme.stroke))
        .scaleEffect(shown ? 1 : 0.7)
        .opacity(shown ? 1 : 0)
        .environment(\.colorScheme, .dark)
        .task { await play() }
    }

    private var eye: some View {
        Capsule()
            .fill(LinearGradient(colors: [.white, .white.opacity(0.82)], startPoint: .top, endPoint: .bottom))
            .frame(width: 18, height: 32)
            .scaleEffect(x: 1, y: lid, anchor: .center)
            .shadow(color: .white.opacity(0.4), radius: 6)
    }

    private func play() async {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.68)) { shown = true }
        await pause(0.8)
        await blink()
        await pause(0.7)
        await blink()
        await pause(0.18)
        await blink()
    }

    private func blink() async {
        withAnimation(.easeIn(duration: 0.09)) { lid = 0.08 }
        await pause(0.14)
        withAnimation(.spring(response: 0.22, dampingFraction: 0.6)) { lid = 1 }
        await pause(0.22)
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}
