import SwiftUI
import Combine

/// Shared SwiftUI coordinate space for gaze cursor rendering and dwell hit-testing.
enum GazeCoordinateSpace {
    static let name = "gaze"
}

/// Manages dwell-based selection: when the gaze cursor stays on a button
/// long enough, that button is activated.
///
/// Also supports switch-based instant selection and scanning-mode highlighting.
///
/// Usage:
/// 1. Register button frames via `registerButton(id:frame:)`
/// 2. Feed gaze positions via `updateGazePosition(_:)`
/// 3. Observe `hoveredButtonId` and `dwellProgress` for UI
/// 4. Listen to `lastActivation` / `activationToken` for selection events
/// 5. Call `activateHoveredButton()` for instant switch-based selection
///
/// One dwell/switch activation event (token + button id published together).
struct DwellActivation: Equatable {
    let token: UInt64
    let buttonId: String
    /// True only for the first activation of a gaze dwell (not switches,
    /// direct activation or repeats). Self-calibrating gaze uses these as
    /// evidence of where the student was looking.
    var viaGazeDwell: Bool = false
}

/// Manages dwell-based selection for gaze, switch, and scanning input.
class DwellSelectionManager: ObservableObject {
    /// The button currently being hovered over (nil if none)
    @Published var hoveredButtonId: String? {
        didSet { refreshSnapTarget() }
    }

    /// Where to draw the pointer while button snapping is on: the centre of the
    /// hovered button. Nil means draw it at the gaze point. Dwell hit-testing
    /// always uses the real gaze point, so a snapped pointer cannot hold itself
    /// on a button.
    @Published private(set) var snapTarget: CGPoint?

    /// Dwell progress for the hovered button (0.0 to 1.0)
    @Published var dwellProgress: Double = 0

    /// Whether the current hover has already triggered an activation
    @Published var hasActivatedCurrentDwell: Bool = false

    /// Fires when a button is activated by dwell or switch press
    @Published var activatedButtonId: String?

    /// Increments on every activation so observers reliably receive events even when
    /// `activatedButtonId` repeats or LazyVGrid/TabView recycles child views.
    @Published private(set) var activationToken: UInt64 = 0

    /// Atomic activation snapshot so observers never race `activatedButtonId`
    /// being cleared by a subsequent `startDwell` before they handle the event.
    @Published private(set) var lastActivation: DwellActivation?

    /// The button highlighted in scanning mode (nil if not scanning)
    @Published var scanHighlightedButtonId: String?

    /// Whether dwell selection is enabled
    var isEnabled: Bool = true {
        didSet {
            guard oldValue != isEnabled else { return }
            refreshSnapTarget()
        }
    }

    /// Button snapping: a button captures the pointer from up to
    /// `snapDistance` points outside its edge, and the pointer is drawn at
    /// the button's centre (`snapTarget`) while it is hovered.
    var snappingEnabled: Bool = false {
        didSet {
            guard oldValue != snappingEnabled else { return }
            refreshSnapTarget()
        }
    }

    /// How far outside a button's edge it captures the pointer when snapping is on.
    var snapDistance: CGFloat = 60

    /// When set, only these button IDs participate in hit-testing and activation.
    /// Used during fullscreen media playback to ignore phrase tiles behind the overlay.
    private(set) var allowedButtonIds: Set<String>?

    // Registered button frames (id -> frame in GazeCoordinateSpace)
    private var buttonFrames: [String: CGRect] = [:]

    /// Buttons that never use the snap distance (see `registerButton`).
    private var nonSnappingButtonIds: Set<String> = []

    // Ordered list of button IDs (for scanning mode)
    private var orderedButtonIds: [String] = []

    // Dwell timing
    private var dwellStartTime: TimeInterval?
    private var dwellTimer: Timer?
    private var lastUpdateTime: TimeInterval = 0

