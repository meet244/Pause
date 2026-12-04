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



    public static let welcomeBack = "Welcome back. Fresh start."

    public static func breakTitle(_ kind: BreakKind) -> String {
        breakTitle(kind, excluding: nil)
    }

    /// A random prompt for this kind of break, never the same as `previous`.
    public static func breakTitle(_ kind: BreakKind, excluding previous: String?) -> String {
        let pool = (kind == .long ? longTitles : shortTitles).filter { $0 != previous }
        return pool.randomElement()!
    }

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
