import AppKit
import Combine
import SwiftUI
import PauseCore

/// The menu bar item: eye icon + time left. Left click = popover, right click = menu.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var cancellables: Set<AnyCancellable> = []
    /// What the menu bar shows now, so an unchanged second doesn't redraw it.
    private var shown: (symbol: String, text: String, label: String)?
    private var images: [String: NSImage] = [:]

    init(model: AppModel) {
        self.model = model
        super.init()
        if let button = item.button {
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.appearance = NSAppearance(named: .darkAqua)

        model.$status.combineLatest(model.$settings)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status, settings in
                self?.render(status, style: settings.menuBarStyle)
                if case .onBreak = status, self?.popover.isShown == true { self?.popover.performClose(nil) }
            }
            .store(in: &cancellables)
    }

    private func render(_ status: SchedulerStatus, style: MenuBarStyle) {
        guard let button = item.button else { return }
        var symbol = "eye"
        var title = ""
        var label: String
        switch status {
        case let .working(remaining, _, _):
            title = Format.menuBar(remaining)
            label = "Pause: next break in \(Format.friendly(remaining))"
        case let .smartPaused(reason, remaining, waiting):
            switch reason {
            case .meeting: symbol = "video"
            case .screenSharing: symbol = "rectangle.on.rectangle"
            case .video: symbol = "play.rectangle"
            }
            title = waiting ? "Held" : Format.menuBar(remaining)
            label = waiting ? "Pause: break held until you're done"
                : "Pause: on hold, next break in \(Format.friendly(remaining))"
        case .onBreak, .breakDone:
            symbol = "eye.fill"
            title = "Break"
            label = "Pause: on a break"
        case .paused:
            symbol = "eye.slash"
            label = "Pause: breaks paused"
        case .away:
            symbol = "eye.slash"
            label = "Pause: you're away"
        }
        // Time only: just the text; the icon comes back when there's no time to show (paused, away).
        let timeOnly = style == .timeOnly && !title.isEmpty
        let text: String
        switch style {
        case .iconOnly: text = ""
        case .iconAndTime: text = title.isEmpty ? "" : " " + title
        case .timeOnly: text = title
        }
        let key = (symbol: timeOnly ? "" : symbol, text: text, label: label)
        if let shown, shown == key { return }
        shown = key
        button.image = timeOnly ? nil : image(symbol)
        button.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium),
            .baselineOffset: 0.5,
        ])
        button.setAccessibilityLabel(label)
    }

    private func image(_ symbol: String) -> NSImage? {
        if let cached = images[symbol] { return cached }
        let image = (NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "eye", accessibilityDescription: nil))?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .medium))
        image?.isTemplate = true
        images[symbol] = image
        return image
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else {
            togglePopover()
        }
    }

    func togglePopover() {
        if popover.isShown {
            popover.animates = true
            popover.performClose(nil)
        } else if let button = item.button {
            // Built fresh each time and dropped on close, so nothing redraws while the panel is shut.
            let host = NSHostingController(rootView: PopoverView().environmentObject(model))
            host.sizingOptions = [.preferredContentSize]
            popover.contentViewController = host
            model.setWatching("popover", true)
            NSApp.activate(ignoringOtherApps: true)
            popover.animates = true
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            // Once open, resize instantly (e.g. Now ↔ Stats): an animated resize flickers.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                MainActor.assumeIsolated {
                    if self?.popover.isShown == true { self?.popover.animates = false }
                }
            }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        model.setWatching("popover", false)
    }

    // MARK: - Right-click menu

    private func showMenu() {
        let menu = NSMenu()
        let onBreak: Bool
        let paused: Bool
        switch model.status {
        case .onBreak, .breakDone: onBreak = true; paused = false
        case .paused: onBreak = false; paused = true
        default: onBreak = false; paused = false
        }
        if !onBreak {
            menu.addItem(action("Start break now") { $0.startBreakNow() })
        }
        if paused {
            menu.addItem(action("Resume") { $0.resume() })
        } else if !onBreak {
            let pauseItem = NSMenuItem(title: "Pause breaks", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for (title, duration) in PauseOption.timed {
                sub.addItem(action(title) { $0.pause(for: duration) })
            }
            sub.addItem(action("Until tomorrow") { $0.pauseUntilTomorrow() })
            sub.addItem(action("Until I resume") { $0.pause(for: nil) })
            pauseItem.submenu = sub
            menu.addItem(pauseItem)
        }
        menu.addItem(.separator())
        menu.addItem(action("Settings…") { $0.openSettings() })
        let quit = NSMenuItem(title: "Quit Pause", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    private func action(_ title: String, _ run: @escaping (AppModel) -> Void) -> NSMenuItem {
        let menuItem = ClosureMenuItem(title: title) { [weak self] in
            guard let self else { return }
            run(self.model)
        }
        return menuItem
    }
}

/// Shared pause durations for the menu and popover.
enum PauseOption {
    static let timed: [(String, TimeInterval)] = [("30 minutes", 1800), ("1 hour", 3600), ("2 hours", 7200)]
}

/// NSMenuItem that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func fire() { handler() }
}
