import AVFoundation
import UIKit
import Combine
/// Manages camera capture for eye tracking.
class CameraManager: NSObject, ObservableObject {
    let captureSession = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "com.switch2go.camera.session")

    /// Callback for each video frame
    var frameHandler: ((CMSampleBuffer) -> Void)?

    /// Called on the main thread whenever the device orientation changes.
    /// Consumers can use this to update screen dimensions, etc.
    var orientationDidChange: (() -> Void)?

    /// Capture session was interrupted (background, phone call, etc.).
    var onCaptureInterrupted: (() -> Void)?
    /// Interruption ended.
    var onCaptureResumed: (() -> Void)?
    /// Runtime error or media-services reset — session needs a full restart.
    var onCaptureRuntimeError: (() -> Void)?

    /// The current image orientation metadata for MediaPipe.
    /// This tells MPImage how pixel rows/columns relate to an upright image given
    /// the connection rotation + mirroring. It is NOT the device orientation.
    private(set) var mediaPipeSampleBufferOrientation: UIImage.Orientation = .up

    /// The current video rotation angle applied to the camera connection.
    @Published private(set) var currentVideoRotationAngle: CGFloat = 0

    @Published var isRunning = false
    @Published var permissionGranted = false
    @Published var error: CameraError?

    enum CameraError: Error, LocalizedError {
        case noFrontCamera
        case permissionDenied
        case setupFailed(Error)

        var errorDescription: String? {
            switch self {
            case .noFrontCamera:
                return "No front camera available on this device"
            case .permissionDenied:
                return "Camera permission was denied"
            case .setupFailed(let error):
                return "Camera setup failed: \(error.localizedDescription)"
            }
        }
    }

    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    /// The front camera in use, once configured.
    private(set) var cameraDevice: AVCaptureDevice?
    private var rotationObservation: NSKeyValueObservation?
    private var centerStageObservation: NSKeyValueObservation?
    /// The user's Center Stage choice while self-calibrating gaze has it off.
    /// Saved, so it can still be restored if the app closes in between.
    private static let savedCenterStageKey = "centerStageEnabledBeforeSelfCalibration"

    override init() {
        super.init()
        // Sync already-decided authorization only. Do not prompt here —
        // GazeTrackingManager is created at launch, and requesting camera
        // access in init interrupts first-launch onboarding with a system alert.
        syncExistingAuthorization()

        NotificationCenter.default.addObserver(
            forName: NSNotification.Name("DebugCameraRotationChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateRotationAngle()
        }

        NotificationCenter.default.addObserver(
            forName: AppSettings.cameraQualityChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.applyCaptureQuality()
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sessionWasInterrupted(_:)),
            name: AVCaptureSession.wasInterruptedNotification,
            object: captureSession
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sessionInterruptionEnded(_:)),
            name: AVCaptureSession.interruptionEndedNotification,
            object: captureSession
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sessionRuntimeError(_:)),
            name: AVCaptureSession.runtimeErrorNotification,
            object: captureSession
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(mediaServicesWereReset(_:)),
            name: AVAudioSession.mediaServicesWereResetNotification,
            object: nil
        )
    }

    deinit {
        rotationObservation?.invalidate()
        centerStageObservation?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func sessionWasInterrupted(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.onCaptureInterrupted?()
        }
    }

    @objc private func sessionInterruptionEnded(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.onCaptureResumed?()
        }
    }

    @objc private func sessionRuntimeError(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.onCaptureRuntimeError?()
        }
    }

    @objc private func mediaServicesWereReset(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.onCaptureRuntimeError?()
        }
    }

    // MARK: - Orientation Handling

    /// Handle changes to the rotation angle from the rotation coordinator.
    private func handleRotationAngleChange(_ angle: CGFloat) {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            
            let debugRotation = AppSettings.shared.debugCameraRotation
            let targetAngle = debugRotation >= 0 ? CGFloat(debugRotation) : angle
            
            if let connection = self.videoOutput.connection(with: .video) {
                if connection.isVideoRotationAngleSupported(targetAngle) {
                    self.captureSession.beginConfiguration()
                    connection.videoRotationAngle = targetAngle
                    self.captureSession.commitConfiguration()
                }
            }
            
            DispatchQueue.main.async {
                self.currentVideoRotationAngle = targetAngle
                self.orientationDidChange?()
            }
        }
    }
    
    /// Update the camera rotation angle manually (used for debugging)
    func updateRotationAngle() {
        if let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture {
            handleRotationAngleChange(angle)
        }
    }

    /// Apply current authorization without prompting. Used at init so cold
    /// launch does not show the system camera dialog until tracking starts.
    private func syncExistingAuthorization() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            permissionGranted = true
            setupCamera()

        case .denied, .restricted:
            permissionGranted = false
            error = .permissionDenied

        case .notDetermined:
            break

        @unknown default:
            permissionGranted = false
        }
    }

    /// Check and request camera permission when tracking actually starts.
    private func checkPermission(onGranted: (() -> Void)? = nil) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            permissionGranted = true
            onGranted?()

        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.permissionGranted = granted
                    if granted {
                        onGranted?()
                    } else {
                        self?.error = .permissionDenied
                    }
                }
            }

        case .denied, .restricted:
            permissionGranted = false
            error = .permissionDenied

        @unknown default:
            permissionGranted = false
        }
    }

    /// Setup camera capture session.
    private func setupCamera() {
        sessionQueue.async { [weak self] in
            self?.configureSession()
        }
    }

    private func configureSession() {
        // Leave the shared playback session alone. The default (true) makes
        // the camera deactivate TTS and clip audio while eye tracking runs.
        captureSession.automaticallyConfiguresApplicationAudioSession = false
        captureSession.beginConfiguration()
        captureSession.sessionPreset = .medium  // 480p — lower noise, faster processing

        // Get front camera
        guard let camera = AVCaptureDevice.default(
            .builtInWideAngleCamera,
            for: .video,
            position: .front
        ) else {
            DispatchQueue.main.async {
                self.error = .noFrontCamera
            }
            captureSession.commitConfiguration()
            return
        }

        cameraDevice = camera
        // Zoom cannot be set while Center Stage is active, so set it when that ends.
        centerStageObservation = camera.observe(\.isCenterStageActive, options: [.new]) { [weak self] _, _ in
            self?.sessionQueue.async { self?.applyZoom() }
        }

        do {
            // Configure camera for optimal face tracking
            try camera.lockForConfiguration()
            if camera.isFocusModeSupported(.continuousAutoFocus) {
                camera.focusMode = .continuousAutoFocus
            }
            if camera.isExposureModeSupported(.continuousAutoExposure) {
                camera.exposureMode = .continuousAutoExposure
            }
            camera.unlockForConfiguration()

            // Add input
            let input = try AVCaptureDeviceInput(device: camera)
            if captureSession.canAddInput(input) {
                captureSession.addInput(input)
            }
        } catch {
            DispatchQueue.main.async {
                self.error = .setupFailed(error)
            }
            captureSession.commitConfiguration()
            return
        }

        // Configure video output
        videoOutput.setSampleBufferDelegate(self, queue: sessionQueue)
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]

        if captureSession.canAddOutput(videoOutput) {
            captureSession.addOutput(videoOutput)
        }

        // Developer-mode capture size (default stays 480p).
        configureSessionPreset()

        // Set up rotation coordinator for iOS 17+
        let coordinator = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: nil)
        self.rotationCoordinator = coordinator
        self.rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]) { [weak self] coordinator, _ in
            self?.handleRotationAngleChange(coordinator.videoRotationAngleForHorizonLevelCapture)
        }

        // Configure connection for front camera with correct orientation
        if let connection = videoOutput.connection(with: .video) {
            // Mirror front camera so the image matches a natural "mirror" view.
            // This is important: the shared gaze calculator expects mirrored coordinates
            // (looking right → positive gazeX → right side of screen).
            if connection.isVideoMirroringSupported {
                connection.isVideoMirrored = true
            }

            // Lock rotation based on device type and current orientation
            let debugRotation = AppSettings.shared.debugCameraRotation
            let targetAngle = debugRotation >= 0 ? CGFloat(debugRotation) : coordinator.videoRotationAngleForHorizonLevelCapture
            
            if connection.isVideoRotationAngleSupported(targetAngle) {
                connection.videoRotationAngle = targetAngle
            }

            DispatchQueue.main.async { [weak self] in
                self?.currentVideoRotationAngle = targetAngle
            }

            // After AVFoundation applies rotation and mirroring, the pixel
            // buffer contains an upright, horizontally-mirrored image — the same
            // as a "selfie" view.  Tell MediaPipe it's mirrored so landmarks match.
            mediaPipeSampleBufferOrientation = .upMirrored
        }

        captureSession.commitConfiguration()
        applyZoom()
    }

    /// Whether the device is currently in the tracking-supported orientation
    /// (landscape right — home button on RIGHT, camera on LEFT).
    ///
    /// UIInterfaceOrientation naming note:
    ///   .landscapeRight  → home button on the RIGHT  (what the user wants)
    ///   .landscapeLeft   → home button on the LEFT
    static var isTrackingSupportedOrientation: Bool {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else {
            return false
        }

        let orientation: UIInterfaceOrientation
        if #available(iOS 18.0, *) {
            orientation = scene.effectiveGeometry.interfaceOrientation
        } else {
            orientation = scene.interfaceOrientation
        }

        // Explicitly disable tracking in portrait upside-down.
        return orientation != .portraitUpsideDown
    }

    // MARK: - Capture quality (developer mode)

    /// Presets from the requested size down to 480p; the first the iPad supports wins.
    private static func presets(for quality: String) -> [AVCaptureSession.Preset] {
        switch quality {
        case "maximum": return [.hd1920x1080, .hd1280x720, .medium]
        case "high": return [.hd1280x720, .medium]
        default: return [.medium]
        }
    }

    /// Call inside begin/commitConfiguration, after the camera input is added.
    private func configureSessionPreset() {
        let quality = AppSettings.shared.cameraQuality
        for preset in Self.presets(for: quality) where captureSession.canSetSessionPreset(preset) {
            if captureSession.sessionPreset != preset {
                captureSession.sessionPreset = preset
            }
            DebugLog.info("Camera preset: \(preset.rawValue) (requested \(quality))", tag: "Camera")
            return
        }
    }

    /// Fixed zoom, clamped to what the active format allows.
    private func applyZoom() {
        guard let device = cameraDevice else { return }
        // Center Stage drives the framing itself; leave zoom alone while it is active.
        if device.isCenterStageActive {
            DebugLog.info("Camera zoom skipped: Center Stage is active", tag: "Camera")
            return
        }
        let requested = CGFloat(max(1.0, AppSettings.shared.cameraZoom))
        let zoom = min(requested, device.activeFormat.videoMaxZoomFactor)
        guard device.videoZoomFactor != zoom else { return }
        do {
            try device.lockForConfiguration()
            device.videoZoomFactor = zoom
            device.unlockForConfiguration()
            DebugLog.info("Camera zoom: \(zoom)×", tag: "Camera")
        } catch {
            DebugLog.warn("Camera zoom failed: \(error)", tag: "Camera")
        }
    }

    /// Re-apply capture size and zoom from settings (works while running).
    func applyCaptureQuality() {
        sessionQueue.async { [weak self] in
            guard let self, !self.captureSession.inputs.isEmpty else { return }
            self.captureSession.beginConfiguration()
            self.configureSessionPreset()
            self.captureSession.commitConfiguration()
            self.applyZoom()
        }
    }

    /// Short description for the live stats panel.
    var captureInfoText: String {
        guard let device = cameraDevice else { return "Camera not set up" }
        let quality = AppSettings.shared.cameraQuality
        let centerStage = device.isCenterStageActive ? "on" : "off"
        return "Quality \(quality), zoom \(String(format: "%.1f", device.videoZoomFactor))×, "
            + "FOV \(Int(Self.fieldOfView(of: device)))°, Center Stage \(centerStage)"
    }

    /// Horizontal field of view (degrees, sensor long side) and zoom of the
    /// active camera format, for the self-calibrating gaze model.
    var fieldOfViewAndZoom: (fieldOfView: Float, zoom: Float)? {
        guard let device = cameraDevice else { return nil }
        return (Self.fieldOfView(of: device), Float(device.videoZoomFactor))
    }

    /// Field of view of the frames the app actually receives. Ultra-wide cameras
    /// can straighten the picture, which changes the angle it covers.
    private static func fieldOfView(of device: AVCaptureDevice) -> Float {
        let format = device.activeFormat
        if device.isGeometricDistortionCorrectionSupported,
           device.isGeometricDistortionCorrectionEnabled,
           format.geometricDistortionCorrectedVideoFieldOfView > 0 {
            return format.geometricDistortionCorrectedVideoFieldOfView
        }
        return format.videoFieldOfView
    }

    /// Whether the frames are mirrored like a selfie. The geometric gaze model
    /// has to be told, because MediaPipe's landmarks look the same either way.
    var isImageMirrored: Bool {
        videoOutput.connection(with: .video)?.isVideoMirrored ?? false
    }

    /// Center Stage (iPad 9th gen and later) pans and zooms on its own, which
    /// changes the camera's geometry from frame to frame. The geometric gaze
    /// model needs it off; otherwise put back the user's choice and leave it to them.
    func setCenterStageAllowed(_ allowed: Bool) {
        let defaults = UserDefaults.standard
        if allowed {
            if let wasEnabled = defaults.object(forKey: Self.savedCenterStageKey) as? Bool {
                if !wasEnabled {
                    defaults.removeObject(forKey: Self.savedCenterStageKey)
                } else if cameraDevice?.activeFormat.isCenterStageSupported ?? true {
                    // The app may only set this while it is in control.
                    AVCaptureDevice.centerStageControlMode = .app
                    AVCaptureDevice.isCenterStageEnabled = true
                    defaults.removeObject(forKey: Self.savedCenterStageKey)
                }
            }
            AVCaptureDevice.centerStageControlMode = .user
        } else {
            if defaults.object(forKey: Self.savedCenterStageKey) == nil {
                defaults.set(AVCaptureDevice.isCenterStageEnabled, forKey: Self.savedCenterStageKey)
            }
            AVCaptureDevice.centerStageControlMode = .app
            AVCaptureDevice.isCenterStageEnabled = false
            sessionQueue.async { [weak self] in self?.applyZoom() }
        }
    }

    /// Start camera capture. Requests permission on first use if still undetermined.
    func start() {
        checkPermission { [weak self] in
            self?.startSessionIfNeeded()
        }
    }

    private func startSessionIfNeeded() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }

            if self.captureSession.inputs.isEmpty {
                self.configureSession()
            }

            guard !self.captureSession.inputs.isEmpty else { return }
            guard !self.captureSession.isRunning else {
                DispatchQueue.main.async { self.isRunning = true }
                return
            }

            self.captureSession.startRunning()
            DispatchQueue.main.async {
                self.isRunning = true
            }
        }
    }

    /// Stop camera capture.
    func stop() {
        sessionQueue.async { [weak self] in
            guard let self = self, self.captureSession.isRunning else { return }

            self.captureSession.stopRunning()

            DispatchQueue.main.async {
                self.isRunning = false
            }
        }
    }
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate
extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        frameHandler?(sampleBuffer)
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didDrop sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        // Frame was dropped - this is normal under heavy load
    }
}
