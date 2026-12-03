import Foundation

/// A point in a camera frame, normalised 0…1 (origin bottom-left, as Apple's Vision reports it).
public struct Point2: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Where the pose detector found your eyes and shoulders in one frame.
public struct PostureSample: Equatable, Sendable {
    public var leftEye: Point2
    public var rightEye: Point2
    public var leftShoulder: Point2?
    public var rightShoulder: Point2?
    /// Frame width / height, so angles are measured on the real picture, not the squashed 0…1 square.
    public var aspect: Double

    public init(leftEye: Point2, rightEye: Point2, leftShoulder: Point2?, rightShoulder: Point2?, aspect: Double) {
        self.leftEye = leftEye
        self.rightEye = rightEye
        self.leftShoulder = leftShoulder
        self.rightShoulder = rightShoulder
        self.aspect = aspect
    }
}

/// The few numbers a posture check compares. Nothing else from the camera is kept.
public struct PostureMetrics: Codable, Equatable, Sendable {
    /// Height of the eyes in the frame (0 bottom … 1 top). Sinks when you slouch.
    public var eyeY: Double
    /// Distance between the eyes. Grows when you lean in toward the screen.
    public var faceSize: Double
    /// Angle of the line through both eyes, in degrees.
    public var headTilt: Double
    /// Eyes above the shoulders, in shoulder widths. Shrinks when the head drops forward.
    public var headHeight: Double?
    /// Angle of the line through both shoulders, in degrees.
    public var shoulderTilt: Double?

    public init(eyeY: Double, faceSize: Double, headTilt: Double, headHeight: Double?, shoulderTilt: Double?) {
        self.eyeY = eyeY
        self.faceSize = faceSize
        self.headTilt = headTilt
        self.headHeight = headHeight
        self.shoulderTilt = shoulderTilt
    }

    public init(sample s: PostureSample) {
        let eyeMid = Point2(x: (s.leftEye.x + s.rightEye.x) / 2, y: (s.leftEye.y + s.rightEye.y) / 2)
        let eyeDX = (s.rightEye.x - s.leftEye.x) * s.aspect
        let eyeDY = s.rightEye.y - s.leftEye.y
        eyeY = eyeMid.y
        faceSize = hypot(eyeDX, eyeDY)
        headTilt = atan2(eyeDY, eyeDX) * 180 / .pi
        if let l = s.leftShoulder, let r = s.rightShoulder {
            let dx = (r.x - l.x) * s.aspect, dy = r.y - l.y
            let width = hypot(dx, dy)
            headHeight = width > 0 ? (eyeMid.y - (l.y + r.y) / 2) / width : nil
            shoulderTilt = atan2(dy, dx) * 180 / .pi
        } else {
            headHeight = nil
            shoulderTilt = nil
        }
    }

    /// Field-by-field median of several frames, so one bad frame doesn't decide the check.
    public static func median(_ list: [PostureMetrics]) -> PostureMetrics? {
        guard !list.isEmpty else { return nil }
        func mid(_ values: [Double]) -> Double {
            let v = values.sorted()
            return v.count % 2 == 1 ? v[v.count / 2] : (v[v.count / 2 - 1] + v[v.count / 2]) / 2
        }
        func midOptional(_ values: [Double?]) -> Double? {
            let present = values.compactMap { $0 }
            return present.count * 2 >= values.count && !present.isEmpty ? mid(present) : nil
        }
        return PostureMetrics(eyeY: mid(list.map(\.eyeY)),
                              faceSize: mid(list.map(\.faceSize)),
                              headTilt: mid(list.map(\.headTilt)),
                              headHeight: midOptional(list.map(\.headHeight)),
                              shoulderTilt: midOptional(list.map(\.shoulderTilt)))
    }
}

public enum PostureIssue: String, Codable, CaseIterable, Sendable {
    case slouching, leaningIn, headTilted, shouldersUneven

    public var advice: String {
        switch self {
        case .slouching: return "Sit up straight"
        case .leaningIn: return "Lean back from the screen"
        case .headTilted: return "Level your head"
        case .shouldersUneven: return "Even out your shoulders"
        }
    }
}

public enum PostureSensitivity: String, Codable, CaseIterable, Sendable {
    case gentle, normal, strict

    /// Multiplies every threshold: bigger = more forgiving.
    var factor: Double {
        switch self {
        case .gentle: return 1.4
        case .normal: return 1.0
        case .strict: return 0.6
        }
    }

    public var title: String {
        switch self {
        case .gentle: return "Gentle"
        case .normal: return "Normal"
        case .strict: return "Strict"
        }
    }
}

public struct PostureVerdict: Equatable, Sendable {
    /// 0…100, 100 = same as your calibrated posture.
    public var score: Int
    /// Problems found, worst first.
    public var issues: [PostureIssue]
    public var isGood: Bool { issues.isEmpty }
}

/// Compares a check against your calibrated "sitting well" posture.
public enum PostureEvaluator {
    // Thresholds at Normal sensitivity.
    static let headDrop = 0.15        // head 15% closer to the shoulders
    static let eyeDrop = 0.06         // eyes 6% of the frame lower
    static let leanIn = 0.18          // face 18% bigger
    static let headTiltDegrees = 12.0
    static let shoulderTiltDegrees = 8.0

    public static func evaluate(_ m: PostureMetrics, baseline b: PostureMetrics,
                                sensitivity: PostureSensitivity) -> PostureVerdict {
        let f = sensitivity.factor
        var slouch = max(0, b.eyeY - m.eyeY) / (eyeDrop * f)
        if let now = m.headHeight, let base = b.headHeight, base > 0 {
            slouch = max(slouch, max(0, (base - now) / base) / (headDrop * f))
        }
        var ratios: [(PostureIssue, Double)] = [
            (.slouching, slouch),
            (.leaningIn, b.faceSize > 0 ? max(0, m.faceSize / b.faceSize - 1) / (leanIn * f) : 0),
            (.headTilted, abs(m.headTilt - b.headTilt) / (headTiltDegrees * f)),
        ]
        if let now = m.shoulderTilt, let base = b.shoulderTilt {
            ratios.append((.shouldersUneven, abs(now - base) / (shoulderTiltDegrees * f)))
        }
        let penalty = ratios.reduce(0) { $0 + min($1.1, 2) * 20 }
        let issues = ratios.filter { $0.1 >= 1 }.sorted { $0.1 > $1.1 }.map(\.0)
        return PostureVerdict(score: max(0, Int((100 - penalty).rounded())), issues: issues)
    }
}

/// Decides when the next camera check is due: every N minutes of active screen time.
public struct PostureCheckClock {
    private var accumulated: TimeInterval = 0

    public init() {}

    /// True when a check should run now. Time keeps counting while checks aren't allowed;
    /// the check then runs as soon as they are.
    public mutating func tick(activeSeconds: TimeInterval, intervalMinutes: Int, allowed: Bool) -> Bool {
        accumulated += max(0, activeSeconds)
        guard allowed, accumulated >= TimeInterval(max(1, intervalMinutes) * 60) else { return false }
        accumulated = 0
        return true
    }

    public mutating func reset() { accumulated = 0 }
}