    // Configuration — generous values to tolerate gaze jitter (especially at screen edges)
    private let dwellUpdateInterval: TimeInterval = 1.0 / 30.0  // 30 FPS UI updates
    private let exitMargin: CGFloat = 35.0   // Pixels of margin before exiting a button (was 20)
    private let hitTestPadding: CGFloat = 16.0 // Extra padding on hit-test frames for gaze noise (was 8)
    /// After a one-shot dwell, shrink the tile so a glance at the screen edge
    /// or the gap between tiles releases hover and a second look can select again.
    private let postActivationBorderInset: CGFloat = 14.0

    // Cooldown after activation to prevent re-triggering
    private var lastActivationTime: TimeInterval = 0
    private let activationCooldown: TimeInterval = 0.5

    // Grace period: when the cursor briefly leaves a button, don't reset
    // the dwell immediately — gaze jitter can cause momentary exits.
    private var exitGraceTimer: Timer?
    private let exitGracePeriod: TimeInterval = 0.25  // 250ms grace (was 150ms) — helps top-left/edge tiles
    /// Tile the user just activated and then left. Padding must not grab it
    /// again until the cursor returns to the tile interior.
    private var releasedAfterActivationButtonId: String?

    // Switch control integration
    private var switchCancellables = Set<AnyCancellable>()

    // Debug: throttle dwell progress logs
    private var lastDwellDebugTime: TimeInterval = 0

    init() {}

    deinit {
        dwellTimer?.invalidate()
        exitGraceTimer?.invalidate()
    }

    // MARK: - Button Registration

    /// Restrict hit-testing to a subset of buttons (nil = all registered buttons).
    func setAllowedButtonIds(_ ids: Set<String>?) {
        allowedButtonIds = ids
        if let hovered = hoveredButtonId, !isButtonAllowed(hovered) {
            cancelDwell()
        }
        refreshSnapTarget()
    }

    /// Register a button's frame for hit-testing.
    /// Call this from a GeometryReader in each button's overlay.
    /// Ignores zero-size frames (layout not yet complete).
    /// - Parameter snaps: Pass false for invisible gaze zones (game and media
    ///   controls). They keep their normal size when button snapping is on, so
    ///   looking near one does not trigger it.
    func registerButton(id: String, frame: CGRect, snaps: Bool = true) {
        guard frame.width > 1 && frame.height > 1 else { return }
        if snaps {
            nonSnappingButtonIds.remove(id)
        } else {
            nonSnappingButtonIds.insert(id)
        }
        let isNew = buttonFrames[id] == nil
        buttonFrames[id] = frame
        if isNew {
            orderedButtonIds.append(id)
        }
        if id == hoveredButtonId {
            refreshSnapTarget()
        }
    }

    /// A registered button's frame in `GazeCoordinateSpace`, if it is on screen.
    func frame(forButton id: String) -> CGRect? {
        buttonFrames[id]
    }

    /// Remove a button's registration (e.g., when view disappears).
    func unregisterButton(id: String) {
        buttonFrames.removeValue(forKey: id)
        nonSnappingButtonIds.remove(id)
        orderedButtonIds.removeAll { $0 == id }
        if hoveredButtonId == id {
            cancelDwell()
        }
        if releasedAfterActivationButtonId == id {
            releasedAfterActivationButtonId = nil
        }
    }

    /// Clear all registered buttons (e.g., when leaving a screen).
    func clearAllButtons() {
        buttonFrames.removeAll()
        nonSnappingButtonIds.removeAll()
        orderedButtonIds.removeAll()
        releasedAfterActivationButtonId = nil
        cancelDwell()
    }

    /// Remove buttons whose IDs start with the given prefix (e.g. "cat_" when opening phrases).
    func unregisterButtons(withPrefix prefix: String) {
        for id in buttonFrames.keys where id.hasPrefix(prefix) {
            unregisterButton(id: id)
        }
    }

    /// Reset in-progress dwell after orientation changes without clearing registered frames.
    /// Frames update in place via each button's GeometryReader as SwiftUI relayouts.
    func cancelDwellForLayoutChange() {
        releasedAfterActivationButtonId = nil
        cancelDwell()
    }

