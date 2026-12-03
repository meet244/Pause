import AppKit
import SwiftUI
import PauseCore

/// The menu bar panel: "Now" and "Stats" tabs.
struct PopoverView: View {
    @EnvironmentObject var model: AppModel
    /// `-popoverTab stats` opens on Stats (testing aid).
    @State private var tab: Tab = UserDefaults.standard.string(forKey: "popoverTab") == "stats" ? .stats : .now

    enum Tab { case now, stats }

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                switch tab {
                case .now: NowView()
                case .stats: StatsView()
                }
            }
            .transition(.opacity)
        }
        .padding(16)
        .frame(width: 360)
        .background(
            LinearGradient(colors: [Theme.violet.opacity(0.16), .clear, Theme.pink.opacity(0.06)],
                           startPoint: .top, endPoint: .bottom)
        )
        .foregroundStyle(Theme.text)
        .environment(\.colorScheme, .dark)
        .animation(.easeInOut(duration: 0.18), value: tab)
    }

    private var header: some View {
        HStack {
            Color.clear.frame(width: 28, height: 28)
            Spacer()
            HStack(spacing: 2) {
                segment("Now", .now)
                segment("Stats", .stats)
            }
            .padding(3)
            .background(Capsule().fill(Theme.fill))
            .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
            Spacer()
            Button { model.openSettings() } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Settings")
        }
        .padding(.bottom, 14)
    }

    private func segment(_ title: String, _ value: Tab) -> some View {
        Button { tab = value } label: {
            Text(title)
                .font(Theme.rounded(13.5, .semibold))
                .foregroundStyle(tab == value ? Theme.text : Theme.secondary)
                .padding(.horizontal, 18)
                .frame(height: 28)
                .background(Capsule().fill(tab == value ? Theme.fillStrong : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Now

struct NowView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            hero
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            actions
                .padding(.top, 14)
            VStack(spacing: 6) {
                InfoRow(symbol: "bolt.fill", color: Theme.amber, title: "Current focus time",
                        value: Format.friendly(model.currentStretch))
                InfoRow(symbol: "leaf.fill", color: Theme.pink, title: "Upcoming break", value: upcomingBreak)
                InfoRow(symbol: "zzz", color: .gray, title: "Snoozes left today", value: snoozesValue)
                if showsPauseMenu { pauseMenu }
            }
            .padding(.top, 18)
        }
    }

    // MARK: Hero

    @ViewBuilder private var hero: some View {
        switch model.status {
        case let .working(remaining, next, warning):
            HeroBlock(symbol: "hourglass", tint: warning ? Theme.gold : Theme.secondary,
                      caption: next == .long ? "Long break starts in" : "Break starts in",
                      clock: Format.clock(remaining), clockTint: warning ? Theme.gold : Theme.text)
        case let .smartPaused(reason, remaining, waiting):
            HeroBlock(symbol: reason.symbol, tint: Theme.sky, caption: reason.headline,
                      clock: waiting ? nil : Format.clock(remaining), clockTint: Theme.text,
                      note: waiting ? "A break is waiting until you're done." : "Breaks will wait until you're done.")
        case let .paused(until):
            if let until {
                HeroBlock(symbol: "pause.circle.fill", tint: Theme.secondary, caption: "Paused · resuming in",
                          clock: Format.clock(until.timeIntervalSince(model.now)), clockTint: Theme.text)
            } else {
                HeroBlock(symbol: "pause.circle.fill", tint: Theme.secondary, caption: "Paused",
                          clock: nil, clockTint: Theme.text, note: "Paused until you resume.")
            }
        case let .away(since):
            HeroBlock(symbol: "moon.zzz.fill", tint: Theme.violet, caption: "Paused while you're away",
                      clock: Format.clock(model.now.timeIntervalSince(since)), clockTint: Theme.secondary,
                      note: "Pause picks up again when you're back.")
        case let .onBreak(kind, remaining, _, _):
            HeroBlock(symbol: "leaf.fill", tint: Theme.mint,
                      caption: kind == .long ? "You're on a long break" : "You're on a break",
                      clock: Format.clock(remaining), clockTint: Theme.text)
        case .breakDone:
            HeroBlock(symbol: "checkmark.circle.fill", tint: Theme.mint, caption: "Break complete",
                      clock: nil, clockTint: Theme.text, note: "Press I'm back when you're ready.")
        }
    }

    // MARK: Buttons

    @ViewBuilder private var actions: some View {
        switch model.status {
        case .working, .smartPaused:
            VStack(spacing: 8) {
                HStack(spacing: 8) {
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
                if !model.isHardcore, !model.canSnooze {
                    Text(model.snoozesLeftToday == 0 ? "No snoozes left today" : "No snoozes left for this break")
                        .font(Theme.rounded(12))
                        .foregroundStyle(Theme.tertiary)
                }
            }
        case .paused:
            Button("Resume") { model.resume() }
                .buttonStyle(PillButtonStyle(prominent: true, height: 34))
        case .away:
            EmptyView()
        case .breakDone:
            Button("I'm back") { model.finishBreak() }
                .buttonStyle(PillButtonStyle(prominent: true, height: 34))
        case .onBreak:
            EmptyView()
        }
    }

    private var showsPauseMenu: Bool {
        switch model.status {
        case .working, .smartPaused: return true
        default: return false
        }
    }

    private var pauseMenu: some View {
        Button {
            let menu = NSMenu()
            for (title, duration) in PauseOption.timed {
                menu.addItem(ClosureMenuItem(title: title) { model.pause(for: duration) })
            }
            menu.addItem(ClosureMenuItem(title: "Until tomorrow") { model.pauseUntilTomorrow() })
            menu.addItem(ClosureMenuItem(title: "Until I resume") { model.pause(for: nil) })
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        } label: {
            InfoRow(symbol: "pause.fill", color: Theme.sky, title: "Pause breaks", value: nil, chevron: true)
        }
        .buttonStyle(.plain)
    }

    // MARK: Values

    private var upcomingBreak: String {
        let s = model.settings
        let next: BreakKind
        switch model.status {
        case let .working(_, kind, _): next = kind
        default: next = .short
        }
        return next == .long ? "Long · \(Format.friendly(s.longBreak))" : "Short · \(Format.friendly(s.shortBreak))"
    }

    private var snoozesValue: String {
        if model.isHardcore { return "Off in Hardcore" }
        guard let left = model.snoozesLeftToday, let perDay = model.settings.strictness.snoozesPerDay else {
            return "Unlimited"
        }
        return "\(left) / \(perDay)"
    }
}

private struct HeroBlock: View {
    let symbol: String
    let tint: Color
    let caption: String
    let clock: String?
    let clockTint: Color
    var note: String? = nil

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(tint)
                .padding(.bottom, 4)
            Text(caption)
                .font(Theme.rounded(15, .medium))
                .foregroundStyle(Theme.secondary)
            if let clock {
                Text(clock)
                    .font(.system(size: 54, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(clockTint)
                    .contentTransition(.numericText(countsDown: true))
            }
            if let note {
                Text(note)
                    .font(Theme.rounded(13))
                    .foregroundStyle(Theme.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.top, clock == nil ? 4 : 0)
            }
        }
    }
}

struct InfoRow: View {
    let symbol: String
    let color: Color
    let title: String
    let value: String?
    var chevron = false
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, color: color)
            Text(title)
                .font(Theme.rounded(14.5, .medium))
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .font(Theme.rounded(14.5, .semibold).monospacedDigit())
                    .foregroundStyle(Theme.text.opacity(0.92))
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.tertiary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 46)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(chevron && hovering ? Theme.fill.opacity(2) : Theme.fill))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

