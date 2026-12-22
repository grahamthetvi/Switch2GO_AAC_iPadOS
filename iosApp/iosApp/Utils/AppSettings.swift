import Foundation
import SwiftUI
import Combine

/// UserDefaults wrapper for app settings
class AppSettings: ObservableObject {
    static let shared = AppSettings()
    
    private let defaults = UserDefaults.standard
    
    // MARK: - Keys
    private enum Keys {
        static let symbolCount = "symbolCount"
        static let dwellTime = "dwellTime"
        static let sensitivity = "sensitivity"
        static let useGPU = "useGPU"
        static let trackingMode = "trackingMode"
        static let smoothingMode = "smoothingMode"
        static let headPoseMethod = "headPoseMethod"
        static let buttonSnapping = "buttonSnapping"
        static let buttonSnapDistance = "buttonSnapDistance"
        static let selfCalibratingGaze = "selfCalibratingGaze"
        static let childFaceSize = "childFaceSize"
        static let cameraQuality = "cameraQuality"
        static let cameraZoom = "cameraZoom"
        static let eyeSelection = "eyeSelection"
        static let gazeAmplification = "gazeAmplification"
        static let enableOutOfBoundsHiding = "enableOutOfBoundsHiding"
        static let showTrackingErrorBanner = "showTrackingErrorBanner"
        static let enableDoubleBlinkRecenter = "enableDoubleBlinkRecenter"
        static let enableAutoRecenter = "enableAutoRecenter"
        static let enableRepeatDwell = "enableRepeatDwell"
        static let repeatDwellDelay = "repeatDwellDelay"
        static let mediaPlaybackDelay = "mediaPlaybackDelay"
        static let speechRate = "speechRate"
        static let speechVoiceIdentifier = "speechVoiceIdentifier"
        static let headCameraPosition = "headCameraPosition"
        static let headCameraOffsetYaw = "headCameraOffsetYaw"
        static let headCameraOffsetPitch = "headCameraOffsetPitch"
        static let headSensitivityX = "headSensitivityX"
        static let headSensitivityY = "headSensitivityY"
        static let selectionMode = "selectionMode"
        static let appBorderColor = "appBorderColor"
        static let appLanguageOverride = "appLanguageOverride"
        
        // Switch Control
        static let switchControlEnabled = "switchControlEnabled"
        static let switchControlMode = "switchControlMode"
        static let switchScanInterval = "switchScanInterval"
        
        // HID key mapping (usage codes)
        static let switchKey1 = "switchKey1"
        static let switchKey2 = "switchKey2"
        static let switchKey3 = "switchKey3"
        static let switchKey4 = "switchKey4"
        static let switchOutputPeripheralUUID = "switchOutputPeripheralUUID"
        static let scannerPeripheralUUID = "scannerPeripheralUUID"
        
        // Onboarding
        static let hasSeenOnboarding = "hasSeenOnboarding"
        static let hasSeenPhraseMediaDelayTip = "hasSeenPhraseMediaDelayTip"
        
        // Debugging
        static let showDebugCameraPreview = "showDebugCameraPreview"
        static let debugCameraRotation = "debugCameraRotation"
        static let enableTrackingDiagnostics = "enableTrackingDiagnostics"
        
        // Per-position colors (9 positions)
        static func symbolColor(_ position: Int) -> String {
            return "symbolColor\(position)"
        }
    }
    
    // MARK: - CVI Display Settings
    
    /// Number of symbols to display per page (1-4)
    @Published var symbolCount: Int {
        didSet {
            defaults.set(symbolCount, forKey: Keys.symbolCount)
        }
    }
    
    /// Get color for symbol position (1-indexed, 1-4)
    func getSymbolColor(position: Int) -> Color {
        guard position >= 1 && position <= 4 else { return defaultColors[0] }
        
        if let colorValue = defaults.object(forKey: Keys.symbolColor(position)) as? UInt32 {
            return Color(hex: colorValue)
        }
        return defaultColors[position - 1]
    }
    
    /// Set color for symbol position (1-indexed, 1-4)
    func setSymbolColor(position: Int, color: Color) {
        guard position >= 1 && position <= 4 else { return }
        defaults.set(color.toHex(), forKey: Keys.symbolColor(position))
        objectWillChange.send()
    }
    
    /// Reset all colors to defaults
    func resetColorsToDefaults() {
        for position in 1...4 {
            defaults.removeObject(forKey: Keys.symbolColor(position))
        }
        objectWillChange.send()
    }
    
