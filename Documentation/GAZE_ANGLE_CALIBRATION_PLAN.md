# Plan: head-movement-tolerant eye gaze (angle-space calibration + screen projection)

Status: **plan only, not started.** Phase 0 (below) is done on this branch.

## 1. The problem in one paragraph

Today the calibration learns a direct mapping from "where the iris sits in the eye"
to "screen pixel" (`GazeCalibration.kt`, affine or polynomial, 9 or 5 points).
That mapping is only true for the head position the student had while
calibrating. When they slump, lean or turn (very common for wheelchair users
over a school day), the same screen point now needs a different iris position,
so the pointer drifts and the team recalibrates. Head-pose compensation exists
(`IrisGazeCalculator.applyHeadPoseCompensation`) but is a small, hand-tuned
offset, and the classic head-angle estimate changes with distance (see
`GazeTrackerHeadPoseTest.faceFitYawDoesNotGrowWhenUserMovesCloser`).

## 2. Goal

Calibrate **eye rotation**, not pointer position, and let geometry handle the head:

1. Know where the head is and how it is turned (metres and degrees).
2. Measure each eye's rotation **relative to the head**.
3. Correct each eye's rotation with a small per-student calibration
   (a scale and an offset for left–right and for up–down: 4 numbers per eye).
4. Turn the corrected eye rotation into a 3D line of sight and find where it
   hits the iPad screen.

Because steps 1 and 4 are physics, the calibration from step 3 stays valid when
the student moves. This is the standard approach in published remote gaze
research (for example Funes Mora and Odobez, IJCV 2016, on head-pose-invariant
gaze from a 3D face model).

**Success measure:** after calibrating, moving the head ±10 cm and turning it
±15° should increase pointer error by less than 50 %. Today it is unbounded.

## 3. Phase 0: done on this branch

| Piece | Where | Why it matters here |
|---|---|---|
| 3D face fit (rotation, scale, fit error) | `shared/.../headpose/FaceFitHeadPoseSolver.kt` | Step 1's rotation and scale. Scale gives distance once camera focal length is known. |
| One Euro filter | `shared/.../smoothing/OneEuroFilter2D.kt` | Will smooth head pose and eye angles separately. |
| Button snapping | `DwellSelectionManager.swift` | Hides the residual error that any webcam tracker has. |

## 4. Target pipeline

```
MediaPipe landmarks (478, normalized x/y, relative z)
  │
  ├─ FaceFitHeadPoseSolver ──► R_head, scale, fit error          (have)
  │      + camera focal length ──► distance Z, position X, Y (cm)   (Phase 2)
  │
  ├─ Map eye landmarks into the HEAD's frame                      (Phase 1)
  │      p_head = R_headᵀ · (p − t) / scale
  │      → eye-in-head yaw/pitch per eye, free of head rotation
  │
  ├─ Per-eye calibration: yaw' = a·yaw + b, pitch' = c·pitch + d  (Phase 3)
  │
  ├─ One Euro on head pose and on eye angles (separate filters)
  │
  ├─ Line of sight in camera space: origin = eyeball centre,
  │      direction = R_head · dir(yaw', pitch')
  │
  ├─ Intersect with the screen plane (camera-to-screen geometry)  (Phase 2/4)
  │      → (x, y) in cm on the glass → points → pixels
  │
  └─ Average both eyes (or use the selected eye) → existing Swift path:
         out-of-bounds hiding, dwell, snapping
```

## 5. Phases

Each phase ends with tests that run on Linux through the JVM test harness
(the same synthetic-face approach as `FaceFitHeadPoseSolverTest`), so most of
the maths can be checked without an iPad.

### Phase 1: eye rotation in the head's frame (shared Kotlin)

- New `shared/.../geometry/HeadFrame.kt`: transform landmarks with the fitted
  rotation/scale/translation into canonical-face coordinates.
- New `shared/.../geometry/EyeRotationEstimator.kt`:
  - eyeball centre per eye = midpoint of the canonical eye corners, pushed
    back along −z by an anatomical constant (about 1.1–1.3 cm behind the
    corner line; tune in Phase 5);
  - eye yaw/pitch = direction from eyeball centre to the iris centre
    (landmarks 468 / 473) in head coordinates.
- Extend `SyntheticFace` in tests to rotate the eyes (move iris points on a
  sphere) so the tests know the true eye angles.
- **Tests:** recover eye angles within 1° on clean data and within 3° with
  noise, under head turns up to ±30°. Head turns alone must not change the
  estimated eye-in-head angles.

### Phase 2: camera and screen geometry (iOS + shared)

- **Camera focal length.** Read it per session: enable
  `AVCaptureConnection.isCameraIntrinsicMatrixDeliveryEnabled` where
  supported and read `kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix`;
  fall back to `activeFormat.videoFieldOfView`
  (f = (width / 2) / tan(FOV / 2)). Pass it into the shared tracker.
- **Turn off Center Stage** on iPads that have it
  (`AVCaptureDevice.centerStageControlMode = .app`,
  `AVCaptureDevice.isCenterStageEnabled = false`). Center Stage crops and
  zooms on its own, which silently changes the focal length. The app does not
  do this today, so this may also help current tracking.
- **Distance from the camera:** Z ≈ f / scale (scale is pixels per canonical
  cm). Position X, Y from the face centre's offset from the image centre.
- **Face size:** the canonical face is an adult face. Children's faces are
  smaller, so distance will read too far. Add one per-student "face scale"
  number, fitted during calibration (Phase 3).