    /// Call when the cursor is hidden (face lost, gaze off-screen, warmup).
    /// Without this the dwell timer kept running while hidden, and looking back
    /// at the same tile fired it on the first frame.
    func cancelDwellForTrackingLoss() {
        guard hoveredButtonId != nil || exitGraceTimer != nil || dwellTimer != nil else { return }
        DebugLog.debug("Dwell: cancelled (cursor hidden)", tag: "Dwell")
        releasedAfterActivationButtonId = nil
        cancelDwell()
    }

    // MARK: - Gaze Position Updates

    /// Update with the current gaze cursor position.
    /// Call this whenever gazePosition changes.
    func updateGazePosition(_ position: CGPoint) {
        guard isEnabled else {
            if hoveredButtonId != nil { cancelDwell() }
            return
        }

        let now = CACurrentMediaTime()
        let hitButtonId = hitTestButtonId(at: position)

        if let hitId = hitButtonId {
            // Cursor is on a button — cancel any pending exit grace timer
            exitGraceTimer?.invalidate()
            exitGraceTimer = nil

            if hitId == hoveredButtonId {
                // Still on the same button — update progress. The 30 Hz timer
                // also advances this, using wall-clock elapsed, so a steady
                // cursor still selects if the camera stream pauses.
                updateDwellProgress(now: now)
            } else {
                // Moved to a different button
                DebugLog.debug("Dwell: entered \(hitId)", tag: "Dwell")
                startDwell(buttonId: hitId, now: now)
            }
        } else if hoveredButtonId != nil {
            // Left the sticky region — grace period before cancelling so brief
            // jitter off all tiles does not reset dwell. After a one-shot
            // activation the grace is short so a glance at the margin releases.
            if exitGraceTimer == nil {
                let releaseAfterActivation = hasActivatedCurrentDwell && !AppSettings.shared.enableRepeatDwell
                let grace = releaseAfterActivation ? 0.08 : exitGracePeriod
                let releasingId = releaseAfterActivation ? hoveredButtonId : nil
                let timer = Timer(timeInterval: grace, repeats: false) { [weak self] _ in
                    guard let self else { return }
                    self.exitGraceTimer = nil
                    if let releasingId {
                        self.releasedAfterActivationButtonId = releasingId
                    }
                    DebugLog.debug("Dwell: cancelled (exited outside margin)", tag: "Dwell")
                    self.cancelDwell()
                }
                RunLoop.main.add(timer, forMode: .common)
                exitGraceTimer = timer
            }
        } else {
            cancelDwell()
        }
    }

