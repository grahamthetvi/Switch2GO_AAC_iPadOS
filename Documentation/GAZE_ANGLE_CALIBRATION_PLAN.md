# Plan: self-calibrating, head-movement-tolerant eye gaze

Status (Dec 2026): **engine built and tested in the shared Kotlin module; iOS
wiring done behind a developer-mode beta switch; needs device testing.**

## 1. Decisions (from the team)

| Question | Answer | Effect on the plan |
|---|---|---|
| Which iPads? | iPad 7th gen (oldest) to 11th gen (newest) | Geometry table covers 7th, 8th, 9th (10.2", camera on the short edge) and 10th, 11th (10.9"/11", camera on the long edge). |
| Numbers-only recorder for field data? | Not with students. OK as a hidden demo, like the 10-tap developer mode. | Recorder (Phase 5) lives behind developer mode, for staff testing on themselves only. |
| What replaces the current calibration? | See section 2. | |
| Calibration screen? | **No.** Students do not follow calibration points. Calibration must be dynamic. | The explicit 9/5-point step is replaced by learning from normal use. |

## 2. What we are switching to

**Today:** a 9- or 5-point calibration screen fits a direct mapping from "where
the iris sits in the eye" to "screen pixel" (`GazeCalibration.kt`). It needs the
student to look at each dot, and it only holds for the head position used while
calibrating.

**New (self-calibrating gaze):**

1. **A physical model works with no calibration at all.** The 3D face fit gives
   the head's position (cm) and turn; each eye's rotation is measured *relative
   to the head*; a line of sight is projected onto the screen using the iPad's
   real screen size and camera position. With average-person settings this puts
   the pointer in roughly the right area from the first second.
2. **It learns from the student's own selections.** Every completed gaze dwell
   says "the student was probably looking at this button". The model adjusts 4
   numbers per eye (a scale and an offset for left–right and for up–down). The
   recenter button is a stronger "I am looking at the centre" signal; a
   double-blink recenter is a weak one, because blinks can be accidental.
   Auto-recenter and Reset Calibration in Settings teach it nothing.
3. **Because the head is handled by geometry, what it learns stays valid when
   the student shifts, leans or turns.**

Safeguards against learning the wrong thing (students make mistakes, and the
pointer itself may be off):

- **Prior pull:** the 4 numbers are pulled toward their defaults, so evidence from
  one corner can only shift the offset, not the scales. Scales move only when
  selections come from different parts of the screen.
- **Outlier rejection:** a selection that disagrees by more than about 6° with
  the current model is ignored (the student was probably looking elsewhere).
- **Steady eyes only:** frames where the eyes wander during the dwell are ignored.
- **Weights:** a dwell or a double-blink recenter counts 0.5; the recenter
  button counts 2 and is the only evidence that skips outlier rejection; old
  evidence fades. If a recenter disagrees a lot with the model, the rejection
  limit widens for a while, so a mistaken press can be unlearned.
- **Only real gaze dwells count:** switch presses, scanning and repeat
  activations are never used as evidence.
- **Reset button** in developer mode, and the classic calibration stays
  untouched, so switching back is instant.

**Simulated result** (`GeometricGazeTest.selfCalibrationLearnsFromSelectionsAndSurvivesHeadMovement`):
a synthetic student with realistic eye offsets (4–6°), 10–15 % gain errors and
pixel noise, who never sees a calibration screen, makes 60 dwell selections on a
2×2 grid while moving in their seat, with 10 % mistaken selections. Pointer error,
measured from new head positions: **4.7 cm before, about 1.0 cm after.**

## 3. What is built

### Shared Kotlin (tested on Linux, 26 tests)

| File | What it does |
|---|---|
| `headpose/FaceFitHeadPoseSolver.kt` | 3D fit of MediaPipe's canonical face: rotation, scale, position; maps landmarks into the head's frame. |
| `geometry/GazeGeometry.kt` | Eye rotation relative to the head; distance from the camera; line-of-sight → screen point; and the inverse (what eye rotation would hit a target). |
| `calibration/DynamicGazeCalibration.kt` | The learner: per-eye scale + offset, prior pull, forgetting, outlier rejection, save/load as text. |
| `GazeTracker.kt` | `selfCalibratingGaze` mode, `configureGeometry`, `addCalibrationSample`, `resetSelfCalibration`, `selfCalibrationStatus`, automatic save every 5 accepted samples. |

### iOS (written, **not yet compiled**: needs Xcode)

| File | What it does |
|---|---|
| `Tracking/SelfCalibratingGaze.swift` | iPad 7th–11th gen screen/camera table (fallback by screen resolution), focal length from the camera's field of view, status monitor. |
| `Tracking/GazeTrackingManager.swift` | Hands geometry to the tracker, turns the mode on only when geometry is known, feeds each gaze dwell as a sample, routes recenter to the learner, handles reset. |
| `Camera/CameraManager.swift` | Exposes field of view and zoom; turns Center Stage off while the beta is on. |
| `Tracking/DwellSelectionManager.swift` | Marks which activations were real gaze dwells; frame lookup by button id. |
| `Views/Settings/MainSettingsView.swift` | Developer mode (10 taps): beta switch, child-sized face switch, live status, reset. |

## 4. Next steps

### 4.1 Device checks (before anything else)

0. **Left and right.** With the beta on, look at the right side of the screen:
   the pointer must go right. The camera image is mirrored, and MediaPipe's
   landmarks look the same either way, so the app tells the gaze model
   (`CameraManager.isImageMirrored`). Also check that Center Stage comes back
   after the beta is turned off.

1. **Build in Xcode** and run the unit tests (`SelfCalibratingGazeTests`,
   `DwellSelectionManagerTests`).
2. **10th/11th gen camera side.** Hold the iPad in portrait with the top
   (Touch ID) button at the top: is the front camera on the right or left
   edge? The code assumes right
   (`IPadGazeGeometry.landscapeEdgeCameraIsOnPortraitRight`). If wrong, the
   pointer will be badly off in landscape on those models.
3. **Check the debug log line `Self-cal geometry: focal …`** on each model and
   orientation: the camera position should be the edge where the camera is.
4. **Camera resolution and zoom (all models).** MediaPipe already crops
   around the face before finding the iris, but it can only crop from the
   frame we give it. At today's 480p, a face 50 cm from a 9th–11th gen
   ultra-wide (122°) camera is only about 35 px wide and the iris about 3 px.
   Developer mode now has **Camera Quality** (Standard 480p / High 720p /
   Maximum 1080p) and **Camera Zoom** (1× / 1.5× / 2×), and **Debug Camera
   Preview** shows live numbers with a Copy button: camera fps, frames
   processed, MediaPipe results per second, face found %, MediaPipe time,
   face and iris width in pixels, zoom, Center Stage and heat. A line is also
   written to the Debug Log every 10 s ("Copy All" gives a history).
   For each model, record these numbers at each setting with a person at a
   normal distance, then choose per-model defaults. Targets: iris ≥ 10 px,
   MediaPipe results ≥ 15/s, heat "normal" or "warm" after 20 minutes.

### 4.2 Field testing (staff first, then students)

- Staff try the beta on themselves: use the app normally for 5–10 minutes,
  watch "Typical error" in the developer panel fall, then lean and shift and
  see whether the pointer holds.
- With students: compare against classic on the same day (same tiles, same
  dwell time), noting false selections and recenters needed.

### 4.3 Planned improvements

| Item | Why |
|---|---|
| **Demo recorder** (developer mode only): saves numbers (landmarks, head pose, targets; no images) for staff self-tests, replayable through the Linux test harness. | Tune constants (eyeball depth, filter strength, sample gates) without the iPad each time. Not for use with students. |
| **"Follow the moving picture" learning** in games: a slowly moving, high-contrast or favourite-colour animated target; only moments when the eyes move *with* it count (smooth-pursuit matching). | Students who will not fixate dots often do watch movement (useful for CVI). Gives scale evidence from all over the screen without instructions. |
| Use touch selections by the student as evidence, when the app knows the touch was the student's. | More, and more reliable, evidence. |
| Per-student storage. | Learning is currently per iPad. Shared iPads need profiles. |
| Learn face size automatically. | The child-face switch is a coarse fix for distance. |

## 5. Risks

| Risk | Mitigation |
|---|---|
| Learning reinforces a wrong selection | Prior pull, outlier rejection, low weight for dwells, reset button, forgetting. Pursuit-based evidence later reduces reliance on selections. |
| Iris landmarks are noisy at 480p with a wide camera | Steady-eye filter, medians over the dwell, One Euro smoothing, button snapping; zoom/720p experiment (4.1.4). |
| Camera position or screen size wrong for a model | Table from published sizes; offsets are learned; developer log shows the values; resolution-based fallback. |
| Split View / Stage Manager | Mode switches itself off (falls back to classic) when the app is not full screen. |
| Regressions for current students | Beta is off by default and only reachable in developer mode; classic calibration is untouched. |
