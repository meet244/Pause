import AppKit
import SwiftUI

/// Shared look: dark glass, white text, sunset accents.
enum Theme {
    static let text = Color.white
    static let secondary = Color.white.opacity(0.62)
    static let tertiary = Color.white.opacity(0.4)
    static let fill = Color.white.opacity(0.07)
    static let fillStrong = Color.white.opacity(0.16)
    static let stroke = Color.white.opacity(0.14)

    static let gold = Color(red: 0.98, green: 0.76, blue: 0.27)
    static let amber = Color(red: 0.86, green: 0.62, blue: 0.13)
    static let pink = Color(red: 0.96, green: 0.45, blue: 0.86)
    static let violet = Color(red: 0.55, green: 0.42, blue: 0.98)
    static let sky = Color(red: 0.35, green: 0.62, blue: 0.98)
    static let mint = Color(red: 0.36, green: 0.82, blue: 0.62)

    static let sunset = LinearGradient(
        colors: [Color(red: 0.98, green: 0.62, blue: 0.33), Color(red: 0.93, green: 0.36, blue: 0.55),
                 Color(red: 0.42, green: 0.30, blue: 0.86)],
        startPoint: .bottomLeading, endPoint: .topTrailing)

    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

/// AppKit blur behind SwiftUI content.
struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.state = .active
        view.material = material
        view.blendingMode = blending
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blending
    }
}

/// Small coloured rounded square holding an SF Symbol.
struct IconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 28

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(LinearGradient(colors: [color, color.opacity(0.72)], startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white))
    }
}

/// The app icon drawn in SwiftUI (used in pop-ups).
struct AppGlyph: View {
    var size: CGFloat = 44

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(Theme.sunset)
            .frame(width: size, height: size)
            .overlay(Image(systemName: "eye").font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white))
            .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
    }
}

/// Capsule buttons used across popover, pop-up and break screen.
struct PillButtonStyle: ButtonStyle {
    var prominent = false
    var height: CGFloat = 32

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, prominent: prominent, height: height)
    }

    private struct PillBody: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        let height: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(Theme.rounded(13.5, .semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(.white.opacity(isEnabled ? 1 : 0.35))
                .padding(.horizontal, 13)
                .frame(height: height)
                .background(
                    Capsule().fill(prominent ? Theme.fillStrong.opacity(hovering ? 1.4 : 1)
                                             : Color.white.opacity(hovering && isEnabled ? 0.08 : 0)))
                .overlay(Capsule().strokeBorder(prominent ? Color.clear : Theme.stroke, lineWidth: 1))
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(Capsule())
                .onHover { hovering = $0 }
        }
    }
}