extension SmartPauseReason {
    var headline: String {
        switch self {
        case .meeting: return "Paused for your meeting"
        case .screenSharing: return "Paused while you share your screen"
        case .video: return "Paused for video playback"
        }
    }

    var symbol: String {
        switch self {
        case .meeting: return "video.fill"
        case .screenSharing: return "rectangle.on.rectangle"
        case .video: return "play.rectangle.fill"
        }
    }
}

// MARK: - Stats

struct StatsView: View {
    @EnvironmentObject var model: AppModel
    @State private var selectedKey: String?

    private var keys: [String] {
        Array(Set(model.stats.sortedKeys + [model.todayKey])).sorted()
    }

    private var key: String { selectedKey ?? model.todayKey }

    var body: some View {
        let day = model.stats.day(key)
        let score = model.score(for: key)
        VStack(spacing: 14) {
            dayPicker
            ScoreGauge(score: score)
                .frame(height: 140)
            if score.value != nil {
                if !score.penalties.isEmpty {
                    VStack(spacing: 10) {
                        ForEach(score.penalties, id: \.label) { penalty in
                            HStack(spacing: 10) {
                                Circle().fill(penalty.kind.color).frame(width: 10, height: 10)
                                Text(penalty.label).font(Theme.rounded(14))
                                Spacer()
                                Text("▾\(penalty.points)")
                                    .font(Theme.rounded(13.5, .semibold).monospacedDigit())
                                    .foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.fill))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stroke))
                }
            }
            Text(score.verdict)
                .font(Theme.rounded(13))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                StatCell(title: "Screen time", value: Format.compact(day.screenTime))
                StatCell(title: "Breaks", value: "\(day.breaksTaken + day.naturalBreaks)")
                StatCell(title: "Longest stretch",
                         value: Format.compact(max(day.longestStretch, key == model.todayKey ? model.currentStretch : 0)))
            }
        }
    }

    private var dayPicker: some View {
        let index = keys.firstIndex(of: key) ?? keys.count - 1
        return HStack {
            Button { selectedKey = keys[max(0, index - 1)] } label: {
                Image(systemName: "chevron.left").frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .disabled(index == 0)
            Spacer()
            Text(key == model.todayKey ? "Today's Screen Score" : Self.title(for: key))
                .font(Theme.rounded(15, .semibold))
            Spacer()
            Button { selectedKey = keys[min(keys.count - 1, index + 1)] } label: {
                Image(systemName: "chevron.right").frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .disabled(index >= keys.count - 1)
        }
        .buttonStyle(.plain)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(Theme.secondary)
        .padding(.horizontal, 6)
        .frame(height: 38)
        .background(Capsule().fill(Theme.fill))
        .overlay(Capsule().strokeBorder(Theme.stroke))
    }

    static func title(for key: String) -> String {
        let parser = DateFormatter()
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: key) else { return key }
        let out = DateFormatter()
        out.dateFormat = "EEE, MMM d"
        return out.string(from: date)
    }
}

