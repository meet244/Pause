import AVFoundation
import Combine
import SwiftUI
import Vision
import PauseCore

enum PostureCameraError: Error {
    case notAllowed, noCamera, nobodyFound, busy
}

/// Turns the camera on for a moment (or, while you fix a really bad posture, keeps it on),
/// finds your eyes and shoulders with Apple's on-device pose detector (Vision), and never stores frames.
final class PostureCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    static let warmUp: TimeInterval = 0.8   // let exposure settle
    static let window: TimeInterval = 1.4   // then read frames for this long
    static let hardLimit: TimeInterval = 4  // a check never keeps the camera on longer than this
    /// Calibration first gives you a 3-second countdown to sit up straight.
    static let calibrationLeadIn: TimeInterval = 3
    /// macOS doesn't report this camera's view angle, so distance uses a typical laptop camera's.
    static let assumedHorizontalFOV = 72.0

    /// Live hooks for the on-screen camera views (called on the main thread).
    var onStart: ((AVCaptureSession) -> Void)?
    var onSample: ((PostureSample?) -> Void)?

    static var isAuthorized: Bool { AVCaptureDevice.authorizationStatus(for: .video) == .authorized }

    static func requestAccess() async -> Bool {
        if isAuthorized { return true }
        return await AVCaptureDevice.requestAccess(for: .video)
    }

    private let sessionQueue = DispatchQueue(label: "pause.posture.session")
    private let frameQueue = DispatchQueue(label: "pause.posture.frames")

    // Touched only on frameQueue.
    private var session: AVCaptureSession?
    private var started = Date()
    private var warmUp = PostureCamera.warmUp
    private var frames = 0
    private var samples: [PostureMetrics] = []
    private var continuation: CheckedContinuation<PostureMetrics, Error>?
    /// Set while in live mode: gets the metrics of every analysed frame (nil = nobody found).
    private var liveHandler: ((PostureMetrics?) -> Void)?

    private static var device: AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
            ?? AVCaptureDevice.default(for: .video)
    }

    /// Measures your posture from a ~2 second look through the camera (after `warmUp`).
    func measure(warmUp: TimeInterval = PostureCamera.warmUp) async throws -> PostureMetrics {
        guard Self.isAuthorized else { throw PostureCameraError.notAllowed }
        guard let device = Self.device else { throw PostureCameraError.noCamera }

        return try await withCheckedThrowingContinuation { cont in
            frameQueue.async {
                guard self.session == nil else {
                    cont.resume(throwing: PostureCameraError.busy)
                    return
                }
                guard let session = self.makeSession(device) else {
                    cont.resume(throwing: PostureCameraError.noCamera)
                    return
                }
                self.continuation = cont
                self.samples = []
                self.warmUp = warmUp
                self.begin(session)
                let limit = warmUp + Self.hardLimit - Self.warmUp
                self.frameQueue.asyncAfter(deadline: .now() + limit) { self.finish() }
            }
        }
    }

    /// Keeps the camera on, reporting every few frames, until `stopLive()`.
    func startLive(_ handler: @escaping (PostureMetrics?) -> Void) throws {
        guard Self.isAuthorized else { throw PostureCameraError.notAllowed }
        guard let device = Self.device else { throw PostureCameraError.noCamera }
        frameQueue.async {
            guard self.session == nil, let session = self.makeSession(device) else { return }
            self.liveHandler = handler
            self.begin(session)
        }
    }

    func stopLive() {
        frameQueue.async {
            guard self.liveHandler != nil else { return }
            self.liveHandler = nil
            self.stopSession()
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard continuation != nil || liveHandler != nil else { return }
        let elapsed = Date().timeIntervalSince(started)
        frames += 1
        // Every 3rd frame: find the points (shown live) and measure.
        if frames % 3 == 1, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let sample = Self.sample(from: pixels)
            let onSample = self.onSample
            DispatchQueue.main.async { onSample?(sample) }
            let metrics = sample.map(PostureMetrics.init(sample:))
            if let live = liveHandler {
                if elapsed >= Self.warmUp { DispatchQueue.main.async { live(metrics) } }
                return
            }
            if elapsed >= warmUp, let metrics { samples.append(metrics) }
        }
        if continuation != nil, elapsed >= warmUp + Self.window { finish() }
    }

    // MARK: frameQueue helpers

    private func makeSession(_ device: AVCaptureDevice) -> AVCaptureSession? {
        let session = AVCaptureSession()
        // 1280x720 shows the shoulders; the small 640x480 picture found nothing on this Mac.
        session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return nil }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: frameQueue)
        guard session.canAddOutput(output) else { return nil }
        session.addOutput(output)
        return session
    }

    private func begin(_ session: AVCaptureSession) {
        self.session = session
        frames = 0
        started = Date()
        let onStart = self.onStart
        DispatchQueue.main.async { onStart?(session) }
        sessionQueue.async { session.startRunning() }
    }

    private func stopSession() {
        if let session { sessionQueue.async { session.stopRunning() } }
        session = nil
    }

    /// Stops a measurement and hands back the result.
    private func finish() {
        guard let cont = continuation else { return }
        continuation = nil
        stopSession()
        if let metrics = PostureMetrics.median(samples) {
            cont.resume(returning: metrics)
        } else {
            cont.resume(throwing: PostureCameraError.nobodyFound)
        }
    }

    /// Eyes and shoulders from one frame: body pose first, face landmarks as a fallback for the eyes.
    static func sample(from pixels: CVPixelBuffer) -> PostureSample? {
        let aspect = Double(CVPixelBufferGetWidth(pixels)) / Double(max(1, CVPixelBufferGetHeight(pixels)))
        let body = VNDetectHumanBodyPoseRequest()
        let face = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up).perform([body, face])

        var eyes: [Point2] = []
        var shoulders: [Point2] = []
        if let pose = body.results?.first, let points = try? pose.recognizedPoints(.all) {
            func point(_ joint: VNHumanBodyPoseObservation.JointName) -> Point2? {
                guard let p = points[joint], p.confidence > 0.3 else { return nil }
                return Point2(x: Double(p.location.x), y: Double(p.location.y))
            }
            eyes = [point(.leftEye), point(.rightEye)].compactMap { $0 }
            shoulders = [point(.leftShoulder), point(.rightShoulder)].compactMap { $0 }
        }
        if eyes.count < 2, let f = face.results?.first, let landmarks = f.landmarks,
           let l = landmarks.leftPupil?.normalizedPoints.first, let r = landmarks.rightPupil?.normalizedPoints.first {
            let box = f.boundingBox
            func toImage(_ p: CGPoint) -> Point2 {
                Point2(x: Double(box.minX + p.x * box.width), y: Double(box.minY + p.y * box.height))
            }
            eyes = [toImage(l), toImage(r)]
        }
        guard eyes.count == 2 else { return nil }
        // Order left-to-right in the picture so angles mean the same thing on every frame.
        let e = eyes.sorted { $0.x < $1.x }
        let s = shoulders.count == 2 ? shoulders.sorted { $0.x < $1.x } : []
        return PostureSample(leftEye: e[0], rightEye: e[1], leftShoulder: s.first, rightShoulder: s.last,
                             aspect: aspect, horizontalFOV: assumedHorizontalFOV)
    }
}

