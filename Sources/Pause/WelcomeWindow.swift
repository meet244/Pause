import AppKit
import SwiftUI
import PauseCore

/// First-launch welcome, shown once.
@MainActor
final class WelcomeWindowController {
    private let model: AppModel
    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    init(model: AppModel) {
        self.model = model
    }

    func showIfNeeded() {
        guard !model.settings.hasCompletedOnboarding else { return }
        let host = NSHostingController(rootView: WelcomeView { [weak self] in self?.finish() }.environmentObject(model))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.center()
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                               object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.settings.hasCompletedOnboarding = true }
        }
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func finish() {
        model.settings.hasCompletedOnboarding = true
        window?.close()
        window = nil
    }
}

private struct WelcomeView: View {
    @EnvironmentObject var model: AppModel
    let start: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            AppGlyph(size: 84)
                .padding(.top, 34)
            Text("Welcome to Pause")
                .font(Theme.rounded(28, .bold))
                .padding(.top, 18)
            Text("Regular, gentle reminders to rest your eyes.")
                .font(Theme.rounded(15))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            VStack(spacing: 8) {
                feature("eye", Theme.violet, "Every 20 minutes", "Look 20 feet away for 20 seconds.")
                feature("menubar.rectangle", Theme.pink, "In your menu bar", "Time to your next break, stats and controls.")
                feature("video.fill", Theme.sky, "Out of your meetings", "Breaks wait during calls and screen sharing.")
            }
            .padding(.top, 24)
            .padding(.horizontal, 28)

            Toggle("Start Pause when I log in", isOn: $model.settings.launchAtLogin)
                .toggleStyle(.switch)
                .font(Theme.rounded(14))
                .padding(.top, 22)

            Button("Got it", action: start)
                .buttonStyle(PillButtonStyle(prominent: true, height: 40))
                .keyboardShortcut(.defaultAction)
                .padding(.top, 18)
                .padding(.bottom, 30)
        }
        .frame(width: 480)
        .foregroundStyle(Theme.text)
        .background(VisualEffect(material: .hudWindow))
        .background(LinearGradient(colors: [Theme.violet.opacity(0.2), .clear], startPoint: .top, endPoint: .center))
        .environment(\.colorScheme, .dark)
    }

    private func feature(_ symbol: String, _ color: Color, _ title: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            IconTile(symbol: symbol, color: color, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.rounded(14.5, .semibold))
                Text(text).font(Theme.rounded(13)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.fill))
    }
}