    /// Pick the tile under the gaze point.
    /// Unpadded containment wins (so the left tile's padding cannot steal the
    /// right-hand choice). While hovering, stay on that tile until the cursor
    /// leaves its exit margin unless another tile's real frame contains the point.
    private func hitTestButtonId(at position: CGPoint) -> String? {
        let releaseAfterActivation = hasActivatedCurrentDwell && !AppSettings.shared.enableRepeatDwell
        var unpadded: [(id: String, frame: CGRect)] = []
        var padded: [(id: String, frame: CGRect)] = []
        // Just-selected tiles whose interior does not contain the point.
        var heldFrames: [CGRect] = []

        for id in orderedButtonIds {
            guard isButtonAllowed(id), let frame = buttonFrames[id] else { continue }
            // After a one-shot selection, only the tile interior counts, so the
            // 12pt screen margin and the gap between tiles can release hover.
            // The released id stays shrunk after the dwell is cancelled; otherwise
            // the next gaze frame's padding grabs the margin again.
            let holdInterior = id == releasedAfterActivationButtonId
                || (releaseAfterActivation && id == hoveredButtonId)
            let core = holdInterior ? postActivationRetentionFrame(for: frame) : frame
            if core.contains(position) {
                unpadded.append((id, frame))
            } else if holdInterior {
                heldFrames.append(frame)
            } else {
                let padding = effectiveHitTestPadding(for: id)
                if frame.insetBy(dx: -padding, dy: -padding).contains(position) {
                    padded.append((id, frame))
                }
            }
        }

        if let id = nearestButtonId(unpadded, to: position) {
            return id
        }

        if let current = hoveredButtonId,
           isButtonAllowed(current),
           let frame = buttonFrames[current] {
            let retention = releaseAfterActivation
                ? postActivationRetentionFrame(for: frame)
                : frame.insetBy(dx: -effectiveExitMargin(for: current), dy: -effectiveExitMargin(for: current))
            if retention.contains(position) {
                return current
            }
        }

        // With snapping, padding can be wide, so pick the closest edge rather
        // than the closest centre (a big tile's centre can be far away).
        guard let candidate = snappingEnabled
            ? nearestEdgeButtonId(padded, to: position)
            : nearestButtonId(padded, to: position),
              let candidateFrame = buttonFrames[candidate] else { return nil }

        // A point on or beside a just-selected tile still belongs to that tile.
        // If a neighbour's padding took it, the selection would be forgotten and
        // the next frame would start a new dwell on the same tile, speaking it again.
        let candidateDistance = Self.distance(from: position, to: candidateFrame)
        if heldFrames.contains(where: { Self.distance(from: position, to: $0) <= candidateDistance }) {
            return nil
        }
        return candidate
    }

    private func snaps(_ id: String) -> Bool {
        snappingEnabled && !nonSnappingButtonIds.contains(id)
    }

    /// Padding around a button that still counts as a hit.
    private func effectiveHitTestPadding(for id: String) -> CGFloat {
        snaps(id) ? max(hitTestPadding, snapDistance) : hitTestPadding
    }

    /// Margin the pointer can drift outside the hovered button before leaving it.
    /// Never smaller than the snap distance, or a snapped button would be
    /// dropped and grabbed again on alternate frames.
    private func effectiveExitMargin(for id: String) -> CGFloat {
        snaps(id) ? max(exitMargin, snapDistance) : exitMargin
    }

    private func nearestEdgeButtonId(_ hits: [(id: String, frame: CGRect)], to position: CGPoint) -> String? {
        hits.min { a, b in
            Self.distance(from: position, to: a.frame) < Self.distance(from: position, to: b.frame)
        }?.id
    }

