import AppKit
import AVFoundation
import SwiftUI
import PauseCore

/// The little camera window shown in the top-right corner during calibration and checks.
@MainActor
final class PosturePreviewController {
    private var panel: FloatingPanel?
    private var hideWork: DispatchWorkItem?

    func show(coach: PostureCoach) {
        hideWork?.cancel()
        guard panel == nil else { return }
        let panel = FloatingPanel(level: .statusBar)
        let host = NSHostingView(rootView: PosturePreviewView(coach: coach))
        host.frame.size = host.fittingSize
        panel.contentView = host
        panel.placeTopRight()
        panel.fadeIn()
        self.panel = panel
    }

    func hide(after delay: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel else { return }
                self.panel = nil
                panel.fadeOut()
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

struct PosturePreviewView: View {
    @ObservedObject var coach: PostureCoach
    static let size = CGSize(width: 304, height: 171)

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Color.black
                CameraPreview(session: coach.session)
                PoseOverlay(sample: coach.liveSample)
                if let ends = coach.countdownEnds {
                    countdown(until: ends)
                }
                if let result = coach.result {
                    Color.black.opacity(0.45)
                    Image(systemName: result.good ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 46, weight: .semibold))
                        .foregroundStyle(result.good ? Theme.mint : Theme.gold)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: coach.result?.text)

            HStack(spacing: 7) {
                if coach.session != nil {
                    Circle().fill(Color.green).frame(width: 7, height: 7)
                }
                Text(caption)
                    .font(Theme.rounded(13.5, .semibold))
                    .foregroundStyle(Theme.text.opacity(0.92))
            }
            .frame(height: 18)
        }
        .padding(12)
        .background(VisualEffect(material: .hudWindow))
        .background(Color.black.opacity(0.2))
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Theme.stroke))
        .environment(\.colorScheme, .dark)
    }

    private var caption: String {
        if let result = coach.result { return result.text }
        switch coach.activity {
        case .calibrating: return coach.countdownEnds.map { $0 > Date() } == true ? "Sit up straight" : "Hold still…"
        case .checking: return "Checking posture…"
        case .correcting: return "Fix your posture"
        case .idle: return "Posture"
        }
    }

    private func countdown(until ends: Date) -> some View {
        TimelineView(.periodic(from: Countdown.anchor(endsAt: ends, now: Date()), by: 1)) { context in
            let left = ends.timeIntervalSince(context.date)
            if left > 0 {
                RollingText(text: "\(Int(left.rounded(.up)))",
                            font: .system(size: 64, weight: .semibold, design: .rounded))
                    .shadow(color: .black.opacity(0.5), radius: 8)
            }
        }
    }
}

/// Live camera picture, mirrored like a mirror.
struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession?

    func makeNSView(context: Context) -> PreviewNSView { PreviewNSView() }

    func updateNSView(_ view: PreviewNSView, context: Context) {
        if view.previewLayer.session !== session { view.previewLayer.session = session }
    }

    final class PreviewNSView: NSView {
        let previewLayer = AVCaptureVideoPreviewLayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer = CALayer()
            previewLayer.videoGravity = .resizeAspectFill
            previewLayer.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
            layer?.addSublayer(previewLayer)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layout() {
            super.layout()
            previewLayer.frame = bounds
        }
    }
}

/// Dots on the eyes and shoulders, joined by thin lines, drawn over the mirrored picture.
struct PoseOverlay: View {
    let sample: PostureSample?

    var body: some View {
        Canvas { context, size in
            guard let s = sample else { return }
            // The picture fills the box keeping its aspect ratio; work out the visible part.
            let shownWidth = size.height * s.aspect
            let offsetX = (size.width - shownWidth) / 2
            func point(_ p: Point2) -> CGPoint {
                CGPoint(x: offsetX + (1 - p.x) * shownWidth, y: (1 - p.y) * size.height)
            }
            let leftEye = point(s.leftEye), rightEye = point(s.rightEye)
            let eyeMid = CGPoint(x: (leftEye.x + rightEye.x) / 2, y: (leftEye.y + rightEye.y) / 2)
            var lines = Path()
            lines.move(to: leftEye)
            lines.addLine(to: rightEye)
            if let l = s.leftShoulder, let r = s.rightShoulder {
                let ls = point(l), rs = point(r)
                let neck = CGPoint(x: (ls.x + rs.x) / 2, y: (ls.y + rs.y) / 2)
                lines.move(to: neck)
                lines.addLine(to: eyeMid)

                // A faint level line through the shoulders: they should sit on it.
                let half = abs(rs.x - ls.x) * 0.65
                var guide = Path()
                guide.move(to: CGPoint(x: neck.x - half, y: neck.y))
                guide.addLine(to: CGPoint(x: neck.x + half, y: neck.y))
                context.stroke(guide, with: .color(.white.opacity(0.35)),
                               style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))

                // Shoulder line: green when level, gold when tilted.
                let tilt = abs(atan2(rs.y - ls.y, rs.x - ls.x) * 180 / .pi)
                let level = min(tilt, 180 - tilt) <= 6
                let shoulderColor = level ? Theme.mint : Theme.gold
                var shoulderLine = Path()
                shoulderLine.move(to: ls)
                shoulderLine.addLine(to: rs)
                context.stroke(shoulderLine, with: .color(.black.opacity(0.35)), lineWidth: 8)
                context.stroke(shoulderLine, with: .color(shoulderColor), lineWidth: 5)
                for p in [ls, rs] {
                    let dot = CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16)
                    context.fill(Path(ellipseIn: dot.insetBy(dx: -2, dy: -2)), with: .color(.black.opacity(0.35)))
                    context.fill(Path(ellipseIn: dot), with: .color(shoulderColor))
                    context.fill(Path(ellipseIn: dot.insetBy(dx: 5, dy: 5)), with: .color(.white))
                }
            }
            context.stroke(lines, with: .color(.white.opacity(0.75)), lineWidth: 2.5)
            for p in [leftEye, rightEye] {
                let dot = CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)
                context.fill(Path(ellipseIn: dot.insetBy(dx: -1.5, dy: -1.5)), with: .color(.black.opacity(0.35)))
                context.fill(Path(ellipseIn: dot), with: .color(.white))
            }
        }
        .allowsHitTesting(false)
    }
}