    // Default colors for each position (1-indexed)
    private let defaultColors: [Color] = [
        Color(hex: 0xFFE53935), // Red
        Color(hex: 0xFF1E88E5), // Blue
        Color(hex: 0xFF43A047), // Green
        Color(hex: 0xFFFB8C00), // Orange
        Color(hex: 0xFF8E24AA), // Purple
        Color(hex: 0xFF00ACC1), // Cyan
        Color(hex: 0xFFF06292), // Pink
        Color(hex: 0xFFFFEE58), // Yellow
        Color(hex: 0xFF78909C)  // Grey
    ]
    
    // MARK: - Eye Tracking Settings
    
    /// Dwell time in seconds (0.5 - 5.0)
    @Published var dwellTime: Double {
        didSet {
            defaults.set(dwellTime, forKey: Keys.dwellTime)
        }
    }
    
    /// Cursor sensitivity (0 = low, 1 = medium, 2 = high)
    @Published var sensitivity: Int {
        didSet {
            defaults.set(sensitivity, forKey: Keys.sensitivity)
        }
    }
    
    /// Use GPU acceleration for MediaPipe
    @Published var useGPU: Bool {
        didSet {
            defaults.set(useGPU, forKey: Keys.useGPU)
        }
    }
    
    /// Tracking mode: "2D" or "3D"
    @Published var trackingMode: String {
        didSet {
            defaults.set(trackingMode, forKey: Keys.trackingMode)
        }
    }
    
    /// Smoothing mode: "none", "simple", "kalman", "adaptive", "combined", "oneEuro"
    @Published var smoothingMode: String {
        didSet {
            defaults.set(smoothingMode, forKey: Keys.smoothingMode)
        }
    }
    
    /// Head angle estimate used for eye-gaze head compensation:
    /// "classic" (landmark ratios) or "faceFit3D" (3D fit of MediaPipe's face model).
    @Published var headPoseMethod: String {
        didSet {
            defaults.set(headPoseMethod, forKey: Keys.headPoseMethod)
        }
    }

    /// Snap the gaze pointer onto the button it is near.
    @Published var buttonSnapping: Bool {
        didSet {
            defaults.set(buttonSnapping, forKey: Keys.buttonSnapping)
        }
    }

    /// How far (points) outside a button the pointer is pulled onto it.
    @Published var buttonSnapDistance: Double {
        didSet {
            defaults.set(buttonSnapDistance, forKey: Keys.buttonSnapDistance)
        }
    }

    /// Beta (developer mode): eye gaze from a 3D head + eye model that learns
    /// from the student's own dwell selections instead of a calibration screen.
    @Published var selfCalibratingGaze: Bool {
        didSet {
            defaults.set(selfCalibratingGaze, forKey: Keys.selfCalibratingGaze)
        }
    }

    /// Child-sized face for self-calibrating gaze distance estimates.
    @Published var childFaceSize: Bool {
        didSet {
            defaults.set(childFaceSize, forKey: Keys.childFaceSize)
        }
    }

    /// Developer mode: camera capture size. "standard" (480p, the default),
    /// "high" (720p) or "maximum" (1080p). Falls back to what the iPad supports.
    @Published var cameraQuality: String {
        didSet {
            defaults.set(cameraQuality, forKey: Keys.cameraQuality)
        }
    }

    /// Developer mode: fixed camera zoom (1.0, 1.5 or 2.0). Center Stage, when on, overrides it.
    @Published var cameraZoom: Double {
        didSet {
            defaults.set(cameraZoom, forKey: Keys.cameraZoom)
        }
    }

    /// Posted when `cameraQuality` or `cameraZoom` changes from Settings.
    static let cameraQualityChanged = Notification.Name("CameraQualityChanged")

    /// Choices for `buttonSnapDistance`.
    static let buttonSnapDistanceRange = 20.0...120.0

    /// Eye selection: "both", "left", "right"
    @Published var eyeSelection: String {
        didSet {
            defaults.set(eyeSelection, forKey: Keys.eyeSelection)
        }
    }

    /// Gaze amplification (1.0x - 2.0x)
    @Published var gazeAmplification: Double {
        didSet {
            defaults.set(gazeAmplification, forKey: Keys.gazeAmplification)
        }
    }

    /// Hide cursor when gaze is out of bounds
    @Published var enableOutOfBoundsHiding: Bool {
        didSet {
            defaults.set(enableOutOfBoundsHiding, forKey: Keys.enableOutOfBoundsHiding)
        }
    }