/// Runs calibration, checks and live corrections; keeps the latest result for Settings.
@MainActor
final class PostureCoach: ObservableObject {
    enum Activity: Equatable { case idle, checking, calibrating, correcting }

    @Published private(set) var activity: Activity = .idle
    /// Live camera session while the camera is on (nil otherwise).
    @Published private(set) var session: AVCaptureSession?
    /// Points found in the latest frame.
    @Published private(set) var liveSample: PostureSample?
    /// When the calibration countdown reaches zero.
    @Published private(set) var countdownEnds: Date?
    /// Shown at the end of a check or calibration, then the small window closes.
    @Published private(set) var result: (text: String, good: Bool)?
    @Published private(set) var lastVerdict: PostureVerdict?
    @Published private(set) var lastCheck: Date?
    @Published private(set) var lastDistance: Double?
    /// A short problem to show in Settings (camera off, nobody in view…).
    @Published var problem: String?
    /// The last check or calibration found nobody in front of the camera.
    private(set) var lastFoundNobody = false

    // Correction panel state.
    @Published private(set) var liveVerdict: PostureVerdict?
    @Published private(set) var liveDistance: Double?
    @Published private(set) var correctionDone = false
    @Published var panelVisible = false
    private(set) var minDistance: Double?

    /// Called whenever the camera is (still) on, so smart pause ignores our own camera use.
    var willUseCamera: (() -> Void)?

    private let camera = PostureCamera()
    private let preview = PosturePreviewController()
    private let correction = CorrectionPanelController()
    private var recovery: PostureRecovery?
    private var recent: [PostureMetrics] = []
    private var correctionID = 0
    private var lastCameraNotice = Date.distantPast
    /// When you were last seen during a live correction.
    private var lastSeen = Date()
    /// Nobody in view this long during a correction: you've left, so close it.
    static let goneAfter: TimeInterval = 8

    init() {
        camera.onStart = { [weak self] session in
            MainActor.assumeIsolated { self?.session = session }
        }
        camera.onSample = { [weak self] sample in
            MainActor.assumeIsolated { self?.liveSample = sample }
        }
    }

    // MARK: Calibrate and check

    func calibrate() async -> PostureMetrics? {
        guard activity == .idle else { return nil }
        activity = .calibrating
        defer { activity = .idle }
        countdownEnds = Date().addingTimeInterval(PostureCamera.calibrationLeadIn)
        let metrics = await measure(warmUp: PostureCamera.calibrationLeadIn, showPreview: true)
        countdownEnds = nil
        finish(metrics == nil ? (problemShort, false) : ("Saved as your good posture", true))
        return metrics
    }

