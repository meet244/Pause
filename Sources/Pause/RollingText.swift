import SwiftUI
import PauseCore

/// Text whose characters roll like an odometer when they change:
/// the old digit slides down and out while the new one drops in from above.
struct RollingText: View {
    let text: String
    let font: Font
    var color: Color = Theme.text

    var body: some View {
        let chars = Array(text)
        HStack(spacing: 0) {
            // Identify slots from the right, so the seconds digit keeps its slot when "10:00" becomes "9:59".
            ForEach(Array(chars.enumerated()), id: \.offset) { index, char in
                RollingCharacter(char: char, font: font, color: color)
                    .id(chars.count - index)
            }
        }
        .fixedSize()
        // VoiceOver reads the whole value ("4:32"), not one digit at a time.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

private struct RollingCharacter: View {
    let char: Character
    let font: Font
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Text(String(char))
                .font(font)
                .monospacedDigit()
                .foregroundStyle(color)
                .id(char)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .move(edge: .top).combined(with: .opacity),
                    removal: .move(edge: .bottom).combined(with: .opacity)))
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.5, dampingFraction: 0.86), value: char)
        .clipped()
        .mask(
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.12),
                .init(color: .black, location: 0.88),
                .init(color: .clear, location: 1),
            ], startPoint: .top, endPoint: .bottom)
        )
    }
}

/// Redraws once a second exactly on the countdown's own second boundaries,
/// so every number shows (no 46 → 44 jumps from an out-of-step app timer).
struct CountdownTimeline<Content: View>: View {
    let endsAt: Date
    @ViewBuilder let content: (TimeInterval) -> Content

    var body: some View {
        TimelineView(.periodic(from: Countdown.anchor(endsAt: endsAt, now: Date()), by: 1)) { context in
            content(max(0, endsAt.timeIntervalSince(context.date)))
        }
    }
}