    /// Show banner when tracking is lost
    @Published var showTrackingErrorBanner: Bool {
        didSet {
            defaults.set(showTrackingErrorBanner, forKey: Keys.showTrackingErrorBanner)
        }
    }

    /// Enable double-blink to recenter
    @Published var enableDoubleBlinkRecenter: Bool {
        didSet {
            defaults.set(enableDoubleBlinkRecenter, forKey: Keys.enableDoubleBlinkRecenter)
        }
    }

    /// Enable auto-recenter when gaze is centered
    @Published var enableAutoRecenter: Bool {
        didSet {
            defaults.set(enableAutoRecenter, forKey: Keys.enableAutoRecenter)
        }
    }

    /// Enable repeat activation if dwelling continues
    @Published var enableRepeatDwell: Bool {
        didSet {
            defaults.set(enableRepeatDwell, forKey: Keys.enableRepeatDwell)
        }
    }

    /// Delay in seconds between repeat dwell activations (0.5 - 5.0)
    @Published var repeatDwellDelay: Double {
        didSet {
            defaults.set(repeatDwellDelay, forKey: Keys.repeatDwellDelay)
        }
    }

    /// Seconds to wait after phrase selection before playing attached video/audio/game (2.0 - 30.0)
    @Published var mediaPlaybackDelay: Double {
        didSet {
            defaults.set(mediaPlaybackDelay, forKey: Keys.mediaPlaybackDelay)
        }
    }

    /// Speech pace multiplier. 1.0 is the normal pace; stored values stay in 0.6...1.4.
    @Published var speechRate: Double {
        didSet {
            let clamped = Self.clampSpeechRate(speechRate)
            if speechRate != clamped {
                speechRate = clamped
                return
            }
            defaults.set(speechRate, forKey: Keys.speechRate)
        }
    }

    /// AVSpeechSynthesisVoice identifier. Empty means the system en-US voice.
    @Published var speechVoiceIdentifier: String {
        didSet {
            defaults.set(speechVoiceIdentifier, forKey: Keys.speechVoiceIdentifier)
        }
    }

    static let speechRateRange = 0.6...1.4

    static func clampSpeechRate(_ value: Double) -> Double {
        min(max(value, speechRateRange.lowerBound), speechRateRange.upperBound)
    }

    // MARK: - Head Tracking Settings

    /// Camera position preset: "center", "left", "right", "custom"
    @Published var headCameraPosition: String {
        didSet {
            defaults.set(headCameraPosition, forKey: Keys.headCameraPosition)
        }
    }

    /// Stored neutral yaw offset from head pose calibration
    @Published var headCameraOffsetYaw: Double {
        didSet {
            defaults.set(headCameraOffsetYaw, forKey: Keys.headCameraOffsetYaw)
        }
    }

    /// Stored neutral pitch offset from head pose calibration
    @Published var headCameraOffsetPitch: Double {
        didSet {
            defaults.set(headCameraOffsetPitch, forKey: Keys.headCameraOffsetPitch)
        }
    }

    /// Head tracking horizontal sensitivity (1.0 - 4.0)
    @Published var headSensitivityX: Double {
        didSet {
            defaults.set(headSensitivityX, forKey: Keys.headSensitivityX)
        }
    }

    /// Head tracking vertical sensitivity (1.0 - 4.0)
    @Published var headSensitivityY: Double {
        didSet {
            defaults.set(headSensitivityY, forKey: Keys.headSensitivityY)
        }
    }

    /// Selection mode: "face", "eyeGaze", or "none"
    @Published var selectionMode: String {
        didSet {
            defaults.set(selectionMode, forKey: Keys.selectionMode)
        }
    }

    /// App border color
    @Published var appBorderColor: Color {
        didSet {
            defaults.set(appBorderColor.toHex(), forKey: Keys.appBorderColor)
        }
    }

    /// Empty string means follow the iPad language. Otherwise an `AppLanguage.rawValue`.
    @Published var appLanguageOverride: String {
        didSet {
            defaults.set(appLanguageOverride, forKey: Keys.appLanguageOverride)
            LocalizationHelper.invalidateCache()
            TTSManager.shared.applyVoice(for: resolvedLanguage)
            NotificationCenter.default.post(name: .appLanguageDidChange, object: nil)
        }
    }

    var resolvedLanguage: AppLanguage {
        AppLanguage.from(id: appLanguageOverride) ?? AppLanguage.fromSystem()
    }

