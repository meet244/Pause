import AVFoundation
import CoreImage
import Combine
import SwiftUI
import Vision
import PauseCore

enum PostureCameraError: Error {
    case notAllowed, noCamera, nobodyFound, busy
    /// Someone was there, but every frame had the head turned (looking at another screen).
    case lookingAway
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
    /// Whether frames during the warm-up are analysed too (only when someone is watching the preview).
    private var analyseWarmUp = true
    private var frames = 0
    private var samples: [PostureMetrics] = []
    private var rejected = 0
    /// Anyone whose eyes are closer together than this in the picture is far behind you: ignored. 0 = off.
    private var minimumFaceSize = 0.0
    private var accept: @Sendable (PostureMetrics) -> Bool = { _ in true }
    private var continuation: CheckedContinuation<PostureMetrics, Error>?
    /// Bumped for every measurement, so an old measurement's time limit can't cut a new one short.
    private var measurementID = 0
    /// Vision requests, reused between frames.
    private let bodyRequest = VNDetectHumanBodyPoseRequest()
    private let faceRequest = VNDetectFaceLandmarksRequest()
    private let shrunkBodyRequest = VNDetectHumanBodyPoseRequest()
    /// Set while in live mode: gets the metrics of every analysed frame (nil = nobody found).
    private var liveHandler: ((PostureMetrics?) -> Void)?
    /// The latest analysed live frame, held in memory only so the panel can show a still of it
    /// (blurred) once the camera turns off. Dropped when live mode stops.
    private var lastLiveFrame: CVPixelBuffer?
    private static let stillContext = CIContext()

