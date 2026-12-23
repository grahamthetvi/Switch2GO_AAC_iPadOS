import Combine
import Foundation
import SwiftUI
import UIKit
import VocableShared

// MARK: - iPad screen and camera geometry

/// Physical screen size and front-camera position for the iPads this app
/// supports (iPad 7th–11th generation), used by self-calibrating eye gaze.
///
/// All five models have a 264 ppi screen. They come in two layouts:
/// - 7th, 8th, 9th gen (10.2"): camera centred on the short edge (above the
///   screen in portrait, on the LEFT in landscape-right).
/// - 10th, 11th gen (10.9"/11"): camera centred on the long edge (above the
///   screen in landscape, on a side in portrait).
///
/// Camera offsets from the screen edge are estimates from the published
/// device and screen sizes; the self-calibration absorbs small errors.
enum IPadGazeGeometry {
    /// Portrait layout: screen size and camera position, in cm, measured from
    /// the screen's top-left corner with the device upright in portrait.
    struct Layout: Equatable {
        let name: String
        let widthCm: Float
        let heightCm: Float
        let cameraXCm: Float
        let cameraYCm: Float
    }

    private static let cmPerPixel: Float = 2.54 / 264

    /// iPad 7th, 8th, 9th generation: 1620 × 2160 px.
    static let tenPointTwoInch = Layout(
        name: "iPad 10.2-inch (7th–9th gen)",
        widthCm: 1620 * cmPerPixel,
        heightCm: 2160 * cmPerPixel,
        cameraXCm: 1620 * cmPerPixel / 2,
        cameraYCm: -1.05
    )

    /// **Check on a device:** held in portrait with the top (Touch ID) button
    /// at the top, is the 10th/11th gen front camera on the RIGHT edge?
    /// Published sources do not say clearly. If it is on the left, set false.
    static let landscapeEdgeCameraIsOnPortraitRight = true

    /// iPad 10th and 11th generation: 1640 × 2360 px.
    static let elevenInch: Layout = {
        let w: Float = 1640 * cmPerPixel
        let h: Float = 2360 * cmPerPixel
        return Layout(
            name: "iPad 10.9/11-inch (10th–11th gen)",
            widthCm: w,
            heightCm: h,
            cameraXCm: landscapeEdgeCameraIsOnPortraitRight ? w + 0.55 : -0.55,
            cameraYCm: h / 2
        )
    }()

    /// Hardware model identifier, e.g. "iPad13,18".
    static var modelIdentifier: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return simulated
        }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }

    /// The layout for this iPad, or nil if it is not a supported model.
    /// - Parameter nativeLongSide: Long side of the screen in physical pixels
    ///   (`UIScreen.nativeBounds`), used for models not in the list.
    static func currentLayout(nativeLongSide: CGFloat) -> Layout? {
        switch modelIdentifier {
        case "iPad7,11", "iPad7,12",   // 7th gen
             "iPad11,6", "iPad11,7",   // 8th gen
             "iPad12,1", "iPad12,2":   // 9th gen
            return tenPointTwoInch
        case "iPad13,18", "iPad13,19", // 10th gen
             "iPad15,7", "iPad15,8":   // 11th gen (A16)
            return elevenInch
        default:
            // Unknown identifier (e.g. a newer model): match by native resolution.
            if nativeLongSide == 2160 { return tenPointTwoInch }
            if nativeLongSide == 2360 { return elevenInch }
            return nil
        }
    }

    /// Screen geometry in the current interface orientation, or nil when the
    /// model is unknown or the app is not full screen (Split View, Stage Manager).
    static func screenGeometry(
        orientation: UIInterfaceOrientation,
        boundsPoints: CGSize,
        screen uiScreen: UIScreen
    ) -> ScreenGeometry? {
        let native = uiScreen.nativeBounds.size
        guard let layout = currentLayout(nativeLongSide: max(native.width, native.height)),
              boundsPoints.width > 0, boundsPoints.height > 0 else { return nil }
        let screen = uiScreen.bounds.size
        let fullScreen = abs(max(screen.width, screen.height) - max(boundsPoints.width, boundsPoints.height)) < 2
            && abs(min(screen.width, screen.height) - min(boundsPoints.width, boundsPoints.height)) < 2
        guard fullScreen else { return nil }

        let w = layout.widthCm
        let h = layout.heightCm
        let cx = layout.cameraXCm
        let cy = layout.cameraYCm
        // (width, height, cameraX, cameraY) in the current orientation.
        let mapped: (Float, Float, Float, Float)
        switch orientation {
        case .portrait:
            mapped = (w, h, cx, cy)
        case .portraitUpsideDown:
            mapped = (w, h, w - cx, h - cy)
        case .landscapeRight: // portrait top edge on the LEFT
            mapped = (h, w, cy, w - cx)
        case .landscapeLeft:  // portrait top edge on the RIGHT
            mapped = (h, w, h - cy, cx)
        default:
            return nil
        }
        return ScreenGeometry(
            widthPoints: Float(boundsPoints.width),
            heightPoints: Float(boundsPoints.height),
            widthCm: mapped.0,
            heightCm: mapped.1,
            cameraXCm: mapped.2,
            cameraYCm: mapped.3
        )
    }

    /// Focal length in camera-frame pixels from the camera's horizontal field of
    /// view (degrees, for the sensor's long side) and the frame's long side.
    static func focalLengthPixels(fieldOfViewDegrees: Float, zoomFactor: Float, frameLongSide: Float) -> Float? {
        guard fieldOfViewDegrees > 1, fieldOfViewDegrees < 179, frameLongSide > 0 else { return nil }
        let halfAngle = Double(fieldOfViewDegrees) * .pi / 360
        return Float(Double(frameLongSide) / 2 / tan(halfAngle)) * max(zoomFactor, 1)
    }
}

// MARK: - Status for the developer screen

/// What self-calibrating gaze is doing, for the developer settings screen.
final class SelfCalibrationMonitor: ObservableObject {
    static let shared = SelfCalibrationMonitor()

    /// Posted by Settings to forget everything the self-calibration learned.
    static let resetRequested = Notification.Name("SelfCalibrationResetRequested")

    @Published var statusText = "Not running"

    private init() {}

    func update(_ text: String) {
        if Thread.isMainThread {
            if statusText != text { statusText = text }
        } else {
            DispatchQueue.main.async { [weak self] in self?.update(text) }
        }
    }
}