    var followsSystemLanguage: Bool {
        appLanguageOverride.isEmpty
    }

    // MARK: - Switch Control Settings

    /// Whether external keyboard/BLE switch control is enabled
    @Published var switchControlEnabled: Bool {
        didSet {
            defaults.set(switchControlEnabled, forKey: Keys.switchControlEnabled)
        }
    }

    /// Switch control mode: "scanning" or "directPhrase"
    @Published var switchControlMode: String {
        didSet {
            defaults.set(switchControlMode, forKey: Keys.switchControlMode)
        }
    }

    /// Auto-scan interval in seconds (scanning mode)
    @Published var switchScanInterval: Double {
        didSet {
            defaults.set(switchScanInterval, forKey: Keys.switchScanInterval)
        }
    }

    /// HID usage code for switch 1 / select / phrase 1 (default: Key "1" = 30)
    @Published var switchKey1: Int {
        didSet {
            defaults.set(switchKey1, forKey: Keys.switchKey1)
        }
    }

    /// HID usage code for switch 2 key (default: Key "2" = 31)
    @Published var switchKey2: Int {
        didSet {
            defaults.set(switchKey2, forKey: Keys.switchKey2)
        }
    }

    /// HID usage code for switch 3 key (default: Key "3" = 32)
    @Published var switchKey3: Int {
        didSet {
            defaults.set(switchKey3, forKey: Keys.switchKey3)
        }
    }

    /// HID usage code for switch 4 key (default: Key "4" = 33)
    @Published var switchKey4: Int {
        didSet {
            defaults.set(switchKey4, forKey: Keys.switchKey4)
        }
    }

    /// Last ESP32 used for environmental-control (PowerLink) output.
    @Published var switchOutputPeripheralUUID: String? {
        didSet {
            if let switchOutputPeripheralUUID {
                defaults.set(switchOutputPeripheralUUID, forKey: Keys.switchOutputPeripheralUUID)
            } else {
                defaults.removeObject(forKey: Keys.switchOutputPeripheralUUID)
            }
        }
    }

    /// Last AAC Scanner used for switch input.
    @Published var scannerPeripheralUUID: String? {
        didSet {
            if let scannerPeripheralUUID {
                defaults.set(scannerPeripheralUUID, forKey: Keys.scannerPeripheralUUID)
            } else {
                defaults.removeObject(forKey: Keys.scannerPeripheralUUID)
            }
        }
    }

    // MARK: - Onboarding

    /// Whether the user has seen the first-launch onboarding
    @Published var hasSeenOnboarding: Bool {
        didSet {
            defaults.set(hasSeenOnboarding, forKey: Keys.hasSeenOnboarding)
        }
    }

    /// Whether the user has seen the tip about video/audio/game delay when editing a phrase
    @Published var hasSeenPhraseMediaDelayTip: Bool {
        didSet {
            defaults.set(hasSeenPhraseMediaDelayTip, forKey: Keys.hasSeenPhraseMediaDelayTip)
        }
    }
    
    // MARK: - Debugging
    
    /// Show raw camera preview overlay with MediaPipe landmarks
    @Published var showDebugCameraPreview: Bool {
        didSet {
            defaults.set(showDebugCameraPreview, forKey: Keys.showDebugCameraPreview)
        }
    }
    
    /// Manual override for camera rotation angle to MediaPipe (0, 90, 180, 270)
    @Published var debugCameraRotation: Double {
        didSet {
            defaults.set(debugCameraRotation, forKey: Keys.debugCameraRotation)
        }
    }

    /// Enable periodic runtime diagnostics logging for gaze tracking
    @Published var enableTrackingDiagnostics: Bool {
        didSet {
            defaults.set(enableTrackingDiagnostics, forKey: Keys.enableTrackingDiagnostics)
        }
    }
    
    // MARK: - Initialization
    
