import AppKit

/// Plays Pause's bundled sounds (falls back to a built-in macOS sound by name).
enum Sounds {
    // Pause's own sounds (made by scripts/make-sounds.py, bundled in the app).
    static let breakStart = "break-start"
    static let breakEnd = "break-end"
    static let nudge = "reminder"

    private static var playing: [NSSound] = []

    static func play(_ name: String, volume: Double) {
        let bundled = Bundle.main.url(forResource: name, withExtension: "wav")
            .flatMap { NSSound(contentsOf: $0, byReference: true) }
        guard let sound = bundled ?? (NSSound(named: NSSound.Name(name))?.copy() as? NSSound) else { return }
        sound.volume = Float(max(0, min(1, volume)))
        playing.append(sound)
        sound.play()
        playing.removeAll { !$0.isPlaying && $0 !== sound }
    }
}
