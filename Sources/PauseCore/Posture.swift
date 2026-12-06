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
    /// The camera's horizontal view angle in degrees, needed to turn eye spacing into centimetres.
    public var horizontalFOV: Double?
    /// Tip of the nose, when found: shows which way the head is turned.
    public var nose: Point2?

    public init(leftEye: Point2, rightEye: Point2, leftShoulder: Point2?, rightShoulder: Point2?, aspect: Double,
                horizontalFOV: Double? = nil, nose: Point2? = nil) {
        self.leftEye = leftEye
        self.rightEye = rightEye
        self.leftShoulder = leftShoulder
        self.rightShoulder = rightShoulder
        self.aspect = aspect
        self.horizontalFOV = horizontalFOV
        self.nose = nose
    }
}

/// Eyes, shoulders and nose can come from different detections (body pose, face landmarks)
/// or from different people in the picture. These checks keep only the parts that belong to you.
public enum PoseMatching {
    /// Shoulder width is about 6 eye spacings; head turns and partial views stretch that, so allow a wide range.
    static let shoulderToEyeRatio = 3.0...14.0

    /// Whether these shoulders can belong to the person with these eyes:
    /// the right size for that face, below the eyes, and roughly under the head.
    public static func shouldersFit(leftEye: Point2, rightEye: Point2, leftShoulder: Point2, rightShoulder: Point2,
                                    aspect: Double) -> Bool {
        let eyes = spacing(leftEye, rightEye, aspect)
        let width = spacing(leftShoulder, rightShoulder, aspect)
        guard eyes > 0, width > 0, shoulderToEyeRatio.contains(width / eyes) else { return false }
        let eyeMid = mid(leftEye, rightEye), shoulderMid = mid(leftShoulder, rightShoulder)
        guard eyeMid.y - shoulderMid.y > eyes * 0.5 else { return false }
        return abs(eyeMid.x - shoulderMid.x) * aspect <= width * 0.5
    }

    /// Whether a nose belongs to the face with these eyes: close to and a little below them.
    public static func noseFits(_ nose: Point2, leftEye: Point2, rightEye: Point2, aspect: Double) -> Bool {
        let eyes = spacing(leftEye, rightEye, aspect)
        let eyeMid = mid(leftEye, rightEye)
        guard eyes > 0 else { return false }
        return abs(nose.x - eyeMid.x) * aspect <= eyes * 1.2 && abs(nose.y - eyeMid.y) <= eyes * 1.5
    }

    private static func spacing(_ a: Point2, _ b: Point2, _ aspect: Double) -> Double {
        hypot((b.x - a.x) * aspect, b.y - a.y)
    }

    private static func mid(_ a: Point2, _ b: Point2) -> Point2 {
        Point2(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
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
    /// Estimated distance from the camera (≈ the screen), in centimetres.
    public var distanceCm: Double?
    /// How far the nose sits from the middle of the eyes, in eye spacings (0 = facing the camera).
    /// Turning the head toward another screen moves it sideways.
    public var turn: Double?

    /// Average distance between a grown-up's pupils.
    public static let averageEyeSpacingCm = 6.3

    public init(eyeY: Double, faceSize: Double, headTilt: Double, headHeight: Double?, shoulderTilt: Double?,
                distanceCm: Double? = nil, turn: Double? = nil) {
        self.eyeY = eyeY
        self.faceSize = faceSize
        self.headTilt = headTilt
        self.headHeight = headHeight
        self.shoulderTilt = shoulderTilt
        self.distanceCm = distanceCm
        self.turn = turn
    }

    public init(sample s: PostureSample) {
        let eyeMid = Point2(x: (s.leftEye.x + s.rightEye.x) / 2, y: (s.leftEye.y + s.rightEye.y) / 2)
        let eyeDX = (s.rightEye.x - s.leftEye.x) * s.aspect
        let eyeDY = s.rightEye.y - s.leftEye.y
        eyeY = eyeMid.y
        faceSize = hypot(eyeDX, eyeDY)
        headTilt = atan2(eyeDY, eyeDX) * 180 / .pi
        // Pinhole camera: real eye spacing × focal length ÷ eye spacing in the picture.
        // faceSize is in frame heights, so the focal length is in frame heights too.
        if let fov = s.horizontalFOV, fov > 0, faceSize > 0 {
            let focal = s.aspect / (2 * tan(fov / 2 * .pi / 180))
            distanceCm = Self.averageEyeSpacingCm * focal / faceSize
        } else {
            distanceCm = nil
        }
        if let nose = s.nose, eyeDX > 0 {
            turn = (nose.x - eyeMid.x) * s.aspect / eyeDX
        } else {
            turn = nil
        }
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
                              shoulderTilt: midOptional(list.map(\.shoulderTilt)),
                              distanceCm: midOptional(list.map(\.distanceCm)),
                              turn: midOptional(list.map(\.turn)))
    }
}

public enum PostureIssue: String, Codable, CaseIterable, Sendable {
    case tooClose, slouching, leaningIn, headTilted, shouldersUneven

