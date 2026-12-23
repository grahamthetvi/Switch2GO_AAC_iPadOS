import Combine
import Foundation
import QuartzCore
import SwiftUI
import UIKit

/// Live camera and tracking measurements for developer mode.
///
/// Records events from the camera queue, the MediaPipe callback and the main
/// thread (all cheap and lock-protected), and every second publishes a
/// snapshot measured over the last [window] seconds. While recording, a line
/// is also written to the Debug Log every 10 seconds, so "Copy All" in the
/// Debug Log gives a history.
///
/// Recording runs only while Debug Camera Preview or Tracking Diagnostics is on.
final class TrackingStats: ObservableObject {
    static let shared = TrackingStats()

    struct Snapshot: Equatable {
        /// Frames arriving from the camera per second.
        var cameraFps: Double = 0
        /// Frames passed on for processing per second (gaze is capped at 20).
        var processedFps: Double = 0
        /// MediaPipe results per second (face found or not).
        var detectionFps: Double = 0
        /// Share of MediaPipe results that found a face, 0–100.
        var facePercent: Double = 0
        /// Gaze positions produced per second (eye gaze mode).
        var gazeFps: Double = 0
        /// Time from handing a frame to MediaPipe to its result (ms).
        var latencyAvgMs: Double = 0
        var latencyMaxMs: Double = 0
        var frameWidth: Int = 0
        var frameHeight: Int = 0
        /// Face width (landmarks 234–454) in camera pixels.
        var faceWidthPx: Double = 0
        /// Iris diameter in camera pixels, averaged over both eyes.
        var irisWidthPx: Double = 0
        /// Camera details supplied by the app (quality, zoom, Center Stage).
        var cameraInfo: String = ""
        var thermal: String = ""
    }

    /// Measurement window in seconds.
    let window: TimeInterval = 2.0

    @Published private(set) var snapshot = Snapshot()

    /// Read without the lock on hot paths; a stale value only skips or adds one event.
    private(set) var isRecording = false

    /// Supplies camera details for the snapshot (set by GazeTrackingManager). Called on main.
    var cameraInfoProvider: (() -> String)?

    private let lock = NSLock()
    private var cameraTimes: [TimeInterval] = []
    private var processedTimes: [TimeInterval] = []
    private var detectionTimes: [(time: TimeInterval, face: Bool)] = []
    private var gazeTimes: [TimeInterval] = []
    private var latencies: [(time: TimeInterval, ms: Double)] = []
    private var faceWidths: [(time: TimeInterval, px: Double)] = []
    private var irisWidths: [(time: TimeInterval, px: Double)] = []
    private var frameSize = CGSize.zero

    private var timer: Timer?
    private var lastLogTime: TimeInterval = 0
    private let logInterval: TimeInterval = 10

    init() {}

    // MARK: - Turning on and off