    /// Distance from a point to the nearest edge of a rectangle (0 inside it).
    static func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return hypot(dx, dy)
    }

    private func refreshSnapTarget() {
        // Settings are applied from the camera queue; publish on main only.
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.refreshSnapTarget() }
            return
        }
        var target: CGPoint?
        if isEnabled,
           let id = hoveredButtonId, snaps(id), isButtonAllowed(id),
           let frame = buttonFrames[id] {
            target = CGPoint(x: frame.midX, y: frame.midY)
        }
        if target != snapTarget {
            snapTarget = target
        }
    }

    private func postActivationRetentionFrame(for frame: CGRect) -> CGRect {
        let insetX = min(postActivationBorderInset, max(0, frame.width * 0.15))
        let insetY = min(postActivationBorderInset, max(0, frame.height * 0.15))
        return frame.insetBy(dx: insetX, dy: insetY)
    }

    private func nearestButtonId(_ hits: [(id: String, frame: CGRect)], to position: CGPoint) -> String? {
        guard !hits.isEmpty else { return nil }
        return hits.min { a, b in
            hypot(position.x - a.frame.midX, position.y - a.frame.midY)
                < hypot(position.x - b.frame.midX, position.y - b.frame.midY)
        }?.id
    }

    // MARK: - Dwell Logic

    private func startDwell(buttonId: String, now: TimeInterval) {
        hoveredButtonId = buttonId
        dwellStartTime = now
        dwellProgress = 0
        hasActivatedCurrentDwell = false
        activatedButtonId = nil  // Clear previous activation
        releasedAfterActivationButtonId = nil
        startDwellTimer()
    }

    /// Advances dwell from wall-clock time so a cursor that is not moving
    /// still selects. Gaze updates and this timer share the same elapsed clock.
    private func startDwellTimer() {
        dwellTimer?.invalidate()
        let timer = Timer(timeInterval: dwellUpdateInterval, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard self.isEnabled,
                  let currentId = self.hoveredButtonId,
                  self.isButtonAllowed(currentId),
                  self.exitGraceTimer == nil else { return }
            self.updateDwellProgress(now: CACurrentMediaTime())
        }
        RunLoop.main.add(timer, forMode: .common)
        dwellTimer = timer
    }

    private func updateDwellProgress(now: TimeInterval) {
        guard let startTime = dwellStartTime else { return }

        if hasActivatedCurrentDwell && !AppSettings.shared.enableRepeatDwell {
            if dwellProgress != 1.0 {
                dwellProgress = 1.0
            }
            return
        }

        let dwellTime = max(0.05, AppSettings.shared.dwellTime)
        // A repeat faster than the activation cooldown would be swallowed.
        let repeatTime = max(AppSettings.shared.repeatDwellDelay, activationCooldown)
        let elapsed = max(0, now - startTime)
        
        // If we've already activated and repeat is enabled, we use the repeat delay instead
        let targetTime = hasActivatedCurrentDwell ? repeatTime : dwellTime
        let progress = min(elapsed / targetTime, 1.0)
        
        dwellProgress = progress

        // Debug: log progress every 1s while dwelling (helps diagnose jitter vs hit-test issues)
        if now - lastDwellDebugTime >= 1.0 {
            lastDwellDebugTime = now
            DebugLog.debug("Dwell: progress=\(String(format: "%.0f", progress * 100))% on \(hoveredButtonId ?? "?")", tag: "Dwell")
        }

        if progress >= 1.0 {
            if !hasActivatedCurrentDwell {
                // Only mark the dwell finished when the activation actually fired.
                // A cooldown miss used to set the flag and then never retry.
                if activateCurrentButton(now: now) {
                    hasActivatedCurrentDwell = true
                    if AppSettings.shared.enableRepeatDwell {
                        dwellStartTime = now
                        dwellProgress = 0
                    }
                }
            } else if AppSettings.shared.enableRepeatDwell {
                if activateCurrentButton(now: now) {
                    dwellStartTime = now
                    dwellProgress = 0
                }
            }
        }
    }

    @discardableResult
    private func activateCurrentButton(now: TimeInterval = CACurrentMediaTime()) -> Bool {
        guard let buttonId = hoveredButtonId, isButtonAllowed(buttonId) else { return false }
        guard now - lastActivationTime >= activationCooldown else { return false }

        publishActivation(
            buttonId: buttonId,
            hapticStyle: .medium,
            now: now,
            viaGazeDwell: !hasActivatedCurrentDwell
        )
        return true
    }

    /// Record an activation and notify observers (haptic optional).
    private func publishActivation(
        buttonId: String,
        hapticStyle: UIImpactFeedbackGenerator.FeedbackStyle?,
        now: TimeInterval = CACurrentMediaTime(),
        viaGazeDwell: Bool = false
    ) {
        activationToken &+= 1
        let activation = DwellActivation(token: activationToken, buttonId: buttonId, viaGazeDwell: viaGazeDwell)
        DebugLog.debug("Dwell: activated \(buttonId) (token=\(activation.token))", tag: "Dwell")
        // Keep legacy fields for existing observers, then publish the atomic
        // snapshot last so `$lastActivation` subscribers always see a matching id.
        activatedButtonId = buttonId
        lastActivation = activation
        lastActivationTime = now

        if let hapticStyle {
            let generator = UIImpactFeedbackGenerator(style: hapticStyle)
            generator.impactOccurred()
        }
    }

    private func cancelDwell() {
        dwellTimer?.invalidate()
        dwellTimer = nil
        exitGraceTimer?.invalidate()
        exitGraceTimer = nil
        hoveredButtonId = nil
        dwellStartTime = nil
        dwellProgress = 0
        hasActivatedCurrentDwell = false
    }

    // MARK: - Reset

    func reset() {
        releasedAfterActivationButtonId = nil
        cancelDwell()
        activatedButtonId = nil
        lastActivationTime = 0
    }

    // MARK: - Switch Control Integration
    /// Scanning mode: select switch activates the scan-highlighted phrase.
    /// Direct phrase mode: each switch activates a phrase by grid position.
    func bindSwitchControl(_ switchManager: SwitchControlManager) {
        switchCancellables.removeAll()

        // Scanning mode: select switch activates highlighted phrase
        switchManager.selectAction
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.activateFromSwitch(switchManager: switchManager)
            }
            .store(in: &switchCancellables)

        // Scanning mode highlight sync
        switchManager.$scanHighlightedButtonId
            .receive(on: DispatchQueue.main)
            .sink { [weak self] buttonId in
                self?.scanHighlightedButtonId = buttonId
            }
            .store(in: &switchCancellables)

        // Direct mapping mode → activate a specific button by ID
        switchManager.directActivateAction
            .receive(on: DispatchQueue.main)
            .sink { [weak self] buttonId in
                self?.activateButtonById(buttonId)
            }
            .store(in: &switchCancellables)
    }

    /// Unbind from a switch control manager.
    func unbindSwitchControl() {
        switchCancellables.removeAll()
        scanHighlightedButtonId = nil
    }

    /// Instantly activate a button from a switch press.
    private func activateFromSwitch(switchManager: SwitchControlManager) {
        let now = CACurrentMediaTime()
        guard now - lastActivationTime >= activationCooldown else { return }

        guard switchManager.controlMode == .scanning,
              let id = scanHighlightedButtonId,
              isButtonAllowed(id) else { return }

        publishActivation(buttonId: id, hapticStyle: .heavy)
        
        if id == hoveredButtonId {
            hasActivatedCurrentDwell = true
        }
    }

    /// Instantly activate a specific button by ID (for direct mapping mode).
    private func activateButtonById(_ buttonId: String) {
        let now = CACurrentMediaTime()
        guard now - lastActivationTime >= activationCooldown else { return }
        // Only activate if this button is actually registered on screen
        guard buttonFrames[buttonId] != nil, isButtonAllowed(buttonId) else {
            DebugLog.debug("Button \(buttonId) not on screen — ignoring direct activate", tag: "Dwell")
            return
        }

        publishActivation(buttonId: buttonId, hapticStyle: .heavy)
        
        if buttonId == hoveredButtonId {
            hasActivatedCurrentDwell = true
        }
    }

    /// Instantly activate the currently hovered button (for external callers).
    func activateHoveredButton() {
        let now = CACurrentMediaTime()
        guard now - lastActivationTime >= activationCooldown else { return }
        guard let buttonId = hoveredButtonId, isButtonAllowed(buttonId) else { return }

        publishActivation(buttonId: buttonId, hapticStyle: .heavy)
        hasActivatedCurrentDwell = true
    }

    /// Phrase/category tiles in on-screen reading order (top-to-bottom, left-to-right).
    /// Registration order from LazyVGrid is not reliable and can invert Switch 1/2.
    func getOrderedButtonIds() -> [String] {
        let ids: [String]
        if let allowedButtonIds {
            ids = orderedButtonIds.filter { allowedButtonIds.contains($0) }
        } else {
            ids = orderedButtonIds
        }
        return Self.idsInReadingOrder(ids, frames: buttonFrames)
    }

    /// Sorts button IDs by frame position: rows first (minY), then left-to-right (minX).
    /// If any ID is missing a frame, returns `ids` unchanged so the comparator stays a
    /// strict weak ordering (mixing frame-sort with registration-order can trap).
    static func idsInReadingOrder(
        _ ids: [String],
        frames: [String: CGRect],
        rowTolerance: CGFloat = 8
    ) -> [String] {
        guard ids.allSatisfy({ frames[$0] != nil }) else { return ids }
        return ids.sorted { a, b in
            guard let fa = frames[a], let fb = frames[b] else { return false }
            if abs(fa.minY - fb.minY) > rowTolerance {
                return fa.minY < fb.minY
            }
            if fa.minX != fb.minX {
                return fa.minX < fb.minX
            }
            return ids.firstIndex(of: a) ?? 0 < ids.firstIndex(of: b) ?? 0
        }
    }

    private func isButtonAllowed(_ id: String) -> Bool {
        guard let allowedButtonIds else { return true }
        return allowedButtonIds.contains(id)
    }
}

