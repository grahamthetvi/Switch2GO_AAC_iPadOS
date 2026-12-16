import XCTest
@testable import iosApp

final class TrackingStatsTests: XCTestCase {
    private var stats: TrackingStats!

    override func setUp() {
        super.setUp()
        stats = TrackingStats()
        stats.setRecording(true) // main thread in tests: takes effect immediately
    }

    override func tearDown() {
        stats.setRecording(false)
        stats = nil
        super.tearDown()
    }

    func testRatesAreMeasuredOverTheLastTwoSeconds() {
        let now: TimeInterval = 1000
        // 60 camera frames and 40 processed frames in the last 2 s.
        for i in 0..<60 { stats.recordCameraFrame(width: 1280, height: 720, at: now - 2 + Double(i) / 30 + 0.001) }
        for i in 0..<40 { stats.recordProcessedFrame(at: now - 2 + Double(i) / 20 + 0.001) }
        // Old events outside the window are dropped.
        for i in 0..<30 { stats.recordCameraFrame(width: 1280, height: 720, at: now - 10 + Double(i) / 30) }

        let s = stats.computeSnapshot(now: now)
        XCTAssertEqual(s.cameraFps, 30, accuracy: 0.01)
        XCTAssertEqual(s.processedFps, 20, accuracy: 0.01)
        XCTAssertEqual(s.frameWidth, 1280)
        XCTAssertEqual(s.frameHeight, 720)
    }

    func testDetectionRateFacePercentAndLatency() {
        let now: TimeInterval = 500
        for i in 0..<40 {
            stats.recordDetection(faceFound: i % 4 != 0, latencyMs: i % 2 == 0 ? 20 : 40, at: now - 1)
        }
        stats.recordGazeResult(at: now - 0.5)
        let s = stats.computeSnapshot(now: now)
        XCTAssertEqual(s.detectionFps, 20, accuracy: 0.01)
        XCTAssertEqual(s.facePercent, 75, accuracy: 0.01)
        XCTAssertEqual(s.latencyAvgMs, 30, accuracy: 0.01)
        XCTAssertEqual(s.latencyMaxMs, 40, accuracy: 0.01)
        XCTAssertEqual(s.gazeFps, 0.5, accuracy: 0.01)
    }

    func testFaceAndIrisSizeInCameraPixels() {
        var points = Array(repeating: (x: Float(0.5), y: Float(0.5)), count: 478)
        points[234] = (x: 0.40, y: 0.50)
        points[454] = (x: 0.60, y: 0.50)   // 0.2 × 1280 = 256 px
        points[469] = (x: 0.450, y: 0.40)
        points[471] = (x: 0.460, y: 0.40)  // 0.01 × 1280 = 12.8 px
        points[470] = (x: 0.455, y: 0.39)
        points[472] = (x: 0.455, y: 0.40)  // 0.01 × 720 = 7.2 px
        points[474] = (x: 0.540, y: 0.40)
        points[476] = (x: 0.550, y: 0.40)  // 12.8 px
        points[475] = (x: 0.545, y: 0.39)
        points[477] = (x: 0.545, y: 0.40)  // 7.2 px
        stats.recordFaceSize(landmarks: points, frameWidth: 1280, frameHeight: 720, at: 99)
        let s = stats.computeSnapshot(now: 100)
        XCTAssertEqual(s.faceWidthPx, 256, accuracy: 0.01)
        XCTAssertEqual(s.irisWidthPx, 10, accuracy: 0.01)
    }

    func testNothingIsRecordedWhileOff() {
        stats.setRecording(false)
        stats.recordCameraFrame(width: 640, height: 480, at: 10)
        stats.recordDetection(faceFound: true, latencyMs: 10, at: 10)
        stats.setRecording(true)
        let s = stats.computeSnapshot(now: 10.5)
        XCTAssertEqual(s.cameraFps, 0)
        XCTAssertEqual(s.detectionFps, 0)
    }

    func testReportTextIsCopyableAndReadable() {
        var s = TrackingStats.Snapshot()
        s.frameWidth = 1920; s.frameHeight = 1080; s.cameraFps = 30; s.processedFps = 20
        s.detectionFps = 19.5; s.facePercent = 98; s.latencyAvgMs = 22.4; s.latencyMaxMs = 41
        s.faceWidthPx = 140; s.irisWidthPx = 12.3; s.cameraInfo = "Quality maximum"; s.thermal = "normal"
        let text = stats.reportText(s)
        XCTAssertTrue(text.contains("1920×1080 at 30.0 fps"))
        XCTAssertTrue(text.contains("19.5 MediaPipe results/s"))
        XCTAssertTrue(text.contains("iris 12.3 px"))
        XCTAssertEqual(TrackingStats.thermalText(.serious), "hot (iPad may slow down)")
    }
}