    /// Start or stop recording. Safe from any thread.
    func setRecording(_ on: Bool) {
        guard on != isRecording else { return }
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.setRecording(on) }
            return
        }
        isRecording = on
        timer?.invalidate()
        timer = nil
        clear()
        if on {
            let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            DebugLog.info("Live tracking stats on", tag: "Stats")
        } else {
            snapshot = Snapshot()
        }
    }

    // MARK: - Recording (any thread)

    func recordCameraFrame(width: Int, height: Int, at time: TimeInterval = CACurrentMediaTime()) {
        guard isRecording else { return }
        lock.lock()
        cameraTimes.append(time)
        frameSize = CGSize(width: width, height: height)
        lock.unlock()
    }

    func recordProcessedFrame(at time: TimeInterval = CACurrentMediaTime()) {
        guard isRecording else { return }
        lock.lock()
        processedTimes.append(time)
        lock.unlock()
    }

    /// A MediaPipe result. `latencyMs` is nil when unknown.
    func recordDetection(faceFound: Bool, latencyMs: Double?, at time: TimeInterval = CACurrentMediaTime()) {
        guard isRecording else { return }
        lock.lock()
        detectionTimes.append((time: time, face: faceFound))
        if let latencyMs, latencyMs >= 0, latencyMs < 5000 {
            latencies.append((time: time, ms: latencyMs))
        }
        lock.unlock()
    }

    /// Face and iris size from normalized landmarks and the camera frame size.
    func recordFaceSize(
        landmarks: [(x: Float, y: Float)],
        frameWidth: Int,
        frameHeight: Int,
        at time: TimeInterval = CACurrentMediaTime()
    ) {
        guard isRecording, frameWidth > 0, frameHeight > 0 else { return }
        let w = Double(frameWidth)
        let h = Double(frameHeight)
        func distance(_ a: Int, _ b: Int) -> Double? {
            guard landmarks.count > max(a, b) else { return nil }
            let dx = Double(landmarks[a].x - landmarks[b].x) * w
            let dy = Double(landmarks[a].y - landmarks[b].y) * h
            return (dx * dx + dy * dy).squareRoot()
        }
        let face = distance(234, 454)
        // Iris rings: 469–472 around 468, 474–477 around 473 (left/right, top/bottom pairs).
        let irises = [distance(469, 471), distance(470, 472), distance(474, 476), distance(475, 477)].compactMap { $0 }
        let iris = irises.isEmpty ? nil : irises.reduce(0, +) / Double(irises.count)

        lock.lock()
        if let face { faceWidths.append((time: time, px: face)) }
        if let iris { irisWidths.append((time: time, px: iris)) }
        lock.unlock()
    }

    func recordGazeResult(at time: TimeInterval = CACurrentMediaTime()) {
        guard isRecording else { return }
        lock.lock()
        gazeTimes.append(time)
        lock.unlock()
    }

    // MARK: - Snapshot

    /// Measurements over the last `window` seconds ending at `now`.
    func computeSnapshot(now: TimeInterval = CACurrentMediaTime()) -> Snapshot {
        let cutoff = now - window
        lock.lock()
        cameraTimes.removeAll { $0 < cutoff }
        processedTimes.removeAll { $0 < cutoff }
        detectionTimes.removeAll { $0.time < cutoff }
        gazeTimes.removeAll { $0 < cutoff }
        latencies.removeAll { $0.time < cutoff }
        faceWidths.removeAll { $0.time < cutoff }
        irisWidths.removeAll { $0.time < cutoff }

        var s = Snapshot()
        s.cameraFps = Double(cameraTimes.count) / window
        s.processedFps = Double(processedTimes.count) / window
        s.detectionFps = Double(detectionTimes.count) / window
        s.facePercent = detectionTimes.isEmpty ? 0
            : Double(detectionTimes.filter { $0.face }.count) * 100 / Double(detectionTimes.count)
        s.gazeFps = Double(gazeTimes.count) / window
        if !latencies.isEmpty {
            s.latencyAvgMs = latencies.map { $0.ms }.reduce(0, +) / Double(latencies.count)
            s.latencyMaxMs = latencies.map { $0.ms }.max() ?? 0
        }
        s.frameWidth = Int(frameSize.width)
        s.frameHeight = Int(frameSize.height)
        if !faceWidths.isEmpty { s.faceWidthPx = faceWidths.map { $0.px }.reduce(0, +) / Double(faceWidths.count) }
        if !irisWidths.isEmpty { s.irisWidthPx = irisWidths.map { $0.px }.reduce(0, +) / Double(irisWidths.count) }
        lock.unlock()
        return s
    }

    /// The current readings as plain text, for the clipboard and the Debug Log.
    func reportText(_ s: Snapshot? = nil) -> String {
        let s = s ?? snapshot
        return """
        Camera: \(s.frameWidth)×\(s.frameHeight) at \(f1(s.cameraFps)) fps. \(s.cameraInfo)
        Processing: \(f1(s.processedFps)) fps sent, \(f1(s.detectionFps)) MediaPipe results/s, face in \(Int(s.facePercent.rounded()))%, gaze \(f1(s.gazeFps))/s
        MediaPipe time: avg \(f1(s.latencyAvgMs)) ms, max \(f1(s.latencyMaxMs)) ms
        Face width \(Int(s.faceWidthPx.rounded())) px, iris \(f1(s.irisWidthPx)) px. Heat: \(s.thermal)
        """
    }

    private func tick() {
        var s = computeSnapshot()
        s.cameraInfo = cameraInfoProvider?() ?? ""
        s.thermal = Self.thermalText(ProcessInfo.processInfo.thermalState)
        if s != snapshot { snapshot = s }

        let now = CACurrentMediaTime()
        if now - lastLogTime >= logInterval {
            lastLogTime = now
            DebugLog.info("Stats (last \(Int(window)) s)\n" + reportText(s), tag: "Stats")
        }
    }

    private func clear() {
        lock.lock()
        cameraTimes.removeAll()
        processedTimes.removeAll()
        detectionTimes.removeAll()
        gazeTimes.removeAll()
        latencies.removeAll()
        faceWidths.removeAll()
        irisWidths.removeAll()
        lock.unlock()
        lastLogTime = 0
    }

    private func f1(_ v: Double) -> String { String(format: "%.1f", v) }

    static func thermalText(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "normal"
        case .fair: return "warm"
        case .serious: return "hot (iPad may slow down)"
        case .critical: return "very hot (iPad is slowing down)"
        @unknown default: return "unknown"
        }
    }
}

// MARK: - On-screen panel

/// Live readings shown under the Debug Camera Preview, with a Copy button.
struct DebugTrackingStatsView: View {
    @ObservedObject var stats = TrackingStats.shared
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(stats.reportText())
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                let text = stats.reportText()
                UIPasteboard.general.string = text
                DebugLog.info("Stats copied\n" + text, tag: "Stats")
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            } label: {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.caption)
            }
            .buttonStyle(.borderedProminent)
            .tint(copied ? .green : .blue)
            .accessibilityLabel(Text(copied ? "Copied tracking stats" : "Copy tracking stats"))
        }
        .padding(6)
        .frame(maxWidth: 420, alignment: .leading)
        .background(Color.black.opacity(0.75))
        .cornerRadius(6)
    }
}