    func check(baseline: PostureMetrics, sensitivity: PostureSensitivity,
               minDistance: Double?) async -> PostureVerdict? {
        guard activity == .idle else { return nil }
        activity = .checking
        defer { if activity == .checking { activity = .idle } }
        // Checks are silent: no window while measuring, and nothing at all when posture is good.
        guard let metrics = await measure(warmUp: PostureCamera.warmUp, showPreview: false) else {
            session = nil
            liveSample = nil
            return nil
        }
        let verdict = PostureEvaluator.evaluate(metrics, baseline: baseline, sensitivity: sensitivity,
                                                minDistanceCm: minDistance)
        lastVerdict = verdict
        lastCheck = Date()
        lastDistance = metrics.distanceCm
        session = nil
        liveSample = nil
        if !verdict.isGood {
            // Something's off: open the live panel and help fix it.
            activity = .idle
            startCorrection(baseline: baseline, sensitivity: sensitivity, minDistance: minDistance,
                            first: verdict, distance: metrics.distanceCm)
        }
        return verdict
    }

    /// Shows the result for a moment, then closes the small camera window.
    private func finish(_ outcome: (String, Bool)) {
        session = nil
        liveSample = nil
        result = (outcome.0, outcome.1)
        preview.hide(after: 1.6)
    }

    private var problemShort: String {
        problem == nil ? "Couldn't measure" : "Couldn't see you"
    }

    private func measure(warmUp: TimeInterval, showPreview: Bool) async -> PostureMetrics? {
        willUseCamera?()
        result = nil
        liveSample = nil
        if showPreview { preview.show(coach: self) }
        lastFoundNobody = false
        do {
            let metrics = try await camera.measure(warmUp: warmUp)
            problem = nil
            return metrics
        } catch PostureCameraError.notAllowed {
            problem = "Camera access is off. Allow Pause in System Settings → Privacy & Security → Camera."
        } catch PostureCameraError.noCamera {
            problem = "No camera found."
        } catch PostureCameraError.nobodyFound {
            lastFoundNobody = true
            problem = "Couldn't see your eyes and shoulders. Sit in front of the camera with some light on your face."
        } catch {
            problem = nil
        }
        return nil
    }

    // MARK: Live correction (really bad posture)

    /// Opens the big panel and watches live until your posture and distance are good again.
    func startCorrection(baseline: PostureMetrics, sensitivity: PostureSensitivity, minDistance: Double?,
                         first: PostureVerdict, distance: Double?) {
        guard activity == .idle else { return }
        activity = .correcting
        correctionID += 1
        let id = correctionID
        self.minDistance = minDistance
        liveVerdict = first
        liveDistance = distance
        correctionDone = false
        recovery = PostureRecovery(started: Date())
        recent = []
        lastSeen = Date()
        liveSample = nil
        correction.show(coach: self)
        noteCameraUse()
        do {
            try camera.startLive { [weak self] metrics in
                MainActor.assumeIsolated {
                    self?.handleLive(metrics, baseline: baseline, sensitivity: sensitivity, id: id)
                }
            }
        } catch {
            stopCorrection()
            return
        }
        // Safety net: even if nobody is in view, stop after the give-up time.
        DispatchQueue.main.asyncAfter(deadline: .now() + PostureRecovery.giveUpAfter + 2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.correctionID == id, self.activity == .correcting else { return }
                self.stopCorrection()
            }
        }
    }

    private func handleLive(_ metrics: PostureMetrics?, baseline: PostureMetrics,
                            sensitivity: PostureSensitivity, id: Int) {
        guard id == correctionID, activity == .correcting, !correctionDone else { return }
        noteCameraUse()
        guard let metrics else {
            // Walked away? Don't keep the camera on for an empty chair.
            if Date().timeIntervalSince(lastSeen) > Self.goneAfter { stopCorrection() }
            return
        }
        lastSeen = Date()
        recent.append(metrics)
        if recent.count > 6 { recent.removeFirst() }
        guard let smoothed = PostureMetrics.median(recent) else { return }
        let verdict = PostureEvaluator.evaluate(smoothed, baseline: baseline, sensitivity: sensitivity,
                                                minDistanceCm: minDistance)
        liveVerdict = verdict
        liveDistance = smoothed.distanceCm
        guard var recovery else { return }
        let state = recovery.update(verdict, at: Date())
        self.recovery = recovery
        switch state {
        case .recovered:
            correctionDone = true
            lastVerdict = verdict
            lastCheck = Date()
            lastDistance = smoothed.distanceCm
            camera.stopLive()
            session = nil
            liveSample = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.correctionID == id else { return }
                    self.closeCorrection()
                }
            }
        case .timedOut:
            stopCorrection()
        case .correcting:
            break
        }
    }

    /// "Later", a break starting, or giving up: close the big panel and turn the camera off.
    func stopCorrection() {
        guard activity == .correcting else { return }
        camera.stopLive()
        closeCorrection()
    }

    private func closeCorrection() {
        session = nil
        liveSample = nil
        recovery = nil
        correction.dismiss(coach: self) { [weak self] in
            MainActor.assumeIsolated { self?.activity = .idle }
        }
    }

    private func noteCameraUse() {
        guard Date().timeIntervalSince(lastCameraNotice) > 4 else { return }
        lastCameraNotice = Date()
        willUseCamera?()
    }
}
