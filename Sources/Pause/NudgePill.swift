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
        hideWork?.cancel()
        panel?.orderOut(nil)

        let panel = FloatingPanel(level: .statusBar)
        let host = NSHostingView(rootView: NudgeView(symbol: symbol, text: text, color: color))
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
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.visibleFor, execute: work)
    }

    func show(_ kind: NudgeKind) {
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
