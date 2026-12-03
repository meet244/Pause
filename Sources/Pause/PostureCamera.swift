import AVFoundation
import Combine
import Vision
import PauseCore

enum PostureCameraError: Error {
    case notAllowed, noCamera, nobodyFound, busy
}

/// Turns the camera on for a moment, finds your eyes and shoulders with Apple's on-device
/// pose detector (Vision), then turns the camera off. Frames are never stored.
final class PostureCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    static let warmUp: TimeInterval = 0.8   // let exposure settle
    static let window: TimeInterval = 1.4   // then read frames for this long
    static let hardLimit: TimeInterval = 4  // a check never keeps the camera on longer than this
    /// Calibration first gives you a 3-second countdown to sit up straight.
    static let calibrationLeadIn: TimeInterval = 3

    /// Live hooks for the on-screen preview (called on the main thread).
    var onStart: ((AVCaptureSession) -> Void)?
    var onSample: ((PostureSample?) -> Void)?

    static var isAuthorized: Bool { AVCaptureDevice.authorizationStatus(for: .video) == .authorized }
    static var isDenied: Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        return status == .denied || status == .restricted
    }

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

    /// Measures your posture from a ~2 second look through the camera (after `warmUp`).
    func measure(warmUp: TimeInterval = PostureCamera.warmUp) async throws -> PostureMetrics {
        guard Self.isAuthorized else { throw PostureCameraError.notAllowed }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
                ?? AVCaptureDevice.default(for: .video) else { throw PostureCameraError.noCamera }

        return try await withCheckedThrowingContinuation { cont in
            frameQueue.async {
                guard self.continuation == nil else {
                    cont.resume(throwing: PostureCameraError.busy)
                    return
                }
                let session = AVCaptureSession()
                session.sessionPreset = .vga640x480
                guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
                    cont.resume(throwing: PostureCameraError.noCamera)
                    return
                }
                session.addInput(input)
                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(self, queue: self.frameQueue)
                guard session.canAddOutput(output) else {
                    cont.resume(throwing: PostureCameraError.noCamera)
                    return
                }
                session.addOutput(output)

                self.continuation = cont
                self.session = session
                self.samples = []
                self.frames = 0
                self.warmUp = warmUp
                self.started = Date()
                let onStart = self.onStart
                DispatchQueue.main.async { onStart?(session) }
                self.sessionQueue.async { session.startRunning() }
                let limit = warmUp + Self.window + (Self.hardLimit - Self.warmUp - Self.window)
                self.frameQueue.asyncAfter(deadline: .now() + limit) { self.finish() }
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard continuation != nil else { return }
        let elapsed = Date().timeIntervalSince(started)
        frames += 1
        // Every 3rd frame: find the points (shown live), and count them once warmed up.
        if frames % 3 == 1, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let sample = Self.sample(from: pixels)
            let onSample = self.onSample
            DispatchQueue.main.async { onSample?(sample) }
            if elapsed >= warmUp, let sample { samples.append(PostureMetrics(sample: sample)) }
        }
        if elapsed >= warmUp + Self.window { finish() }
    }

    /// Stops the camera and hands back the result. Runs on frameQueue.
    private func finish() {
        guard let cont = continuation else { return }
        continuation = nil
        if let session {
            sessionQueue.async { session.stopRunning() }
        }
        session = nil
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
        return PostureSample(leftEye: e[0], rightEye: e[1],
                             leftShoulder: s.first, rightShoulder: s.last, aspect: aspect)
    }
}

/// Runs calibration and checks, and keeps the latest result for Settings.
@MainActor
final class PostureCoach: ObservableObject {
    enum Activity: Equatable { case idle, checking, calibrating }

    @Published private(set) var activity: Activity = .idle
    /// Live camera session while measuring (nil otherwise).
    @Published private(set) var session: AVCaptureSession?
    /// Points found in the latest frame.
    @Published private(set) var liveSample: PostureSample?
    /// When the calibration countdown reaches zero.
    @Published private(set) var countdownEnds: Date?
    /// Shown at the end of a check or calibration, then the window closes.
    @Published private(set) var result: (text: String, good: Bool)?
    @Published private(set) var lastVerdict: PostureVerdict?
    @Published private(set) var lastCheck: Date?
    /// A short problem to show in Settings (camera off, nobody in view…).
    @Published var problem: String?

    /// Called right before the camera turns on, so smart pause ignores our own camera use.
    var willUseCamera: (() -> Void)?

    private let camera = PostureCamera()
    private let preview = PosturePreviewController()

    init() {
        camera.onStart = { [weak self] session in
            MainActor.assumeIsolated { self?.session = session }
        }
        camera.onSample = { [weak self] sample in
            MainActor.assumeIsolated { self?.liveSample = sample }
        }
    }

    func calibrate() async -> PostureMetrics? {
        guard activity == .idle else { return nil }
        activity = .calibrating
        defer { activity = .idle }
        countdownEnds = Date().addingTimeInterval(PostureCamera.calibrationLeadIn)
        let metrics = await measure(warmUp: PostureCamera.calibrationLeadIn)
        countdownEnds = nil
        finish(metrics == nil ? (problemShort, false) : ("Saved as your good posture", true))
        return metrics
    }

    func check(baseline: PostureMetrics, sensitivity: PostureSensitivity) async -> PostureVerdict? {
        guard activity == .idle else { return nil }
        activity = .checking
        defer { activity = .idle }
        guard let metrics = await measure(warmUp: PostureCamera.warmUp) else {
            finish((problemShort, false))
            return nil
        }
        let verdict = PostureEvaluator.evaluate(metrics, baseline: baseline, sensitivity: sensitivity)
        lastVerdict = verdict
        lastCheck = Date()
        finish(verdict.isGood ? ("Good posture", true) : (verdict.issues.first!.advice, false))
        return verdict
    }

    /// Shows the result for a moment, then closes the camera window.
    private func finish(_ outcome: (String, Bool)) {
        session = nil
        liveSample = nil
        result = (outcome.0, outcome.1)
        preview.hide(after: 1.6)
    }

    private var problemShort: String {
        problem == nil ? "Couldn't measure" : "Couldn't see you"
    }

    private func measure(warmUp: TimeInterval) async -> PostureMetrics? {
        willUseCamera?()
        result = nil
        liveSample = nil
        preview.show(coach: self)
        do {
            let metrics = try await camera.measure(warmUp: warmUp)
            problem = nil
            return metrics
        } catch PostureCameraError.notAllowed {
            problem = "Camera access is off. Allow Pause in System Settings → Privacy & Security → Camera."
        } catch PostureCameraError.noCamera {
            problem = "No camera found."
        } catch PostureCameraError.nobodyFound {
            problem = "Couldn't see your eyes and shoulders. Sit in front of the camera with some light on your face."
        } catch {
            problem = nil
        }
        return nil
    }
}