// MARK: - Dwell Selection View Modifier

/// Attach this to any button to make it dwell-selectable.
/// It registers the button's frame and shows dwell progress.
///
/// Uses a one-shot delayed retry on appear to handle lazy containers (e.g. TabView)
/// where the frame may be zero on the initial layout pass.
struct DwellSelectableModifier: ViewModifier {
    let id: String
    @ObservedObject var dwellManager: DwellSelectionManager
    var isActive: Bool = true
    let onActivate: () -> Void

    private var isHovered: Bool { dwellManager.hoveredButtonId == id }
    private var isScanHighlighted: Bool { dwellManager.scanHighlightedButtonId == id }

    func body(content: Content) -> some View {
        content
            .overlay(
                GeometryReader { geo in
                    Color.clear
                        .onAppear {
                            registerIfValid(geo: geo)
                            // One-shot retry for lazy containers where frame is zero on first pass
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                registerIfValid(geo: geo)
                            }
                        }
                        .onChange(of: geo.frame(in: .named(GazeCoordinateSpace.name))) { _, newFrame in
                            guard isActive else { return }
                            dwellManager.registerButton(id: id, frame: newFrame)
                        }
                        .onChange(of: isActive) { _, active in
                            if active {
                                registerIfValid(geo: geo)
                            } else {
                                dwellManager.unregisterButton(id: id)
                            }
                        }
                }
            )
            .overlay(
                ZStack {
                    // Dwell progress ring (gaze-based dwell)
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(
                            Color.blue,
                            lineWidth: isHovered ? 4 : 0
                        )
                        .opacity(isHovered ? dwellManager.dwellProgress : 0)
                        .animation(.easeInOut(duration: 0.1), value: isHovered)

                    // Scanning mode highlight ring
                    if isScanHighlighted {
                        RoundedRectangle(cornerRadius: 16)
                            .strokeBorder(Color.orange, lineWidth: 4)
                            .animation(.easeInOut(duration: 0.2), value: isScanHighlighted)
                    }
                }
            )
            .scaleEffect((isHovered || isScanHighlighted) ? 1.03 : 1.0)
            .animation(.easeInOut(duration: 0.15), value: isHovered || isScanHighlighted)
            .onChange(of: dwellManager.lastActivation) { _, activation in
                guard let activation, activation.buttonId == id else { return }
                onActivate()
            }
            .onDisappear {
                dwellManager.unregisterButton(id: id)
            }
    }

    private func registerIfValid(geo: GeometryProxy) {
        guard isActive else { return }
        let frame = geo.frame(in: .named(GazeCoordinateSpace.name))
        if frame.width > 1 && frame.height > 1 {
            dwellManager.registerButton(id: id, frame: frame)
        }
    }
}

extension View {
    /// Make a view dwell-selectable with the given ID.
    func dwellSelectable(
        id: String,
        manager: DwellSelectionManager,
        isActive: Bool = true,
        onActivate: @escaping () -> Void
    ) -> some View {
        modifier(
            DwellSelectableModifier(
                id: id,
                dwellManager: manager,
                isActive: isActive,
                onActivate: onActivate
            )
        )
    }
}