    private init() {
        // Load saved values or use defaults
        self.symbolCount = defaults.object(forKey: Keys.symbolCount) as? Int ?? 2
        self.dwellTime = defaults.object(forKey: Keys.dwellTime) as? Double ?? 1.0
        self.sensitivity = defaults.object(forKey: Keys.sensitivity) as? Int ?? 1
        self.useGPU = defaults.object(forKey: Keys.useGPU) as? Bool ?? false
        self.trackingMode = defaults.string(forKey: Keys.trackingMode) ?? "2D"
        self.smoothingMode = defaults.string(forKey: Keys.smoothingMode) ?? "adaptive"
        self.headPoseMethod = defaults.string(forKey: Keys.headPoseMethod) ?? "classic"
        self.buttonSnapping = defaults.object(forKey: Keys.buttonSnapping) as? Bool ?? false
        self.buttonSnapDistance = defaults.object(forKey: Keys.buttonSnapDistance) as? Double ?? 60.0
        self.selfCalibratingGaze = defaults.object(forKey: Keys.selfCalibratingGaze) as? Bool ?? false
        self.childFaceSize = defaults.object(forKey: Keys.childFaceSize) as? Bool ?? false
        self.cameraQuality = defaults.string(forKey: Keys.cameraQuality) ?? "standard"
        self.cameraZoom = defaults.object(forKey: Keys.cameraZoom) as? Double ?? 1.0
        self.eyeSelection = defaults.string(forKey: Keys.eyeSelection) ?? "both"
        self.gazeAmplification = defaults.object(forKey: Keys.gazeAmplification) as? Double ?? 1.0
        self.enableOutOfBoundsHiding = defaults.object(forKey: Keys.enableOutOfBoundsHiding) as? Bool ?? true
        self.showTrackingErrorBanner = defaults.object(forKey: Keys.showTrackingErrorBanner) as? Bool ?? true
        self.enableDoubleBlinkRecenter = defaults.object(forKey: Keys.enableDoubleBlinkRecenter) as? Bool ?? true
        self.enableAutoRecenter = defaults.object(forKey: Keys.enableAutoRecenter) as? Bool ?? false
        self.enableRepeatDwell = defaults.object(forKey: Keys.enableRepeatDwell) as? Bool ?? false
        self.repeatDwellDelay = defaults.object(forKey: Keys.repeatDwellDelay) as? Double ?? 1.0
        self.mediaPlaybackDelay = defaults.object(forKey: Keys.mediaPlaybackDelay) as? Double ?? 3.0
        let storedSpeechRate = defaults.object(forKey: Keys.speechRate) as? Double ?? 1.0
        let clampedSpeechRate = Self.clampSpeechRate(storedSpeechRate)
        self.speechRate = clampedSpeechRate
        if defaults.object(forKey: Keys.speechRate) != nil, storedSpeechRate != clampedSpeechRate {
            defaults.set(clampedSpeechRate, forKey: Keys.speechRate)
        }
        self.speechVoiceIdentifier = defaults.string(forKey: Keys.speechVoiceIdentifier) ?? ""
        self.headCameraPosition = defaults.string(forKey: Keys.headCameraPosition) ?? "left"
        self.headCameraOffsetYaw = defaults.object(forKey: Keys.headCameraOffsetYaw) as? Double ?? 4.0
        self.headCameraOffsetPitch = defaults.object(forKey: Keys.headCameraOffsetPitch) as? Double ?? 0.0
        self.headSensitivityX = defaults.object(forKey: Keys.headSensitivityX) as? Double ?? 2.0
        self.headSensitivityY = defaults.object(forKey: Keys.headSensitivityY) as? Double ?? 2.5
        self.selectionMode = defaults.string(forKey: Keys.selectionMode) ?? "none"
        let borderHex = defaults.object(forKey: Keys.appBorderColor) as? UInt32 ?? 0xFF000000
        self.appBorderColor = Color(hex: borderHex)
        self.appLanguageOverride = defaults.string(forKey: Keys.appLanguageOverride) ?? ""

        // Switch Control
        self.switchControlEnabled = defaults.object(forKey: Keys.switchControlEnabled) as? Bool ?? false
        let savedMode = defaults.string(forKey: Keys.switchControlMode)
        self.switchControlMode = SwitchControlMode.migrated(from: savedMode).rawValue
        self.switchScanInterval = defaults.object(forKey: Keys.switchScanInterval) as? Double ?? 1.5
        self.switchKey1 = defaults.object(forKey: Keys.switchKey1) as? Int ?? 30  // Key "1"
        self.switchKey2 = defaults.object(forKey: Keys.switchKey2) as? Int ?? 31  // Key "2"
        self.switchKey3 = defaults.object(forKey: Keys.switchKey3) as? Int ?? 32  // Key "3"
        self.switchKey4 = defaults.object(forKey: Keys.switchKey4) as? Int ?? 33  // Key "4"
        self.switchOutputPeripheralUUID = defaults.string(forKey: Keys.switchOutputPeripheralUUID)
        self.scannerPeripheralUUID = defaults.string(forKey: Keys.scannerPeripheralUUID)

        // Onboarding
        self.hasSeenOnboarding = defaults.object(forKey: Keys.hasSeenOnboarding) as? Bool ?? false
        self.hasSeenPhraseMediaDelayTip = defaults.object(forKey: Keys.hasSeenPhraseMediaDelayTip) as? Bool ?? false
        
        // Debugging
        self.showDebugCameraPreview = defaults.object(forKey: Keys.showDebugCameraPreview) as? Bool ?? false
        self.debugCameraRotation = defaults.object(forKey: Keys.debugCameraRotation) as? Double ?? -1.0
        self.enableTrackingDiagnostics = defaults.object(forKey: Keys.enableTrackingDiagnostics) as? Bool ?? false
    }
    
