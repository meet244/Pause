import AppKit
import Combine
import SwiftUI
import PauseCore

/// A borderless panel that floats above everything without taking focus.
final class FloatingPanel: NSPanel {
    init(level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless],
                   backing: .buffered, defer: true)
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Top-centre of the screen with the mouse, just under the menu bar.
    func placeTopCenter(gap: CGFloat = 14) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let size = contentView?.fittingSize ?? frame.size
        let visible = screen.visibleFrame
        setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - gap,
                        width: size.width, height: size.height), display: true)
    }

    /// Top-right corner of the screen with the mouse, just under the menu bar.
    func placeTopRight(margin: CGFloat = 14) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let size = contentView?.fittingSize ?? frame.size
        let visible = screen.visibleFrame
        setFrame(NSRect(x: visible.maxX - size.width - margin, y: visible.maxY - size.height - margin,
                        width: size.width, height: size.height), display: true)
    }

    func fadeIn() {
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            animator().alphaValue = 1
        }
    }

    func fadeOut(then done: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            animator().alphaValue = 0
        }, completionHandler: {
            self.orderOut(nil)
            done?()
        })
    }
}

/// The "almost time" pop-up shown before a break.
@MainActor
final class WarningPanelController {
    private let model: AppModel
    private var panel: FloatingPanel?
    private var cancellable: AnyCancellable?

    init(model: AppModel) {
        self.model = model
        cancellable = model.$status
            .map { status -> Bool in
                if case .working(_, _, true) = status { return true }
                return false
            }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] show in show ? self?.show() : self?.hide() }
    }

    private func show() {
        let panel = FloatingPanel(level: .statusBar)
        let host = NSHostingView(rootView: WarningView().environmentObject(model))
        host.frame.size = host.fittingSize
        panel.contentView = host
        panel.placeTopCenter()
        panel.fadeIn()
        self.panel = panel
    }

    private func hide() {
        guard let panel else { return }
        self.panel = nil
        panel.fadeOut()
    }
}

/// Just the countdown and the buttons, in one capsule.
struct WarningView: View {
    @EnvironmentObject var model: AppModel

    private var remaining: TimeInterval {
        if case let .working(remaining, _, _) = model.status { return remaining }
        return 0
    }

    var body: some View {
        HStack(spacing: 8) {
            CountdownTimeline(endsAt: model.now.addingTimeInterval(remaining)) { left in
                RollingText(text: Format.clock(left), font: .system(size: 24, weight: .semibold, design: .rounded))
            }
                .padding(.trailing, 8)
            Button("Start break now") { model.startBreakNow() }
                .buttonStyle(PillButtonStyle(prominent: true, height: 34))
            if !model.isHardcore {
                ForEach([1, 5, 15], id: \.self) { minutes in
                    Button("+\(minutes)m") { model.snooze(minutes: minutes) }
                        .buttonStyle(PillButtonStyle(height: 34))
                        .disabled(!model.canSnooze)
                }
            }
        }
        .padding(.leading, 22)
        .padding(.trailing, 11)
        .padding(.vertical, 11)
        .fixedSize()
        .foregroundStyle(Theme.text)
        .background(VisualEffect(material: .hudWindow))
        .background(Color.black.opacity(0.25))
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(Theme.stroke))
        .environment(\.colorScheme, .dark)
    }
}
