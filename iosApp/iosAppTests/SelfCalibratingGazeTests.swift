import XCTest
@testable import iosApp

final class SelfCalibratingGazeTests: XCTestCase {

    func testFocalLengthFromFieldOfView() {
        // 90° across a 480 px frame: f = 240 / tan(45°) = 240.
        let f = IPadGazeGeometry.focalLengthPixels(fieldOfViewDegrees: 90, zoomFactor: 1, frameLongSide: 480)
        XCTAssertEqual(f ?? 0, 240, accuracy: 0.01)
        // Zoom narrows the view, so the focal length grows with it.
        let zoomed = IPadGazeGeometry.focalLengthPixels(fieldOfViewDegrees: 90, zoomFactor: 2, frameLongSide: 480)
        XCTAssertEqual(zoomed ?? 0, 480, accuracy: 0.01)
        XCTAssertNil(IPadGazeGeometry.focalLengthPixels(fieldOfViewDegrees: 0, zoomFactor: 1, frameLongSide: 480))
        XCTAssertNil(IPadGazeGeometry.focalLengthPixels(fieldOfViewDegrees: 60, zoomFactor: 1, frameLongSide: 0))
    }

    func testCalibrationWindowIsLongEnoughForShortDwells() {
        XCTAssertEqual(GazeTrackingManager.calibrationWindowMs(dwellTime: 0.5), 450)
        XCTAssertEqual(GazeTrackingManager.calibrationWindowMs(dwellTime: 1.0), 600)
        XCTAssertEqual(GazeTrackingManager.calibrationWindowMs(dwellTime: 0.1), 300) // never longer than the dwell
        XCTAssertEqual(GazeTrackingManager.calibrationWindowMs(dwellTime: 2.0), 1200)
    }

    func testLayoutsMatchThe264ppiScreens() {
        let small = IPadGazeGeometry.tenPointTwoInch
        XCTAssertEqual(small.widthCm, 15.59, accuracy: 0.02)   // 1620 px
        XCTAssertEqual(small.heightCm, 20.78, accuracy: 0.02)  // 2160 px
        XCTAssertLessThan(small.cameraYCm, 0)                  // above the screen in portrait

        let large = IPadGazeGeometry.elevenInch
        XCTAssertEqual(large.widthCm, 15.78, accuracy: 0.02)   // 1640 px
        XCTAssertEqual(large.heightCm, 22.71, accuracy: 0.02)  // 2360 px
        XCTAssertEqual(large.cameraYCm, large.heightCm / 2, accuracy: 0.001) // on a long side
    }

    func testFirstGazeDwellIsMarkedAsGazeEvidence() {
        let manager = DwellSelectionManager()
        manager.isEnabled = true
        let savedDwell = AppSettings.shared.dwellTime
        let savedRepeat = AppSettings.shared.enableRepeatDwell
        let savedDelay = AppSettings.shared.repeatDwellDelay
        defer {
            AppSettings.shared.dwellTime = savedDwell
            AppSettings.shared.enableRepeatDwell = savedRepeat
            AppSettings.shared.repeatDwellDelay = savedDelay
            manager.reset()
        }
        AppSettings.shared.dwellTime = 0.12
        AppSettings.shared.enableRepeatDwell = true
        AppSettings.shared.repeatDwellDelay = 0.55

        manager.registerButton(id: "phrase_a", frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        XCTAssertEqual(manager.frame(forButton: "phrase_a"), CGRect(x: 0, y: 0, width: 200, height: 200))
        manager.updateGazePosition(CGPoint(x: 100, y: 100))

        let expectation = XCTestExpectation(description: "first dwell is evidence, repeat is not")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            XCTAssertEqual(manager.lastActivation?.viaGazeDwell, true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.95) {
            XCTAssertGreaterThanOrEqual(manager.activationToken, 2)
            XCTAssertEqual(manager.lastActivation?.viaGazeDwell, false)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.5)
    }

    func testExternalActivationIsNotGazeEvidence() {
        let manager = DwellSelectionManager()
        manager.isEnabled = true
        manager.registerButton(id: "phrase_b", frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        manager.updateGazePosition(CGPoint(x: 100, y: 100))
        manager.activateHoveredButton()
        XCTAssertEqual(manager.lastActivation?.buttonId, "phrase_b")
        XCTAssertEqual(manager.lastActivation?.viaGazeDwell, false)
    }
}