    /// Reset all settings to defaults
    func resetToDefaults() {
        symbolCount = 2
        hasSeenOnboarding = false
        hasSeenPhraseMediaDelayTip = false
        dwellTime = 1.0
        sensitivity = 1
        useGPU = false
        trackingMode = "2D"
        smoothingMode = "adaptive"
        headPoseMethod = "classic"
        buttonSnapping = false
        buttonSnapDistance = 60.0
        selfCalibratingGaze = false
        childFaceSize = false
        cameraQuality = "standard"
        cameraZoom = 1.0
        eyeSelection = "both"
        gazeAmplification = 1.0
        enableOutOfBoundsHiding = true
        showTrackingErrorBanner = true
        enableDoubleBlinkRecenter = true
        // Off by default: it moved the zero point and jumped the cursor to the
        // screen center (often the gap between tiles) during normal use.
        enableAutoRecenter = false
        enableRepeatDwell = false
        repeatDwellDelay = 1.0
        mediaPlaybackDelay = 3.0
        speechRate = 1.0
        speechVoiceIdentifier = ""
        headCameraPosition = "left"
        headCameraOffsetYaw = 4.0
        headCameraOffsetPitch = 0.0
        headSensitivityX = 2.0
        headSensitivityY = 2.5
        selectionMode = "none"
        appBorderColor = Color(hex: 0xFF000000)
        appLanguageOverride = ""
        switchControlEnabled = false
        switchControlMode = SwitchControlMode.directPhrase.rawValue
        switchScanInterval = 1.5
        switchKey1 = 30  // Key "1"
        switchKey2 = 31  // Key "2"
        switchKey3 = 32  // Key "3"
        switchKey4 = 33  // Key "4"
        switchOutputPeripheralUUID = nil
        scannerPeripheralUUID = nil
        showDebugCameraPreview = false
        debugCameraRotation = -1.0
        enableTrackingDiagnostics = false
        resetColorsToDefaults()
    }

    /// Builds switch control runtime configuration from current settings.
    func switchControlConfiguration() -> SwitchControlConfiguration {
        SwitchControlConfiguration(
            mode: SwitchControlMode.migrated(from: switchControlMode),
            scanInterval: switchScanInterval,
            phraseSlotCount: symbolCount,
            scanSelectKeyHID: switchKey1,
            scanNextKeyHID: switchKey2,
            phraseKeyHIDs: [switchKey1, switchKey2, switchKey3, switchKey4]
        )
    }

