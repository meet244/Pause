import Foundation

/// All rotating copy shown to the user. Written for Pause.
public enum Messages {
    /// Quick seated moves for a 20-second break. Each names a part that stiffens from sitting.
    public static let shortTitles = [
        "Roll your shoulders back slowly",
        "Ear to shoulder, then switch sides",
        "Shrug up, hold, and let go",
        "Squeeze your shoulder blades together",
        "Turn your neck left, then right",
        "Tuck your chin, lengthen your neck",
        "Reach both arms high, stretch your spine",
        "Twist your upper back to each side",
        "Round your back, then sit tall",
        "Open your chest, hands behind you",
        "Circle your wrists both ways",
        "Spread your fingers, stretch your wrists",
        "Straighten one leg, then the other",
        "Circle your ankles, point your toes",
        "Sit tall and stack your spine",
        "Lean forward, stretch your lower back",
    ]

    public static let shortSubtitles = [
        "Rest your eyes on something at least 20 feet away until the countdown ends.",
        "Pick the farthest thing you can see and let your eyes settle on it.",
        "Blink slowly and let your focus drift far away.",
        "Let your eye muscles relax. The screen can wait a few seconds.",
        "Look past the screen, as far as the room allows.",
    ]

    /// Stand-up stretches for a long break.
    public static let longTitles = [
        "Stand up and reach for your toes",
        "Lunge on each side to open your hips",
        "Hands on hips, lean back to stretch your spine",
        "Do ten slow squats for your legs",
        "Heel forward, lean in to stretch your hamstrings",
        "Round and arch your back, slowly, five times",
        "Walk around and roll your shoulders",
        "Cross your ankle over your knee to stretch your hips",
        "Stand tall, reach up, and side-bend each way",
        "Stretch your calves against a wall",
    ]

    public static let longSubtitles = [
        "Stand up, roll your shoulders and get some water. Your screen will be here when you're back.",
        "Take a short walk and let your thoughts wander until the timer ends.",
        "Stretch your neck, back and wrists. Breathe deeply.",
        "Get a glass of water and look out of a window for a while.",
    ]

    public static let warningLines = [
        "Almost time. Your eyes will thank you.",
        "A short break is coming up.",
        "Wrap up your thought. A break is near.",
        "Get ready to look away for a moment.",
        "Your next break is just around the corner.",
    ]

    public static let welcomeBack = "Welcome back. Fresh start."

    public static func breakTitle(_ kind: BreakKind) -> String {
        breakTitle(kind, excluding: nil)
    }

    /// A random prompt for this kind of break, never the same as `previous`.
    public static func breakTitle(_ kind: BreakKind, excluding previous: String?) -> String {
        let pool = (kind == .long ? longTitles : shortTitles).filter { $0 != previous }
        return pool.randomElement()!
    }

    public static func breakSubtitle(_ kind: BreakKind) -> String {
        (kind == .long ? longSubtitles : shortSubtitles).randomElement()!
    }

    public static func warningLine() -> String { warningLines.randomElement()! }

    public static func nudge(_ kind: NudgeKind) -> (symbol: String, text: String) {
        switch kind {
        case .blink: return ("eye", "Blink slowly a few times.")
        case .posture: return ("figure.stand", "Sit up straight, relax your shoulders.")
        case .water: return ("drop.fill", "Take a sip of water.")
        }
    }

    public static func nudgeTitle(_ kind: NudgeKind) -> String {
        switch kind {
        case .blink: return "Blink"
        case .posture: return "Posture"
        case .water: return "Water"
        }
    }
}
