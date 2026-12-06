import AppKit
import SwiftUI
import PauseCore

/// The menu bar panel: "Now" and "Stats" tabs.
struct PopoverView: View {
    @EnvironmentObject var model: AppModel
    /// `-popoverTab stats` opens on Stats (testing aid).
    @State private var tab: Tab = LaunchArgs.string("popoverTab") == "stats" ? .stats : .now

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
        }
        .padding(16)
        .frame(width: 360)
        .background(
            LinearGradient(colors: [Theme.violet.opacity(0.16), .clear, Theme.pink.opacity(0.06)],
                           startPoint: .top, endPoint: .bottom)
        )
        .foregroundStyle(Theme.text)
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack {
            pauseButton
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
            .accessibilityLabel("Settings")
        }
        .padding(.bottom, 14)
    }

    /// Small pause icon that opens the pause menu (only while breaks are running).
    @ViewBuilder private var pauseButton: some View {
        switch model.status {
        case .working, .smartPaused:
            Button { PauseMenu.show(for: model) } label: {
                Image(systemName: "pause.circle.fill")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Pause breaks")
            .accessibilityLabel("Pause breaks")
        default:
            Color.clear.frame(width: 28, height: 28)
        }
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
        .accessibilityAddTraits(tab == value ? .isSelected : [])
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
            HStack(spacing: 8) {
                StatTile(symbol: "bolt.fill", color: Theme.amber,
                         value: Format.compact(model.currentStretch), label: "focus")
                StatTile(symbol: "leaf.fill", color: Theme.pink, value: nextBreakLength, label: nextBreakLabel)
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
                      clock: .until(model.now.addingTimeInterval(remaining)), clockTint: warning ? Theme.gold : Theme.text)
        case let .smartPaused(reason, remaining, waiting):
            HeroBlock(symbol: reason.symbol, tint: Theme.sky, caption: reason.headline,
                      clock: waiting ? nil : .until(model.now.addingTimeInterval(remaining)), clockTint: Theme.text,
                      note: waiting ? "Break held until you're done." : "Breaks are held until you're done.")
        case let .paused(until):
            if let until {
                HeroBlock(symbol: "pause.circle.fill", tint: Theme.secondary, caption: "Paused · resuming in",
                          clock: .until(until), clockTint: Theme.text)
            } else {
                HeroBlock(symbol: "pause.circle.fill", tint: Theme.secondary, caption: "Paused",
                          clock: nil, clockTint: Theme.text, note: "Paused until you resume.")
            }
        case let .away(since):
            HeroBlock(symbol: "moon.zzz.fill", tint: Theme.violet, caption: "Paused while you're away",
                      clock: .text(Format.clock(model.now.timeIntervalSince(since))), clockTint: Theme.secondary,
                      note: "Pause picks up again when you're back.")
        case let .onBreak(kind, remaining, _, _):
            HeroBlock(symbol: "leaf.fill", tint: Theme.mint,
                      caption: kind == .long ? "You're on a long break" : "You're on a break",
                      clock: .until(model.now.addingTimeInterval(remaining)), clockTint: Theme.text)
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
                                .accessibilityLabel("Snooze \(minutes) minute\(minutes == 1 ? "" : "s")")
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

    // MARK: Values

    private var nextKind: BreakKind {
        if case let .working(_, kind, _) = model.status { return kind }
        return model.nextBreakKind
    }

    private var nextBreakLength: String {
        Format.compact(nextKind == .long ? model.settings.longBreak : model.settings.shortBreak)
    }

    private var nextBreakLabel: String { nextKind == .long ? "long break" : "short break" }
}

private struct HeroBlock: View {
    enum Clock {
        /// Counts down to a moment, redrawn on exact second boundaries.
        case until(Date)
        /// A fixed piece of text (e.g. time away, counting up).
        case text(String)
    }

    let symbol: String
    let tint: Color
    let caption: String
    let clock: Clock?
    let clockTint: Color
    var note: String? = nil

    private static let clockFont = Font.system(size: 54, weight: .semibold, design: .rounded)

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                Text(caption)
                    .font(Theme.rounded(15, .medium))
                    .foregroundStyle(Theme.secondary)
            }
            switch clock {
            case let .until(endsAt):
                CountdownTimeline(endsAt: endsAt) { left in
                    RollingText(text: Format.clock(left), font: Self.clockFont, color: clockTint)
                }
            case let .text(text):
                RollingText(text: text, font: Self.clockFont, color: clockTint)
            case nil:
                EmptyView()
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
            weekStrip
            ScoreGauge(score: score)
                .padding(.top, 2)
            if score.value != nil {
                if !score.penalties.isEmpty {
                    VStack(spacing: 10) {
                        ForEach(score.penalties, id: \.label) { penalty in
                            HStack(spacing: 10) {
                                Circle().fill(penalty.kind.color).frame(width: 10, height: 10)
                                Text(penalty.label).font(Theme.rounded(14))
                                Spacer()
                                Text("−\(penalty.points)")
                                    .font(Theme.rounded(13.5, .semibold).monospacedDigit())
                                    .foregroundStyle(Theme.secondary)
                                    .accessibilityLabel("minus \(penalty.points) points")
                            }
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.fill))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.stroke))
                }
            }
            Text(score.verdict)
                .font(Theme.rounded(13))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            // Equal tiles, one line each, so the row stays even under the centred gauge.
            HStack(spacing: 6) {
                StatCell(title: "Screen time", value: Format.compact(day.screenTime))
                StatCell(title: "Breaks", value: "\(day.breaksTaken + day.naturalBreaks)")
                StatCell(title: "Longest",
                         value: Format.compact(max(day.longestStretch, key == model.todayKey ? model.currentStretch : 0)))
                if day.postureChecks > 0 {
                    StatCell(title: "Posture", value: "\(day.postureGood * 100 / day.postureChecks)%")
                }
            }
        }
    }

    /// The last 7 days as dots coloured by score; tap one to see that day.
    private var week: [String] {
        let cal = Calendar.current
        return (0..<7).reversed()
            .compactMap { cal.date(byAdding: .day, value: -$0, to: model.now) }
            .map { StatsStore.key(for: $0) }
    }

    private var weekStrip: some View {
        VStack(spacing: 10) {
            Text(key == model.todayKey ? "Today's Screen Score" : Self.title(for: key))
                .font(Theme.rounded(15, .semibold))
            HStack(spacing: 0) {
                ForEach(week, id: \.self) { dayKey in
                    let value = model.stats.days[dayKey] == nil && dayKey != model.todayKey
                        ? nil : model.score(for: dayKey).value
                    Button { selectedKey = dayKey == model.todayKey ? nil : dayKey } label: {
                        VStack(spacing: 6) {
                            Circle()
                                .fill(Self.dotColor(value))
                                .frame(width: 14, height: 14)
                                .overlay(Circle().strokeBorder(Color.white.opacity(dayKey == key ? 0.85 : 0), lineWidth: 1.5)
                                    .padding(-4))
                            Text(Self.weekday(for: dayKey))
                                .font(Theme.rounded(10.5, .semibold))
                                .foregroundStyle(dayKey == key ? Theme.text : Theme.tertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(Self.title(for: dayKey)), \(value.map { "score \($0)" } ?? "no score")")
                    .accessibilityAddTraits(dayKey == key ? .isSelected : [])
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .background(Capsule().fill(Theme.fill))
            .overlay(Capsule().strokeBorder(Theme.stroke))
        }
    }

    static func dotColor(_ value: Int?) -> Color {
        guard let value else { return Color.white.opacity(0.12) }
        if value >= 80 { return Theme.mint }
        if value >= 50 { return Theme.gold }
        return Theme.pink
    }

    static func weekday(for key: String) -> String {
        let parser = DateFormatter()
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: key) else { return "" }
        let out = DateFormatter()
        out.dateFormat = "EEEEE"
        return out.string(from: date)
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
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(title).font(Theme.rounded(11.5)).foregroundStyle(Theme.tertiary)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: 58)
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
            rings
        }
        .frame(width: Self.haloSize, height: Self.haloSize)
        // The circle is open at the bottom, so only the top ~3/4 is drawn: lay out just that part.
        .frame(height: Self.visibleHeight, alignment: .top)
        .animation(.easeOut(duration: 0.6), value: score.value)
    }

    private static let ringSize: CGFloat = 150
    private static let haloSize: CGFloat = 210
    private static let visibleHeight: CGFloat = 162

    private var rings: some View {
        ZStack {
            arc(1, width: 11, inset: 0).foregroundStyle(Theme.fill.opacity(1.6))
            arc(1, width: 11, inset: 18).foregroundStyle(Theme.fill.opacity(1.6))
            if score.value != nil {
                arc(pacing, width: 11, inset: 0)
                    .foregroundStyle(LinearGradient(colors: [Theme.amber, Theme.gold], startPoint: .leading, endPoint: .trailing))
                arc(breaks, width: 11, inset: 18)
                    .foregroundStyle(LinearGradient(colors: [Theme.pink.opacity(0.8), Theme.pink], startPoint: .leading, endPoint: .trailing))
            }
            if let value = score.value {
                // Sized to sit inside the inner ring, clear of both of its ends, even at 100.
                RollingText(text: "\(value)", font: .system(size: 36, weight: .bold, design: .rounded))
            } else {
                Text("–")
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.tertiary)
            }
        }
        .frame(width: Self.ringSize, height: Self.ringSize)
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
                let radius = Self.ringSize / 2 + 12 + CGFloat(ring) * 6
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
        .frame(width: Self.haloSize, height: Self.haloSize)
    }
}

/// The pause options menu, shown at the mouse.
@MainActor
enum PauseMenu {
    static func show(for model: AppModel) {
        let menu = NSMenu()
        for (title, duration) in PauseOption.timed {
            menu.addItem(ClosureMenuItem(title: title) { model.pause(for: duration) })
        }
        menu.addItem(ClosureMenuItem(title: "Until tomorrow") { model.pauseUntilTomorrow() })
        menu.addItem(ClosureMenuItem(title: "Until I resume") { model.pause(for: nil) })
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}

/// Small tile: coloured icon, a short value and a one-word label.
private struct StatTile: View {
    let symbol: String
    let color: Color
    let value: String
    let label: String

    var body: some View {
        HStack(spacing: 10) {
            IconTile(symbol: symbol, color: color, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(Theme.rounded(17, .semibold).monospacedDigit())
                Text(label)
                    .font(Theme.rounded(11.5))
                    .foregroundStyle(Theme.tertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.fill))
    }
}