    /// Snapshot of settings for backup export.
    func exportSnapshot() -> [String: AnyCodableValue] {
        var snapshot: [String: AnyCodableValue] = [
            Keys.symbolCount: .int(symbolCount),
            Keys.dwellTime: .double(dwellTime),
            Keys.sensitivity: .int(sensitivity),
            Keys.useGPU: .bool(useGPU),
            Keys.trackingMode: .string(trackingMode),
            Keys.smoothingMode: .string(smoothingMode),
            Keys.headPoseMethod: .string(headPoseMethod),
            Keys.buttonSnapping: .bool(buttonSnapping),
            Keys.buttonSnapDistance: .double(buttonSnapDistance),
            Keys.childFaceSize: .bool(childFaceSize),
            Keys.eyeSelection: .string(eyeSelection),
            Keys.gazeAmplification: .double(gazeAmplification),
            Keys.enableOutOfBoundsHiding: .bool(enableOutOfBoundsHiding),
            Keys.showTrackingErrorBanner: .bool(showTrackingErrorBanner),
            Keys.enableDoubleBlinkRecenter: .bool(enableDoubleBlinkRecenter),
            Keys.enableAutoRecenter: .bool(enableAutoRecenter),
            Keys.enableRepeatDwell: .bool(enableRepeatDwell),
            Keys.repeatDwellDelay: .double(repeatDwellDelay),
            Keys.mediaPlaybackDelay: .double(mediaPlaybackDelay),
            Keys.speechRate: .double(speechRate),
            Keys.speechVoiceIdentifier: .string(speechVoiceIdentifier),
            Keys.headCameraPosition: .string(headCameraPosition),
            Keys.headCameraOffsetYaw: .double(headCameraOffsetYaw),
            Keys.headCameraOffsetPitch: .double(headCameraOffsetPitch),
            Keys.headSensitivityX: .double(headSensitivityX),
            Keys.headSensitivityY: .double(headSensitivityY),
            Keys.selectionMode: .string(selectionMode),
            Keys.appBorderColor: .int(Int(appBorderColor.toHex())),
            Keys.appLanguageOverride: .string(appLanguageOverride),
            Keys.switchControlEnabled: .bool(switchControlEnabled),
            Keys.switchControlMode: .string(switchControlMode),
            Keys.switchScanInterval: .double(switchScanInterval),
            Keys.switchKey1: .int(switchKey1),
            Keys.switchKey2: .int(switchKey2),
            Keys.switchKey3: .int(switchKey3),
            Keys.switchKey4: .int(switchKey4),
            Keys.hasSeenOnboarding: .bool(hasSeenOnboarding),
            Keys.hasSeenPhraseMediaDelayTip: .bool(hasSeenPhraseMediaDelayTip),
        ]
        if let uuid = switchOutputPeripheralUUID {
            snapshot[Keys.switchOutputPeripheralUUID] = .string(uuid)
        }
        if let uuid = scannerPeripheralUUID {
            snapshot[Keys.scannerPeripheralUUID] = .string(uuid)
        }
        for position in 1...4 {
            if let colorValue = defaults.object(forKey: Keys.symbolColor(position)) as? UInt32 {
                snapshot[Keys.symbolColor(position)] = .int(Int(colorValue))
            }
        }
        return snapshot
    }