    private static var device: AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
            ?? AVCaptureDevice.default(for: .video)
    }

    /// Measures your posture from a ~2 second look through the camera (after `warmUp`).
    /// `accept` drops frames that shouldn't count (head turned toward another screen).
    func measure(warmUp: TimeInterval = PostureCamera.warmUp, preview: Bool = true,
                 accept: @escaping @Sendable (PostureMetrics) -> Bool = { _ in true }) async throws -> PostureMetrics {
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
                self.rejected = 0
                self.accept = accept
                self.warmUp = warmUp
                self.analyseWarmUp = preview
                self.measurementID += 1
                let id = self.measurementID
                self.begin(session)
                let limit = warmUp + Self.hardLimit - Self.warmUp
                self.frameQueue.asyncAfter(deadline: .now() + limit) {
                    if self.measurementID == id { self.finish() }
                }
            }
        }
    }

    /// Ignore people far behind where you sat at calibration (smaller than `faceSize` in the picture).
    func ignorePeople(smallerThan faceSize: Double) {
        frameQueue.async { self.minimumFaceSize = faceSize }
    }

    /// Keeps the camera on, reporting every few frames, until `stopLive()`.
    /// `failed` runs on the main thread if the camera couldn't start.
    func startLive(_ handler: @escaping (PostureMetrics?) -> Void, failed: @escaping @Sendable () -> Void) throws {
        guard Self.isAuthorized else { throw PostureCameraError.notAllowed }
        guard let device = Self.device else { throw PostureCameraError.noCamera }
        frameQueue.async {
            guard self.session == nil, let session = self.makeSession(device) else {
                DispatchQueue.main.async(execute: failed)
                return
            }
            self.liveHandler = handler
            self.begin(session)
        }
    }

    func stopLive() {
        frameQueue.async {
            guard self.liveHandler != nil else { return }
            self.liveHandler = nil
            self.lastLiveFrame = nil
            self.stopSession()
        }
    }

    /// The latest live frame as a small picture, handed to `done` on the main thread (nil if none).
    func stillOfLastFrame(_ done: @escaping @Sendable (CGImage?) -> Void) {
        frameQueue.async {
            var still: CGImage?
            if let pixels = self.lastLiveFrame {
                // It's shown blurred, so half size is plenty.
                let picture = CIImage(cvPixelBuffer: pixels).transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
                still = Self.stillContext.createCGImage(picture, from: picture.extent)
            }
            DispatchQueue.main.async { done(still) }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard continuation != nil || liveHandler != nil else { return }
        let elapsed = Date().timeIntervalSince(started)
        frames += 1
        // Live correction looks at every 6th frame (about 5 a second), a measurement at every 3rd.
        let every = liveHandler != nil ? 6 : 3
        // During a silent check, frames before the warm-up ends would be thrown away: don't analyse them.
        let warming = liveHandler == nil && !analyseWarmUp && elapsed < warmUp
        if !warming, frames % every == 1, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
            var sample = analyse(pixels)
            if let s = sample, minimumFaceSize > 0, PostureMetrics(sample: s).faceSize < minimumFaceSize { sample = nil }
            let onSample = self.onSample
            DispatchQueue.main.async { onSample?(sample) }
            let metrics = sample.map(PostureMetrics.init(sample:))
            if let live = liveHandler {
                lastLiveFrame = pixels
                if elapsed >= Self.warmUp { DispatchQueue.main.async { live(metrics) } }
                return
            }
            if elapsed >= warmUp, let metrics {
                if accept(metrics) { samples.append(metrics) } else { rejected += 1 }
            }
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
            cont.resume(throwing: rejected > 0 ? PostureCameraError.lookingAway : PostureCameraError.nobodyFound)
        }
    }

    /// Eyes and shoulders from one frame: body pose first, face landmarks only when the eyes weren't found.
    private func analyse(_ pixels: CVPixelBuffer) -> PostureSample? {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up)
        try? handler.perform([bodyRequest])
        return Self.sample(body: bodyRequest, pixels: pixels, minimumFaceSize: minimumFaceSize, face: {
            try? handler.perform([self.faceRequest])
            return self.faceRequest
        }, shrunkShoulders: { Self.shouldersInShrunkFrame(pixels, request: self.shrunkBodyRequest) })
    }

    /// One-off version for the pose probe.
    static func sample(from pixels: CVPixelBuffer) -> PostureSample? {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up)
        let body = VNDetectHumanBodyPoseRequest()
        try? handler.perform([body])
        return sample(body: body, pixels: pixels, minimumFaceSize: 0, face: {
            let face = VNDetectFaceLandmarksRequest()
            try? handler.perform([face])
            return face
        }, shrunkShoulders: { shouldersInShrunkFrame(pixels, request: VNDetectHumanBodyPoseRequest()) })
    }

    /// Close to the camera the body detector often doesn't see you at all (your shoulders are at the
    /// bottom edge). Shrunk to 45% inside a plain frame you look further away, and it finds you reliably.
    static let shrinkScale: CGFloat = 0.45
    /// Room left above the shrunk picture, as a share of the frame height.
    private static let shrinkTopMargin: CGFloat = 0.05

    /// Shoulder pairs (left-to-right in the picture) found in the shrunk frame, in full-frame coordinates.
    private static func shouldersInShrunkFrame(_ pixels: CVPixelBuffer, request: VNDetectHumanBodyPoseRequest) -> [[Point2]] {
        let picture = CIImage(cvPixelBuffer: pixels)
        let extent = picture.extent
        let s = shrinkScale, top = 1 - shrinkTopMargin - s
        let placed = picture.transformed(by: CGAffineTransform(scaleX: s, y: s)
            .concatenating(CGAffineTransform(translationX: extent.width * (1 - s) / 2, y: extent.height * top)))
        let framed = placed.composited(over: CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: extent))
        try? VNImageRequestHandler(ciImage: framed, orientation: .up).perform([request])
        return (request.results ?? []).compactMap { pose -> [Point2]? in
            guard let points = try? pose.recognizedPoints(.all),
                  let l = points[.leftShoulder], let r = points[.rightShoulder],
                  l.confidence > 0.3, r.confidence > 0.3 else { return nil }
            func back(_ p: VNRecognizedPoint) -> Point2 {
                Point2(x: (Double(p.location.x) - (1 - s) / 2) / s, y: (Double(p.location.y) - top) / s)
            }
            return [back(l), back(r)].sorted { $0.x < $1.x }
        }
    }

    private typealias Joints = [VNHumanBodyPoseObservation.JointName: VNRecognizedPoint]

    /// Your eyes, then only the shoulders and nose that belong to that same face.
    /// Close to the camera the body detector often misses you but still finds someone behind you;
    /// their shoulders must never be paired with your eyes.
    private static func sample(body: VNDetectHumanBodyPoseRequest, pixels: CVPixelBuffer, minimumFaceSize: Double,
                               face findFace: () -> VNDetectFaceLandmarksRequest,
                               shrunkShoulders: () -> [[Point2]]) -> PostureSample? {
        let aspect = Double(CVPixelBufferGetWidth(pixels)) / Double(max(1, CVPixelBufferGetHeight(pixels)))
        let poses = (body.results ?? []).compactMap { try? $0.recognizedPoints(.all) }
        func point(_ joints: Joints, _ joint: VNHumanBodyPoseObservation.JointName) -> Point2? {
            guard let p = joints[joint], p.confidence > 0.3 else { return nil }
            return Point2(x: Double(p.location.x), y: Double(p.location.y))
        }
        func spacing(_ e: [Point2]) -> Double { hypot((e[1].x - e[0].x) * aspect, e[1].y - e[0].y) }

        // Several people in view: you're the one with the biggest (closest) eyes.
        var eyes = poses
            .compactMap { joints -> [Point2]? in
                guard let l = point(joints, .leftEye), let r = point(joints, .rightEye) else { return nil }
                return [l, r]
            }
            .max { spacing($0) < spacing($1) } ?? []
        // No eyes from the body detector, or only someone's far behind you: ask the face detector.
        if eyes.count < 2 || spacing(eyes) < minimumFaceSize,
           let f = findFace().results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }),
           let landmarks = f.landmarks,
           let l = landmarks.leftPupil?.normalizedPoints.first, let r = landmarks.rightPupil?.normalizedPoints.first {
            let box = f.boundingBox
            func toImage(_ p: CGPoint) -> Point2 {
                Point2(x: Double(box.minX + p.x * box.width), y: Double(box.minY + p.y * box.height))
            }
            let found = [toImage(l), toImage(r)]
            if eyes.count < 2 || spacing(found) > spacing(eyes) { eyes = found }
        }
        guard eyes.count == 2 else { return nil }
        // Order left-to-right in the picture so angles mean the same thing on every frame.
        let e = eyes.sorted { $0.x < $1.x }

        // Shoulders: from whichever detected body fits this face (the widest, if more than one does).
        // None fit (sitting close, or only someone behind you was found): look again in a shrunk frame.
        func fitting(_ pairs: [[Point2]]) -> [Point2] {
            pairs.filter {
                PoseMatching.shouldersFit(leftEye: e[0], rightEye: e[1], leftShoulder: $0[0], rightShoulder: $0[1],
                                          aspect: aspect)
            }
            .max { spacing($0) < spacing($1) } ?? []
        }
        var shoulders = fitting(poses.compactMap { joints -> [Point2]? in
            guard let a = point(joints, .leftShoulder), let b = point(joints, .rightShoulder) else { return nil }
            return [a, b].sorted { $0.x < $1.x }
        })
        if shoulders.isEmpty { shoulders = fitting(shrunkShoulders()) }
        // Nose: the one on this face, for telling where you're looking.
        let eyeMidX = (e[0].x + e[1].x) / 2
        let nose = poses
            .compactMap { point($0, .nose) }
            .filter { PoseMatching.noseFits($0, leftEye: e[0], rightEye: e[1], aspect: aspect) }
            .min { abs($0.x - eyeMidX) < abs($1.x - eyeMidX) }
        return PostureSample(leftEye: e[0], rightEye: e[1], leftShoulder: shoulders.first, rightShoulder: shoulders.last,
                             aspect: aspect, horizontalFOV: assumedHorizontalFOV, nose: nose)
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
    /// The last check only saw you looking at another screen.
    private(set) var lastLookedAway = false

    // Correction panel state.
    @Published private(set) var liveVerdict: PostureVerdict?
    @Published private(set) var liveDistance: Double?
    @Published private(set) var correctionDone = false
    @Published var panelVisible = false
    /// A blurred still of the last frame, shown with the tick once posture is fixed (the camera is off by then).
    @Published private(set) var successStill: CGImage?
    private(set) var minDistance: Double?

    /// Asked before the big panel opens: false while a break, a warning, a call or a pause is on.
    var mayInterrupt: (() -> Bool)?
    /// "Later" was pressed on the panel.
    var onLater: (() -> Void)?
    /// When Pause last turned its own camera off (the camera light can lag behind for a moment).
    private var cameraOffAt = Date.distantPast
    /// macOS can report the camera as running for a few seconds after we stop it.
    static let cameraOffGrace: TimeInterval = 10

    /// True while Pause itself is using the camera, or just stopped using it.
    /// Smart pause and the "another app has the camera" check use this, so our own camera is never a meeting.
    var cameraRecentlyOurs: Bool {
        activity != .idle || Date().timeIntervalSince(cameraOffAt) < Self.cameraOffGrace
    }

    private let camera = PostureCamera()
    private let preview = PosturePreviewController()
    private let correction = CorrectionPanelController()
    private var recovery: PostureRecovery?
    private var recent: [PostureMetrics] = []
    private var correctionID = 0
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
        camera.ignorePeople(smallerThan: 0)
        countdownEnds = Date().addingTimeInterval(PostureCamera.calibrationLeadIn)
        let metrics = await measure(warmUp: PostureCamera.calibrationLeadIn, showPreview: true)
        countdownEnds = nil
        finish(metrics == nil ? (problemShort, false) : ("Saved as your good posture", true))
        return metrics
    }

    func check(baseline: PostureMetrics, sensitivity: PostureSensitivity,
               minDistance: Double?) async -> PostureVerdict? {
        lastFoundNobody = false
        lastLookedAway = false
        guard activity == .idle else { return nil }
        activity = .checking
        defer { if activity == .checking { activity = .idle } }
        // Checks are silent: no window while measuring, and nothing at all when posture is good.
        // Frames with the head turned (another monitor) say nothing about posture: leave them out.
        // Someone more than twice as far away as you sat at calibration is in the background, not you.
        camera.ignorePeople(smallerThan: baseline.faceSize * 0.5)
        let accept: @Sendable (PostureMetrics) -> Bool = { !PostureEvaluator.isTurnedAway($0, baseline: baseline) }
        guard let metrics = await measure(warmUp: PostureCamera.warmUp, showPreview: false, accept: accept) else {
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
        if !verdict.isGood, mayInterrupt?() ?? true {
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

    private func measure(warmUp: TimeInterval, showPreview: Bool,
                         accept: @escaping @Sendable (PostureMetrics) -> Bool = { _ in true }) async -> PostureMetrics? {
        result = nil
        liveSample = nil
        if showPreview { preview.show(coach: self) }
        lastFoundNobody = false
        defer { cameraOffAt = Date() }
        do {
            let metrics = try await camera.measure(warmUp: warmUp, preview: showPreview, accept: accept)
            problem = nil
            return metrics
        } catch PostureCameraError.notAllowed {
            problem = "Camera access is off. Allow Pause in System Settings → Privacy & Security → Camera."
        } catch PostureCameraError.noCamera {
            problem = "Camera problem: no camera found, or another app is holding it."
        } catch PostureCameraError.lookingAway {
            lastLookedAway = true
            problem = nil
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
        camera.ignorePeople(smallerThan: baseline.faceSize * 0.5)
        let id = correctionID
        self.minDistance = minDistance
        liveVerdict = first
        liveDistance = distance
        correctionDone = false
        successStill = nil
        recovery = PostureRecovery(started: Date())
        recent = []
        lastSeen = Date()
        liveSample = nil
        correction.show(coach: self)
        do {
            try camera.startLive({ [weak self] metrics in
                MainActor.assumeIsolated {
                    self?.handleLive(metrics, baseline: baseline, sensitivity: sensitivity, id: id)
                }
            }, failed: { [weak self] in
                // The camera wouldn't start: don't leave a black panel up.
                MainActor.assumeIsolated {
                    guard let self, self.correctionID == id else { return }
                    self.stopCorrection()
                }
            })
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
        guard let metrics else {
            // Walked away? Don't keep the camera on for an empty chair.
            if Date().timeIntervalSince(lastSeen) > Self.goneAfter { stopCorrection() }
            return
        }
        lastSeen = Date()
        // Glancing at another screen: you're still here, but this frame doesn't count.
        if PostureEvaluator.isTurnedAway(metrics, baseline: baseline) { return }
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
            // Blur a still of you in over the live picture, then turn the camera off underneath it:
            // no black frame in between.
            camera.stillOfLastFrame { [weak self] still in
                MainActor.assumeIsolated {
                    guard let self, self.correctionID == id else { return }
                    self.successStill = still
                    DispatchQueue.main.asyncAfter(deadline: .now() + (still == nil ? 0 : 0.5)) { [weak self] in
                        MainActor.assumeIsolated {
                            guard let self, self.correctionID == id else { return }
                            self.camera.stopLive()
                            self.cameraOffAt = Date()
                            self.session = nil
                            self.liveSample = nil
                        }
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) { [weak self] in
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

    /// A break, a warning, a call, a pause or giving up: close the big panel and turn the camera off.
    func stopCorrection() {
        guard activity == .correcting else { return }
        camera.stopLive()
        cameraOffAt = Date()
        closeCorrection()
    }

    /// "Later" (or Esc) on the panel.
    func later() {
        guard activity == .correcting, !correctionDone else { return }
        stopCorrection()
        onLater?()
    }

    private func closeCorrection() {
        session = nil
        liveSample = nil
        recovery = nil
        correction.dismiss(coach: self) { [weak self] in
            MainActor.assumeIsolated {
                self?.successStill = nil
                self?.activity = .idle
            }
        }
    }
}