- **Screen geometry table** `IPadScreenGeometry.swift`: for each supported
  iPad model identifier, the screen's physical width and height and the
  front camera's position relative to the screen (mm). The app only tracks
  in landscape-right (camera on the left), so store that layout. Unknown
  models fall back to estimating the camera offset during calibration.
- **Tests:** synthetic faces at known distances → distance within 5 %.

### Phase 3: angle-space calibration solver (shared Kotlin)

- New `shared/.../calibration/AngleSpaceCalibration.kt`.
- For every calibration sample, compute the **true** line of sight from the
  eyeball centre (camera space) to the known 3D position of the target on the
  screen, express it in head coordinates, and pair it with the measured eye
  angles.
- Solve by least squares, per eye: yaw scale + offset, pitch scale + offset.
  Optional joint parameters: face scale (1) and camera-to-screen offset (2,
  only for unknown iPad models). 9 points × 2 eyes × 2 axes = 36 equations
  for at most 11 unknowns.
- Reuse the robust per-point averaging already in `GazeCalibration`
  (`computeRobustAverage`, IQR outlier removal).
- Accept samples only when the face fit error is low, both eyes are open and
  the head is steady (head-pose speed below a threshold).
- Report quality in **degrees and centimetres** at the student's distance,
  not only pixels.
- **Persistence:** new serializable `AngleCalibrationData` (version, iPad
  model, orientation, per-eye parameters, face scale, screen offsets),
  stored as JSON through `Storage.saveString`. Keep the existing affine /
  polynomial data untouched so switching back is instant.
- **Tests (the key ones):**
  1. Calibrate synthetic data at one head pose, then evaluate at shifted
     poses: error stays within the success measure above.
  2. One-eye students (`EyeSelection.LEFT_EYE_ONLY` / `RIGHT_EYE_ONLY`) calibrate
     and track with that eye alone.
  3. A deviating eye (strabismus: constant angle offset on one eye) is
     absorbed by that eye's offset terms.

### Phase 4: projection and app integration

- New `TrackingMethod.GEOMETRIC_3D` in the shared module. `GazeTracker`
  returns the screen point directly in this mode (skipping `GazeCalibration`),
  plus head pose in real degrees and per-eye angles. Note: Kotlin default
  arguments are not visible from Swift, so new `GazeResult` fields need the
  Swift call that rebuilds a `GazeResult` in `GazeTrackingManager.handleGazeResult`
  updated at the same time.
- Swift (`GazeTrackingManager`):
  - **Recenter / double-blink:** in this mode, refresh only the per-eye offset
    terms from a single look at the centre (a one-point update), instead of
    shifting the whole pointer.
  - Gaze amplification: apply around the screen centre after projection, or
    hide it in this mode (it fights the geometry).
  - Out-of-bounds: use the distance outside the screen in cm, which is more
    meaningful than the current normalized 1.2 threshold.
- Settings: "Head-movement tolerant calibration (beta)" under Advanced Eye
  Tracking, off by default; calibration screen runs the new solver when on.
- Calibration screen: same 9/5 targets; add a gentle prompt to keep the head
  still; reject and repeat points with poor samples rather than failing the
  whole calibration.

### Phase 5: tuning with real data

- Debug-only "calibration recorder": saves **numbers only** (landmarks, head
  pose, target positions; never camera images) to a file the team can export,
  with clear opt-in. Check against the Privacy Policy before use with students.
- Replay recordings through the Linux harness to tune the eyeball-depth
  constant, filter strengths and sample gates without needing the iPad each time.
- Field protocol per student: calibrate; measure accuracy at the calibration
  posture; shift posture (lean, turn, sit back); measure again. Compare with
  the current method on the same day.

## 6. Risks and how each is handled

| Risk | Mitigation |
|---|---|
| MediaPipe z is relative and noisy | The face fit uses 26 rigid points, which averages noise. Distance comes from scale (x/y), not z. |
| Iris landmarks are only accurate to 1–2 pixels, so angles are noisy | One Euro on angles; button snapping; larger targets. A learned gaze model is a possible later phase (check dataset licences: many are non-commercial). |
| Different iPads have different cameras and FOVs | Read focal length per session; screen geometry table; calibrate unknown offsets. |
| Center Stage changes the image on its own | Turn it off while tracking (Phase 2). |
| Children's faces are smaller than the canonical face | Per-student face-scale parameter (Phase 3). |
| Regressions for current students | New mode is opt-in; old calibration data is kept; quick switch back. |

## 7. Decisions needed from you

1. **Which iPad models** are on the caseload? This sets the size of the screen
   geometry table and whether landscape-edge cameras (newer iPads) must be
   supported, not just the left-side camera.
2. **Recorder for tuning:** OK to build a numbers-only, opt-in recorder for
   field testing? Who must approve its use with students?
3. **Beta toggle vs replace:** keep the current calibration permanently as a
   fallback (recommended), or retire it once the new one is proven?
4. **Calibration length:** keep 9 points, or offer 5 as the default for
   students with limited stamina?

## 8. Rough effort

| Phase | Effort |
|---|---|
| 1. Eye rotation in head frame | 2–3 days |
| 2. Camera and screen geometry | 2–4 days (depends on the model list) |
| 3. Calibration solver + persistence | 3–4 days |
| 4. Projection + app integration + UI | 3–5 days |
| 5. Tuning with real data | Ongoing; first round 1 week of field sessions |
