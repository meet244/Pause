import Foundation

/// All rotating copy shown to the user. Written for Pause.
public enum Messages {
    public static let shortTitles = [
        "Look far away",
        "Give your eyes a rest",
        "Find the horizon",
        "Soften your gaze",
        "Let your eyes wander",
        "Look out the window",
        "Eyes off the screen",
        "A little pause",
        "Gaze into the distance",
        "Rest those eyes",
        "Unfocus for a moment",
    ]

    public static let shortSubtitles = [
        "Rest your eyes on something at least 20 feet away until the countdown ends.",
        "Pick the farthest thing you can see and let your eyes settle on it.",
        "Blink slowly and let your focus drift far away.",
        "Let your eye muscles relax. The screen can wait a few seconds.",
        "Look past the screen, as far as the room allows.",
    ]

    public static let longTitles = [
        "Stand up and stretch",
        "Take a proper break",
        "Walk it off",
        "Step away for a bit",
        "Move your body",
        "Refill and reset",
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
        (kind == .long ? longTitles : shortTitles).randomElement()!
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
