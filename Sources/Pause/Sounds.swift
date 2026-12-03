import AppKit

/// Plays built-in macOS sounds.
enum Sounds {
    static let breakStart = "Glass"
    static let breakEnd = "Hero"
    static let nudge = "Tink"

    private static var playing: [NSSound] = []

    static func play(_ name: String, volume: Double) {
        guard let sound = NSSound(named: NSSound.Name(name))?.copy() as? NSSound else { return }
        sound.volume = Float(max(0, min(1, volume)))
        playing.append(sound)
        sound.play()
        playing.removeAll { !$0.isPlaying && $0 !== sound }
    }
}