    public var advice: String {
        switch self {
        case .tooClose: return "Move back from the screen"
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
    /// How far past its limit the worst problem is (1 = just over, 2 = twice as far).
    public var severity: Double

    public init(score: Int, issues: [PostureIssue], severity: Double) {
        self.score = score
        self.issues = issues
        self.severity = severity
    }

    public var isGood: Bool { issues.isEmpty }
    /// Really bad (e.g. very close to the screen): worth the big correction panel.
    public var isSevere: Bool { !issues.isEmpty && (severity >= 1.75 || score < 50) }
}

/// Compares a check against your calibrated "sitting well" posture.
public enum PostureEvaluator {
    // Thresholds at Normal sensitivity.
    static let headDrop = 0.15        // head 15% closer to the shoulders
    static let eyeDrop = 0.06         // eyes 6% of the frame lower
    static let leanIn = 0.18          // face 18% bigger
    static let headTiltDegrees = 12.0
    static let shoulderTiltDegrees = 8.0
    /// Sitting straight means level shoulders: more than this off horizontal counts as uneven.
    static let levelShoulderDegrees = 6.0

    /// Minimum distance suggested by a calibration: 90% of where you sat, rounded down to 5 cm, 30–80 cm.
    public static func suggestedMinimumDistance(calibratedAt distance: Double?) -> Int? {
        guard let distance, distance > 0 else { return nil }
        let rounded = Int(distance * 0.9 / 5) * 5
        return min(80, max(30, rounded))
    }

    /// Head turned this much further than when you calibrated (in eye spacings, about 20°):
    /// you're looking at another screen, and the frame says nothing about your posture.
    static let turnLimit = 0.15

    /// Needs a calibration that recorded the head's direction; older ones can't tell, so nothing is left out.
    public static func isTurnedAway(_ m: PostureMetrics, baseline b: PostureMetrics) -> Bool {
        guard let turn = m.turn, let base = b.turn else { return false }
        return abs(turn - base) > turnLimit
    }

    /// Any distance under the minimum counts as at least this bad, so it always opens the big panel.
    static let tooCloseFloor = 1.75

    public static func evaluate(_ m: PostureMetrics, baseline b: PostureMetrics,
                                sensitivity: PostureSensitivity, minDistanceCm: Double? = nil) -> PostureVerdict {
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
        if let now = m.shoulderTilt {
            var uneven = abs(now) / (levelShoulderDegrees * f)
            if let base = b.shoulderTilt {
                uneven = max(uneven, abs(now - base) / (shoulderTiltDegrees * f))
            }
            ratios.append((.shouldersUneven, uneven))
        }
        if let distance = m.distanceCm, let minimum = minDistanceCm, distance < minimum {
            ratios.append((.tooClose, max(tooCloseFloor, 1 + (minimum - distance) / (minimum * 0.15))))
        }
        let penalty = ratios.reduce(0) { $0 + min($1.1, 2) * 20 }
        let issues = ratios.filter { $0.1 >= 1 }.sorted { $0.1 > $1.1 }.map(\.0)
        return PostureVerdict(score: max(0, Int((100 - penalty).rounded())), issues: issues,
                              severity: ratios.map(\.1).max() ?? 0)
    }
}

/// Decides when the next camera check is due: every N minutes of active screen time,
/// waiting twice as long after each check that finds nobody in view (up to an hour).
public struct PostureCheckClock {
    public static let maxIntervalMinutes = 60

    private var accumulated: TimeInterval = 0
    private var misses = 0

    public init() {}

    /// The wait right now, in minutes, after any back-off.
    public func currentIntervalMinutes(base: Int) -> Int {
        let base = max(1, base)
        var minutes = base
        for _ in 0..<misses where minutes < Self.maxIntervalMinutes { minutes *= 2 }
        return min(minutes, max(base, Self.maxIntervalMinutes))
    }

    /// True when a check should run now. Time keeps counting while checks aren't allowed;
    /// the check then runs as soon as they are.
    public mutating func tick(activeSeconds: TimeInterval, intervalMinutes: Int, allowed: Bool) -> Bool {
        accumulated += max(0, activeSeconds)
        guard allowed, accumulated >= TimeInterval(currentIntervalMinutes(base: intervalMinutes) * 60) else {
            return false
        }
        accumulated = 0
        return true
    }

    /// Active seconds left until the next check.
    public func secondsUntilNext(intervalMinutes: Int) -> Int {
        max(0, currentIntervalMinutes(base: intervalMinutes) * 60 - Int(accumulated))
    }

    /// The last check found nobody: wait longer next time.
    public mutating func nobodySeen() { misses += 1 }

    /// The last check caught you looking at another screen: try again in `seconds` of screen time.
    public mutating func retry(in seconds: TimeInterval, intervalMinutes: Int) {
        accumulated = max(0, TimeInterval(currentIntervalMinutes(base: intervalMinutes) * 60) - seconds)
    }

    /// The last check saw you: back to the normal interval.
    public mutating func personSeen() { misses = 0 }

    public mutating func reset() {
        accumulated = 0
        misses = 0
    }
}

/// Watches live verdicts while you fix a really bad posture.
public struct PostureRecovery {
    public enum State: Equatable, Sendable { case correcting, recovered, timedOut }

    /// Good posture has to hold this long to count.
    public static let holdGood: TimeInterval = 1.5
    /// Stop watching after this long, fixed or not.
    public static let giveUpAfter: TimeInterval = 90
    static let goodScore = 75

    private let started: Date
    private var goodSince: Date?

    public init(started: Date) {
        self.started = started
    }

    public mutating func update(_ verdict: PostureVerdict, at now: Date) -> State {
        if verdict.isGood, verdict.score >= Self.goodScore {
            if goodSince == nil { goodSince = now }
            if let since = goodSince, now.timeIntervalSince(since) >= Self.holdGood { return .recovered }
        } else {
            goodSince = nil
        }
        return now.timeIntervalSince(started) >= Self.giveUpAfter ? .timedOut : .correcting
    }

    /// 0…1 for the on-screen bar: 1 once posture is good.
    public static func progress(of verdict: PostureVerdict) -> Double {
        if verdict.isGood, verdict.score >= goodScore { return 1 }
        return min(1, max(0, Double(verdict.score - 40) / 60))
    }
}