    /// Restore settings from a backup snapshot.
    func importSnapshot(_ snapshot: [String: AnyCodableValue]) {
        if let v = snapshot[Keys.symbolCount]?.intValue { symbolCount = max(1, min(4, v)) }
        if let v = snapshot[Keys.dwellTime]?.doubleValue { dwellTime = v }
        if let v = snapshot[Keys.sensitivity]?.intValue { sensitivity = v }
        if let v = snapshot[Keys.useGPU]?.boolValue { useGPU = v }
        if let v = snapshot[Keys.trackingMode]?.stringValue { trackingMode = v }
        if let v = snapshot[Keys.smoothingMode]?.stringValue { smoothingMode = v }
        if let v = snapshot[Keys.headPoseMethod]?.stringValue { headPoseMethod = v }
        if let v = snapshot[Keys.buttonSnapping]?.boolValue { buttonSnapping = v }
        // selfCalibratingGaze is never backed up or restored: it is a beta whose
        // switch only shows in developer mode, so staff could not turn it off.
        if let v = snapshot[Keys.childFaceSize]?.boolValue { childFaceSize = v }
        if let v = snapshot[Keys.buttonSnapDistance]?.doubleValue {
            buttonSnapDistance = min(max(v, Self.buttonSnapDistanceRange.lowerBound), Self.buttonSnapDistanceRange.upperBound)
        }
        if let v = snapshot[Keys.eyeSelection]?.stringValue { eyeSelection = v }
        if let v = snapshot[Keys.gazeAmplification]?.doubleValue { gazeAmplification = v }
        if let v = snapshot[Keys.enableOutOfBoundsHiding]?.boolValue { enableOutOfBoundsHiding = v }
        if let v = snapshot[Keys.showTrackingErrorBanner]?.boolValue { showTrackingErrorBanner = v }
        if let v = snapshot[Keys.enableDoubleBlinkRecenter]?.boolValue { enableDoubleBlinkRecenter = v }
        if let v = snapshot[Keys.enableAutoRecenter]?.boolValue { enableAutoRecenter = v }
        if let v = snapshot[Keys.enableRepeatDwell]?.boolValue { enableRepeatDwell = v }
        if let v = snapshot[Keys.repeatDwellDelay]?.doubleValue { repeatDwellDelay = v }
        if let v = snapshot[Keys.mediaPlaybackDelay]?.doubleValue { mediaPlaybackDelay = v }
        if let v = snapshot[Keys.speechRate]?.doubleValue { speechRate = v }
        if let v = snapshot[Keys.speechVoiceIdentifier]?.stringValue { speechVoiceIdentifier = v }
        if let v = snapshot[Keys.headCameraPosition]?.stringValue { headCameraPosition = v }
        if let v = snapshot[Keys.headCameraOffsetYaw]?.doubleValue { headCameraOffsetYaw = v }
        if let v = snapshot[Keys.headCameraOffsetPitch]?.doubleValue { headCameraOffsetPitch = v }
        if let v = snapshot[Keys.headSensitivityX]?.doubleValue { headSensitivityX = v }
        if let v = snapshot[Keys.headSensitivityY]?.doubleValue { headSensitivityY = v }
        if let v = snapshot[Keys.selectionMode]?.stringValue { selectionMode = v }
        if let v = snapshot[Keys.appBorderColor]?.intValue {
            appBorderColor = Color(hex: UInt32(bitPattern: Int32(truncatingIfNeeded: v)))
        }
        if let v = snapshot[Keys.appLanguageOverride]?.stringValue { appLanguageOverride = v }
        if let v = snapshot[Keys.switchControlEnabled]?.boolValue { switchControlEnabled = v }
        if let v = snapshot[Keys.switchControlMode]?.stringValue {
            switchControlMode = SwitchControlMode.migrated(from: v).rawValue
        }
        if let v = snapshot[Keys.switchScanInterval]?.doubleValue { switchScanInterval = v }
        if let v = snapshot[Keys.switchKey1]?.intValue { switchKey1 = v }
        if let v = snapshot[Keys.switchKey2]?.intValue { switchKey2 = v }
        if let v = snapshot[Keys.switchKey3]?.intValue { switchKey3 = v }
        if let v = snapshot[Keys.switchKey4]?.intValue { switchKey4 = v }
        if let v = snapshot[Keys.switchOutputPeripheralUUID]?.stringValue { switchOutputPeripheralUUID = v }
        if let v = snapshot[Keys.scannerPeripheralUUID]?.stringValue { scannerPeripheralUUID = v }
        if let v = snapshot[Keys.hasSeenOnboarding]?.boolValue { hasSeenOnboarding = v }
        if let v = snapshot[Keys.hasSeenPhraseMediaDelayTip]?.boolValue { hasSeenPhraseMediaDelayTip = v }
        for position in 1...4 {
            if let v = snapshot[Keys.symbolColor(position)]?.intValue {
                defaults.set(UInt32(bitPattern: Int32(truncatingIfNeeded: v)), forKey: Keys.symbolColor(position))
            }
        }
        objectWillChange.send()
    }

    /// Returns .dark when appBorderColor is dark (low luminance), .light otherwise.
    /// Use this to keep system text colors readable on top of the border background.
    var preferredColorScheme: ColorScheme {
        let cgColor = UIColor(appBorderColor).cgColor
        let components = cgColor.components ?? [0, 0, 0, 1]
        let r = cgColor.colorSpace?.model == .monochrome ? Double(components[0]) : Double(components[0])
        let g = cgColor.colorSpace?.model == .monochrome ? Double(components[0]) : (components.count > 1 ? Double(components[1]) : 0)
        let b = cgColor.colorSpace?.model == .monochrome ? Double(components[0]) : (components.count > 2 ? Double(components[2]) : 0)
        let luminance = (0.2126 * r) + (0.7152 * g) + (0.0722 * b)
        return luminance > 0.6 ? .light : .dark
    }
}

// MARK: - Color Extensions

extension Color {
    init(hex: UInt32) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        let alpha = Double((hex >> 24) & 0xFF) / 255.0
        
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
    
    func toHex() -> UInt32 {
        let cgColor = UIColor(self).cgColor
        let components = cgColor.components ?? [0, 0, 0, 1]

        let r, g, b, a: Double
        if cgColor.colorSpace?.model == .monochrome {
            // Grayscale: components are [white, alpha]
            let white = Double(components[0])
            r = white; g = white; b = white
            a = components.count > 1 ? Double(components[1]) : 1.0
        } else {
            r = Double(components[0])
            g = components.count > 1 ? Double(components[1]) : 0
            b = components.count > 2 ? Double(components[2]) : 0
            a = components.count > 3 ? Double(components[3]) : 1.0
        }

        return (UInt32(a * 255) << 24) | (UInt32(r * 255) << 16) | (UInt32(g * 255) << 8) | UInt32(b * 255)
    }
}
