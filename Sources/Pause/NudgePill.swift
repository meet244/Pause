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
        // Look, don't touch: clicks go straight through to whatever is underneath.
        panel.ignoresMouseEvents = true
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
        switch kind {
        case .blink: present(BlinkEyesView(), for: NudgeCard<EmptyView>.duration)
        case .posture: present(PostureNudgeView(), for: NudgeCard<EmptyView>.duration)
        case .water: present(WaterNudgeView(), for: NudgeCard<EmptyView>.duration)
        }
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

/// Shared look for the animated reminders: glass card, coloured glow, pop-in.
struct NudgeCard<Art: View>: View {
    static var duration: TimeInterval { 4.4 }

    let text: String
    let glow: Color
    @ViewBuilder let art: () -> Art
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 12) {
            art()
                .frame(height: 46)
                .background(
                    RadialGradient(colors: [glow.opacity(0.45), glow.opacity(0.12), .clear],
                                   center: .center, startRadius: 0, endRadius: 60)
                        .frame(width: 140, height: 96)
                )
            Text(text)
                .font(Theme.rounded(14, .semibold))
                .foregroundStyle(Theme.text.opacity(0.9))
                .fixedSize()
        }
        .padding(.horizontal, 30)
        .padding(.top, 18)
        .padding(.bottom, 16)
        .background(VisualEffect(material: .hudWindow))
        .background(Color.black.opacity(0.2))
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Theme.stroke))
        .scaleEffect(shown || reduceMotion ? 1 : 0.7)
        .opacity(shown ? 1 : 0)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.45, dampingFraction: 0.68)) {
                shown = true
            }
        }
    }
}

private func wait(_ seconds: Double) async {
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
}

// MARK: - Blink

/// Two eyes that blink a few times.
struct BlinkEyesView: View {
    /// 1 = open, near 0 = closed.
    @State private var lid: CGFloat = 1

    var body: some View {
        NudgeCard(text: "Blink slowly", glow: Theme.violet) {
            HStack(spacing: 20) {
                eye
                eye
            }
        }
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
        await wait(0.8)
        await blink()
        await wait(0.7)
        await blink()
        await wait(0.18)
        await blink()
    }

    private func blink() async {
        withAnimation(.easeIn(duration: 0.09)) { lid = 0.08 }
        await wait(0.14)
        withAnimation(.spring(response: 0.22, dampingFraction: 0.6)) { lid = 1 }
        await wait(0.22)
    }
}

// MARK: - Posture

/// A little figure: a dotted spine and a head that go from slouched to upright.
struct PostureNudgeView: View {
    var text = "Sit up straight"
    /// 0 = slouched forward, 1 = sitting tall.
    @State private var upright: CGFloat = 0

    var body: some View {
        NudgeCard(text: text, glow: Theme.mint) {
            figure
        }
        .task { await play() }
    }

    private static let vertebrae = 6
    private static let spacing: CGFloat = 6

    private var figure: some View {
        ZStack(alignment: .bottom) {
            ForEach(0..<Self.vertebrae, id: \.self) { i in
                let t = CGFloat(i) / CGFloat(Self.vertebrae - 1) // 0 = bottom, 1 = top
                Circle()
                    .fill(Color.white.opacity(0.65 + 0.35 * t))
                    .frame(width: 7, height: 7)
                    .offset(x: hunch(at: t), y: -CGFloat(i) * Self.spacing)
            }
            // Shoulders: tilt forward when slouched, level when upright.
            Capsule()
                .fill(Color.white.opacity(0.9))
                .frame(width: 26, height: 5)
                .rotationEffect(.degrees(Double(1 - upright) * 22))
                .offset(x: hunch(at: 0.86), y: -Self.spacing * 4.3)
            // Head
            Circle()
                .fill(Color.white)
                .frame(width: 14, height: 14)
                .shadow(color: Theme.mint.opacity(0.6), radius: 6)
                .offset(x: hunch(at: 1) + (1 - upright) * 5,
                        y: -CGFloat(Self.vertebrae - 1) * Self.spacing - 13 + (1 - upright) * 5)
        }
        .frame(width: 60, height: 46, alignment: .bottom)
    }

    /// How far forward the spine bends at height `t` when slouched.
    private func hunch(at t: CGFloat) -> CGFloat {
        (1 - upright) * 13 * sin(t * .pi * 0.85)
    }

    private func play() async {
        await wait(0.6)
        withAnimation(.spring(response: 0.55, dampingFraction: 0.62)) { upright = 1 }
        await wait(1.3)
        withAnimation(.easeInOut(duration: 0.45)) { upright = 0.45 }
        await wait(0.5)
        withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) { upright = 1 }
    }
}

// MARK: - Water

/// A drop falls into a glass, then the water rises with a moving wave.
struct WaterNudgeView: View {
    @State private var level: CGFloat = 0.06
    @State private var dropY: CGFloat = -34
    @State private var dropOpacity: Double = 0

    var body: some View {
        NudgeCard(text: "Take a sip of water", glow: Theme.sky) {
            ZStack {
                TimelineView(.animation) { context in
                    WaveFill(level: level, phase: context.date.timeIntervalSinceReferenceDate * 4)
                        .fill(LinearGradient(colors: [Theme.sky.opacity(0.95), Theme.sky.opacity(0.55)],
                                             startPoint: .top, endPoint: .bottom))
                        .clipShape(GlassShape(closed: true))
                }
                GlassShape(closed: false)
                    .stroke(Color.white.opacity(0.92), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                Image(systemName: "drop.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sky)
                    .offset(y: dropY)
                    .opacity(dropOpacity)
            }
            .frame(width: 32, height: 42)
        }
        .task { await play() }
    }

    private func play() async {
        await wait(0.45)
        dropOpacity = 1
        withAnimation(.easeIn(duration: 0.45)) { dropY = 6 }
        await wait(0.4)
        withAnimation(.easeOut(duration: 0.15)) { dropOpacity = 0 }
        withAnimation(.easeInOut(duration: 1.6)) { level = 0.72 }
    }
}

/// A drinking glass: wider at the top, rounded at the bottom. Open at the top unless `closed`.
private struct GlassShape: Shape {
    var closed: Bool

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, r: CGFloat = 4
        let left = w * 0.14, right = w * 0.86
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: left, y: h - r))
        p.addQuadCurve(to: CGPoint(x: left + r, y: h), control: CGPoint(x: left, y: h))
        p.addLine(to: CGPoint(x: right - r, y: h))
        p.addQuadCurve(to: CGPoint(x: right, y: h - r), control: CGPoint(x: right, y: h))
        p.addLine(to: CGPoint(x: w, y: 0))
        if closed { p.closeSubpath() }
        return p
    }
}

/// Water up to `level` (0…1 of the height) with a gentle sine wave on top.
private struct WaveFill: Shape {
    var level: CGFloat
    var phase: Double

    var animatableData: CGFloat {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let top = rect.height * (1 - level)
        var p = Path()
        p.move(to: CGPoint(x: 0, y: rect.height))
        p.addLine(to: CGPoint(x: 0, y: top))
        let steps = 24
        for i in 0...steps {
            let x = rect.width * CGFloat(i) / CGFloat(steps)
            let y = top + sin(Double(i) / Double(steps) * 2 * .pi + phase) * 1.8
            p.addLine(to: CGPoint(x: x, y: y))
        }
        p.addLine(to: CGPoint(x: rect.width, y: rect.height))
        p.closeSubpath()
        return p
    }
}