private struct StatCell: View {
    let title: String
    let value: String

    var body: some View {
        VStack(spacing: 3) {
            Text(value).font(Theme.rounded(16, .semibold).monospacedDigit())
            Text(title).font(Theme.rounded(11.5)).foregroundStyle(Theme.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.fill))
    }
}

extension Penalty.Kind {
    var color: Color {
        switch self {
        case .skipped: return Theme.pink
        case .snoozed: return Color(white: 0.7)
        case .overrun: return Theme.amber
        }
    }
}

/// Two arcs (gold = pacing, pink = breaks) with a dotted halo and the score in the middle.
struct ScoreGauge: View {
    let score: ScreenScore

    private static let sweep = 0.68 // fraction of a full circle

    private var pacing: Double {
        let lost = score.penalties.filter { $0.kind == .overrun }.reduce(0) { $0 + $1.points }
        return score.value == nil ? 0 : 1 - Double(lost) / 30
    }

    private var breaks: Double {
        let lost = score.penalties.filter { $0.kind != .overrun }.reduce(0) { $0 + $1.points }
        return score.value == nil ? 0 : 1 - Double(lost) / 40
    }

    var body: some View {
        ZStack {
            halo
            arc(1, width: 11, inset: 0).foregroundStyle(Theme.fill.opacity(1.6))
            arc(1, width: 11, inset: 18).foregroundStyle(Theme.fill.opacity(1.6))
            if score.value != nil {
                arc(pacing, width: 11, inset: 0)
                    .foregroundStyle(LinearGradient(colors: [Theme.amber, Theme.gold], startPoint: .leading, endPoint: .trailing))
                arc(breaks, width: 11, inset: 18)
                    .foregroundStyle(LinearGradient(colors: [Theme.pink.opacity(0.8), Theme.pink], startPoint: .leading, endPoint: .trailing))
            }
            if let value = score.value {
                Text("\(value)")
                    .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
            } else {
                Text("–")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.tertiary)
            }
        }
        .frame(width: 150, height: 150)
        .offset(y: 10)
        .animation(.easeOut(duration: 0.6), value: score.value)
    }

    private func arc(_ fraction: Double, width: CGFloat, inset: CGFloat) -> some View {
        Circle()
            .trim(from: 0, to: Self.sweep * max(0.001, min(1, fraction)))
            .stroke(style: StrokeStyle(lineWidth: width, lineCap: .round))
            .rotationEffect(.degrees(90 + (1 - Self.sweep) * 180))
            .padding(inset + width / 2)
    }

    private var halo: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let start = Angle.degrees(90 + (1 - Self.sweep) * 180)
            for ring in 0..<3 {
                let radius = size.width / 2 + 8 + CGFloat(ring) * 7
                let count = 26 + ring * 4
                for i in 0...count {
                    let t = Double(i) / Double(count)
                    let angle = start.radians + t * Self.sweep * 2 * .pi
                    let point = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
                    let fade = 0.35 - Double(ring) * 0.1
                    let dot = CGRect(x: point.x - 1.4, y: point.y - 1.4, width: 2.8, height: 2.8)
                    context.fill(Path(ellipseIn: dot), with: .color(.white.opacity(fade * (0.5 + 0.5 * sin(t * .pi)))))
                }
            }
        }
        .frame(width: 190, height: 190)
    }
}
