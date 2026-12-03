import AVFoundation
import Vision

/// Diagnostic (`-poseProbe YES`): how often eyes and shoulders are found at a few camera sizes.
/// Writes only counts and confidences to /tmp/pause-pose-probe.txt; no images are kept.
final class PoseProbe: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "pause.pose.probe")
    private var lines: [String] = []
    private var frames = 0, eyes = 0, shoulders = 0
    private var shoulderConfidence: [Float] = []
    private var size = ""

    static func run() {
        let probe = PoseProbe()
        probe.lines.append("camera authorized: \(AVCaptureDevice.authorizationStatus(for: .video) == .authorized)")
        guard let device = AVCaptureDevice.default(for: .video) else {
            probe.write("no camera")
            return
        }
        // 1: the size checks use now. 2: the largest 4:3 format (widest view). 3: 1280x720.
        let fourThree = device.formats
            .filter { let d = CMVideoFormatDescriptionGetDimensions($0.formatDescription); return d.width * 3 == d.height * 4 }
            .max { CMVideoFormatDescriptionGetDimensions($0.formatDescription).width < CMVideoFormatDescriptionGetDimensions($1.formatDescription).width }
        let setups: [(String, AVCaptureSession.Preset?, AVCaptureDevice.Format?)] = [
            ("vga640x480 preset", .vga640x480, nil),
            ("largest 4:3 format", nil, fourThree),
            ("hd1280x720 preset", .hd1280x720, nil),
        ]
        for (name, preset, format) in setups {
            probe.measure(device: device, name: name, preset: preset, format: format)
        }
        probe.write(nil)
    }

    private func measure(device: AVCaptureDevice, name: String, preset: AVCaptureSession.Preset?,
                         format: AVCaptureDevice.Format?) {
        let session = AVCaptureSession()
        session.beginConfiguration()
        if let preset { session.sessionPreset = preset }
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
        session.addInput(input)
        if let format, (try? device.lockForConfiguration()) != nil {
            device.activeFormat = format
            device.unlockForConfiguration()
        }
        session.commitConfiguration()
        let output = AVCaptureVideoDataOutput()
        output.setSampleBufferDelegate(self, queue: queue)
        session.addOutput(output)
        queue.sync { frames = 0; eyes = 0; shoulders = 0; shoulderConfidence = []; size = "" }
        session.startRunning()
        Thread.sleep(forTimeInterval: 3)
        session.stopRunning()
        queue.sync {
            let avg = shoulderConfidence.isEmpty ? 0 : shoulderConfidence.reduce(0, +) / Float(shoulderConfidence.count)
            lines.append("\(name) [\(size)]: frames \(frames), eyes found \(eyes), both shoulders ≥0.3 \(shoulders), avg shoulder confidence \(String(format: "%.2f", avg))")
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        frames += 1
        guard frames > 20, frames % 3 == 0 else { return }
        size = "\(CVPixelBufferGetWidth(pixels))x\(CVPixelBufferGetHeight(pixels))"
        let body = VNDetectHumanBodyPoseRequest()
        try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up).perform([body])
        guard let pose = body.results?.first, let points = try? pose.recognizedPoints(.all) else { return }
        if let l = points[.leftEye], let r = points[.rightEye], l.confidence > 0.3, r.confidence > 0.3 { eyes += 1 }
        let ls = points[.leftShoulder]?.confidence ?? 0, rs = points[.rightShoulder]?.confidence ?? 0
        shoulderConfidence.append(min(ls, rs))
        if ls > 0.3, rs > 0.3 { shoulders += 1 }
    }

    private func write(_ extra: String?) {
        if let extra { lines.append(extra) }
        try? lines.joined(separator: "\n").write(toFile: "/tmp/pause-pose-probe.txt", atomically: true, encoding: .utf8)
    }
}
