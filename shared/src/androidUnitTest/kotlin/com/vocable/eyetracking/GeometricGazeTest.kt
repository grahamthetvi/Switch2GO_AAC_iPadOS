package com.vocable.eyetracking

import com.vocable.eyetracking.calibration.DynamicGazeCalibration
import com.vocable.eyetracking.geometry.EyeAngles
import com.vocable.eyetracking.geometry.GazeGeometry
import com.vocable.eyetracking.geometry.ScreenGeometry
import com.vocable.eyetracking.headpose.CanonicalFaceModel
import com.vocable.eyetracking.headpose.FaceFitHeadPoseSolver
import com.vocable.eyetracking.models.CalibrationData
import com.vocable.eyetracking.models.LandmarkPoint
import com.vocable.eyetracking.models.SmoothingMode
import com.vocable.platform.FaceLandmarkDetector
import com.vocable.platform.FaceLandmarkResult
import com.vocable.platform.Storage
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin
import kotlin.math.sqrt

class GeometricGazeTest {
    private val solver = FaceFitHeadPoseSolver()

    @Test
    fun eyeAnglesAreMeasuredRelativeToTheHead() {
        val geometry = Scene.geometry()
        for (headYaw in listOf(-20.0, 0.0, 15.0)) for (headPitch in listOf(-10.0, 0.0, 12.0)) {
            val eyes = arrayOf(EyeAngles(8.0, -5.0), EyeAngles(6.0, -4.0))
            val landmarks = Scene.render(Scene.Pose(yaw = headYaw, pitch = headPitch), eyes)
            val pose = solver.solve(landmarks, Scene.W, Scene.H)!!
            val frame = geometry.measure(pose, landmarks, Scene.W, Scene.H, solver, 0L)!!
            for (eye in 0..1) {
                assertEquals("yaw head=$headYaw/$headPitch", eyes[eye].yaw, frame.eyeAngles[eye]!!.yaw, 0.3)
                assertEquals("pitch head=$headYaw/$headPitch", eyes[eye].pitch, frame.eyeAngles[eye]!!.pitch, 0.3)
            }
        }
    }

    @Test
    fun distanceFromCameraIsMeasured() {
        val geometry = Scene.geometry()
        for (distance in listOf(35.0, 50.0, 70.0)) {
            val landmarks = Scene.render(Scene.Pose(z = distance), Scene.straightAhead())
            val pose = solver.solve(landmarks, Scene.W, Scene.H)!!
            val frame = geometry.measure(pose, landmarks, Scene.W, Scene.H, solver, 0L)!!
            assertEquals(distance, frame.distanceCm, distance * 0.01)
        }
    }

    @Test
    fun aPerfectEyeLandsOnTheTargetFromAnyHeadPosition() {
        val geometry = Scene.geometry()
        val rng = java.util.Random(11)
        repeat(30) {
            val pose = Scene.randomPose(rng)
            val target = floatArrayOf(rng.nextFloat() * Scene.SCREEN.widthPoints, rng.nextFloat() * Scene.SCREEN.heightPoints)
            val landmarks = Scene.render(pose, Scene.lookAt(pose, target))
            val fit = solver.solve(landmarks, Scene.W, Scene.H)!!
            val frame = geometry.measure(fit, landmarks, Scene.W, Scene.H, solver, 0L)!!
            for (eye in 0..1) {
                val p = geometry.project(frame, eye, frame.eyeAngles[eye]!!)!!
                val errorCm = Scene.distanceCm(p, target)
                assertTrue("eye $eye error ${errorCm}cm at $pose", errorCm < 0.3)
            }
        }
    }

    /**
     * The student looks at the right half of the screen, with the camera image
     * mirrored as in the app and landmark 33 on the image's left as MediaPipe
     * always puts it. The pointer must land on the right, not be flipped.
     */
    @Test
    fun lookingRightMovesThePointerRightInAMirroredImage() {
        val pose = Scene.Pose(x = 3.0)
        val right = floatArrayOf(1000f, 400f)
        val landmarks = Scene.render(pose, Scene.lookAt(pose, right))
        assertTrue("33 must be left of 263, as in MediaPipe output", landmarks[33].x < landmarks[263].x)

        val geometry = Scene.geometry()
        val frame = geometry.measure(solver.solve(landmarks, Scene.W, Scene.H)!!, landmarks, Scene.W, Scene.H, solver, 0L)!!
        for (eye in 0..1) {
            val p = geometry.project(frame, eye, frame.eyeAngles[eye]!!)!!
            assertEquals(right[0], p[0], 20f)
            assertEquals(right[1], p[1], 20f)
        }
    }

    @Test
    fun anUnmirroredCameraAlsoLandsOnTheTarget() {
        val geometry = Scene.geometry(mirrored = false)
        val rng = java.util.Random(12)
        repeat(10) {
            val pose = Scene.randomPose(rng)
            val target = floatArrayOf(rng.nextFloat() * Scene.SCREEN.widthPoints, rng.nextFloat() * Scene.SCREEN.heightPoints)
            val landmarks = Scene.render(pose, Scene.lookAt(pose, target, mirrored = false), mirrored = false)
            assertTrue(landmarks[33].x < landmarks[263].x)
            val frame = geometry.measure(solver.solve(landmarks, Scene.W, Scene.H)!!, landmarks, Scene.W, Scene.H, solver, 0L)!!
            for (eye in 0..1) {
                val p = geometry.project(frame, eye, frame.eyeAngles[eye]!!)!!
                assertTrue(Scene.distanceCm(p, target) < 0.3)
            }
        }
    }

    /** Settings pauses tracking, so a reset must not depend on another frame arriving. */
    @Test
    fun resetClearsTheSavedCalibrationWithoutAnotherFrame() {
        val storage = MemoryStorage()
        val tracker = GazeTracker(SceneDetector(), 1180, 820, storage)
        tracker.saveSelfCalibration()
        assertTrue(storage.strings[GazeTracker.SELF_CALIBRATION_KEY]!!.isNotEmpty())
        tracker.resetSelfCalibration()
        assertEquals("", storage.strings[GazeTracker.SELF_CALIBRATION_KEY])
    }

    /** A 0.5 s dwell on a slow iPad gives only a few frames; the reason shown must be the real one. */
    @Test
    fun shortDwellsTeachAndTooFewFramesAreReportedAsSuch() {
        val detector = SceneDetector()
        val tracker = GazeTracker(detector, 1180, 820, MemoryStorage())
        tracker.selfCalibratingGaze = true
        tracker.configureGeometry(Scene.FOCAL_PX.toFloat(), Scene.SCREEN, imageMirrored = true)
        val pose = Scene.Pose()
        val tile = floatArrayOf(295f, 205f)
        fun select(frames: Int) {
            detector.landmarks = Scene.render(pose, Scene.lookAt(pose, tile))
            val start = detector.time + 33
            repeat(frames) { runBlocking { tracker.processFrame() } }
            tracker.addCalibrationSample(tile[0], tile[1], start, detector.time, weight = 0.5f)
            runBlocking { tracker.processFrame() }
        }
        select(frames = 2)
        assertEquals(0, tracker.selfCalibrationStatus.acceptedSamples)
        assertTrue(tracker.selfCalibrationStatus.lastSampleResult.contains("too few camera frames"))
        select(frames = 3)
        assertEquals(1, tracker.selfCalibrationStatus.acceptedSamples)
    }

    @Test
    fun anglesTowardIsTheInverseOfProject() {
        val geometry = Scene.geometry()
        val pose = Scene.Pose(x = 4.0, y = -3.0, z = 48.0, yaw = 10.0, pitch = -6.0)
        val landmarks = Scene.render(pose, Scene.straightAhead())
        val frame = geometry.measure(solver.solve(landmarks, Scene.W, Scene.H)!!, landmarks, Scene.W, Scene.H, solver, 0L)!!
        val target = floatArrayOf(300f, 600f)
        val angles = geometry.anglesToward(frame, 1, target[0], target[1])!!
        val back = geometry.project(frame, 1, angles)!!
        assertEquals(target[0], back[0], 0.5f)
        assertEquals(target[1], back[1], 0.5f)
    }

    @Test
    fun priorKeepsGainsAtOneWhenAllEvidenceIsFromOnePlace() {
        val cal = DynamicGazeCalibration()
        repeat(20) {
            cal.addSample(
                arrayOf(EyeAngles(10.0, -5.0), EyeAngles(9.0, -5.0)),
                arrayOf(EyeAngles(14.0, -3.0), EyeAngles(13.0, -3.0)),
                weight = 0.5
            )
        }
        assertEquals(1.0, cal.gains(0)[0], 0.05)
        assertEquals(1.0, cal.gains(0)[1], 0.05)
        // The single location is still fixed, by the bias.
        assertEquals(14.0, cal.correct(0, EyeAngles(10.0, -5.0)).yaw, 0.5)
        assertEquals(-3.0, cal.correct(0, EyeAngles(10.0, -5.0)).pitch, 0.5)
    }

    @Test
    fun wildSamplesAreRejectedOnceTheModelHasEvidence() {
        val cal = DynamicGazeCalibration()
        repeat(10) { i ->
            val m = (i - 5) * 3.0
            cal.addSample(arrayOf(EyeAngles(m, 0.0), null), arrayOf(EyeAngles(m + 2, 0.0), null), 1.0)
        }
        val before = cal.biases(0)[0]
        assertFalse(cal.addSample(arrayOf(EyeAngles(0.0, 0.0), null), arrayOf(EyeAngles(25.0, 10.0), null), 1.0))
        assertEquals(before, cal.biases(0)[0], 1e-9)
        assertTrue(cal.rejectedCount >= 1)
        // A deliberate action can still force it.
        assertTrue(cal.addSample(arrayOf(EyeAngles(0.0, 0.0), null), arrayOf(EyeAngles(25.0, 10.0), null), 1.0, force = true))
    }

    /**
     * The recenter button may be pressed while the student looks elsewhere. The
     * forced samples pull the model off, so the rejection threshold has to widen
     * with them, or every correct selection afterwards would be refused for good.
     */
    @Test
    fun modelRecoversAfterMistakenRecenters() {
        val cal = DynamicGazeCalibration()
        fun dwell(i: Int): Boolean {
            val m = EyeAngles(((i * 7) % 5 - 2) * 6.0, ((i * 3) % 3 - 1) * 5.0)
            val t = EyeAngles(m.yaw + 2, m.pitch)
            return cal.addSample(arrayOf(m, m), arrayOf(t, t), 0.5)
        }
        repeat(10) { dwell(it) }
        val centre = EyeAngles(0.0, 0.0)
        val wrong = EyeAngles(20.0, 0.0)
        repeat(2) { cal.addSample(arrayOf(centre, centre), arrayOf(wrong, wrong), 2.0, force = true) }
        val pulledTo = cal.biases(0)[0]
        assertTrue("the mistake must have moved the model", pulledTo > 8.0)

        val accepted = (0 until 40).count { dwell(it) }
        assertEquals(40, accepted)
        assertTrue("bias should return toward 2°, was ${cal.biases(0)[0]}", cal.biases(0)[0] < 5.0)
    }

    @Test
    fun calibrationSurvivesSaveAndLoad() {
        val cal = DynamicGazeCalibration()
        cal.addSample(arrayOf(EyeAngles(5.0, 1.0), EyeAngles(4.0, 1.0)), arrayOf(EyeAngles(8.0, 2.0), EyeAngles(7.0, 3.0)), 1.0)
        val copy = DynamicGazeCalibration()
        assertTrue(copy.deserialize(cal.serialize()))
        assertEquals(cal.serialize(), copy.serialize())
        assertFalse(DynamicGazeCalibration().deserialize("garbage"))
    }

    /**
     * The whole loop, through GazeTracker: a student whose eyes are 15 % off in
     * gain and 4–6° off in bias, who never does a calibration screen. They make
     * dwell selections on a 2×2 grid while shifting in their seat; 10 % of the
     * "selections" are mistakes (looking elsewhere). Afterwards the pointer must
     * be much closer to where they look, including from new head positions.
     */
    @Test
    fun selfCalibrationLearnsFromSelectionsAndSurvivesHeadMovement() {
        val rng = java.util.Random(5)
        val student = Scene.Student(gainYaw = 0.85, gainPitch = 0.9, biasYaw = doubleArrayOf(5.0, 4.0), biasPitch = doubleArrayOf(2.0, 3.0))
        val detector = SceneDetector()
        val storage = MemoryStorage()
        val tracker = GazeTracker(detector, Scene.SCREEN.widthPoints.toInt(), Scene.SCREEN.heightPoints.toInt(), storage)
        tracker.smoothingMode = SmoothingMode.SIMPLE_LERP
        tracker.setLerpFactor(1f) // no smoothing: measure the model itself
        tracker.selfCalibratingGaze = true
        tracker.configureGeometry(Scene.FOCAL_PX.toFloat(), Scene.SCREEN, imageMirrored = true)

        val before = meanErrorCm(tracker, detector, student, java.util.Random(99))
        assertTrue("uncalibrated error should be large: $before", before > 3.0)

        val tiles = listOf(
            floatArrayOf(295f, 205f), floatArrayOf(885f, 205f),
            floatArrayOf(295f, 615f), floatArrayOf(885f, 615f)
        )
        repeat(60) { i ->
            val pose = Scene.randomPose(rng)
            val tile = tiles[rng.nextInt(tiles.size)]
            val mistake = rng.nextDouble() < 0.1
            val lookedAt = if (mistake) floatArrayOf(rng.nextFloat() * 1180f, rng.nextFloat() * 820f) else tile
            val start = detector.time + 33
            repeat(12) {
                detector.landmarks = Scene.render(pose, student.eyesFor(pose, lookedAt), rng, irisNoise = 0.0015)
                runBlocking { tracker.processFrame() }
            }
            tracker.addCalibrationSample(tile[0], tile[1], start, detector.time, weight = 0.5f)
            runBlocking { tracker.processFrame() } // applies the sample
        }

        val status = tracker.selfCalibrationStatus
        assertTrue("accepted ${status.acceptedSamples}", status.acceptedSamples >= 35)

        val after = meanErrorCm(tracker, detector, student, java.util.Random(99))
        println("self-calibration: before=${"%.2f".format(before)} cm, after=${"%.2f".format(after)} cm, $status")
        assertTrue("after=$after before=$before", after < before * 0.35)
        assertTrue("after=$after", after < 1.5)

        // Saved automatically, and restored into a fresh tracker.
        val restored = GazeTracker(detector, 1180, 820, storage)
        restored.smoothingMode = SmoothingMode.SIMPLE_LERP
        restored.setLerpFactor(1f)
        restored.selfCalibratingGaze = true
        restored.configureGeometry(Scene.FOCAL_PX.toFloat(), Scene.SCREEN, imageMirrored = true)
        restored.loadSelfCalibration()
        val restoredError = meanErrorCm(restored, detector, student, java.util.Random(99))
        assertTrue("restored=$restoredError", restoredError < 2.0)
    }

    /** Mean pointer error over a 3×3 grid of targets, each from a new head position. */
    private fun meanErrorCm(tracker: GazeTracker, detector: SceneDetector, student: Scene.Student, rng: java.util.Random): Double {
        var total = 0.0
        var n = 0
        for (gy in listOf(0.15f, 0.5f, 0.85f)) for (gx in listOf(0.15f, 0.5f, 0.85f)) {
            val target = floatArrayOf(gx * 1180f, gy * 820f)
            val pose = Scene.randomPose(rng)
            detector.landmarks = Scene.render(pose, student.eyesFor(pose, target))
            val result = runBlocking { tracker.processFrame() } ?: continue
            val p = tracker.gazeToScreen(result)
            total += Scene.distanceCm(floatArrayOf(p.first.toFloat(), p.second.toFloat()), target)
            n++
        }
        assertTrue("no gaze results", n > 0)
        return total / n
    }

    private class SceneDetector : FaceLandmarkDetector {
        var landmarks: List<LandmarkPoint> = emptyList()
        var time = 10_000L
        override fun initialize(useGpu: Boolean) = true
        override suspend fun detectLandmarks(): FaceLandmarkResult {
            time += 33
            return FaceLandmarkResult(landmarks, Scene.W.toInt(), Scene.H.toInt(), time)
        }
        override fun isReady() = true
        override fun isUsingGpu() = false
        override fun close() {}
    }

    private class MemoryStorage : Storage {
        val strings = HashMap<String, String>()
        override fun saveCalibrationData(data: CalibrationData, mode: String) = false
        override fun loadCalibrationData(mode: String): CalibrationData? = null
        override fun deleteCalibrationData(mode: String) = false
        override fun saveString(key: String, value: String) { strings[key] = value }
        override fun loadString(key: String, defaultValue: String) = strings[key] ?: defaultValue
        override fun saveFloat(key: String, value: Float) {}
        override fun loadFloat(key: String, defaultValue: Float) = defaultValue
        override fun saveBoolean(key: String, value: Boolean) {}
        override fun loadBoolean(key: String, defaultValue: Boolean) = defaultValue
        override fun saveInt(key: String, value: Int) {}
        override fun loadInt(key: String, defaultValue: Int) = defaultValue
    }
}

/**
 * A synthetic student in front of a 10th/11th-generation-sized iPad in
 * landscape (camera centred above the screen), seen by a 480×360 camera
 * whose image is mirrored like the app's.
 *
 * MediaPipe numbers landmarks by how the face looks in the picture, so landmark
 * 33 is on the image's left whether or not the picture is mirrored. In a
 * mirrored picture 33 is therefore the student's own LEFT eye. The head frame
 * follows the landmark numbers, so in a mirrored picture its x axis points to
 * the student's right.
 */
internal object Scene {
    const val W = 480f
    const val H = 360f
    const val FOCAL_PX = 400.0
    val SCREEN = ScreenGeometry(
        widthPoints = 1180f, heightPoints = 820f,
        widthCm = 22.71f, heightCm = 15.78f,
        cameraXCm = 11.355f, cameraYCm = -0.55f
    )

    fun geometry(mirrored: Boolean = true) = GazeGeometry(FOCAL_PX.toFloat(), SCREEN, imageMirrored = mirrored)

    /** Head position in screen space S (cm) and turn in degrees (yaw > 0 = toward the user's right). */
    data class Pose(
        val x: Double = 0.0, val y: Double = -8.0, val z: Double = 50.0,
        val yaw: Double = 0.0, val pitch: Double = 0.0, val roll: Double = 0.0
    )

    fun randomPose(rng: java.util.Random) = Pose(
        x = rng.nextGaussian() * 5.0,
        y = -8.0 + rng.nextGaussian() * 4.0,
        z = 45.0 + rng.nextDouble() * 15.0,
        yaw = rng.nextGaussian() * 8.0,
        pitch = rng.nextGaussian() * 6.0,
        roll = rng.nextGaussian() * 4.0
    )

    fun straightAhead() = arrayOf(EyeAngles(0.0, 0.0), EyeAngles(0.0, 0.0))

    /** A student's eyes: what the iris shows = gain × true direction + bias (head frame). */
    class Student(val gainYaw: Double, val gainPitch: Double, val biasYaw: DoubleArray, val biasPitch: DoubleArray) {
        fun eyesFor(pose: Pose, target: FloatArray): Array<EyeAngles> {
            val truth = lookAt(pose, target)
            return Array(2) { e ->
                EyeAngles(truth[e].yaw * gainYaw + biasYaw[e], truth[e].pitch * gainPitch + biasPitch[e])
            }
        }
    }

    /** Head frame → S. Facing the screen is a half-turn about y; mirroring then swaps the head's sides. */
    fun rotation(pose: Pose, mirrored: Boolean = true): DoubleArray {
        val y = Math.toRadians(-pose.yaw)
        val p = Math.toRadians(-pose.pitch)
        val r = Math.toRadians(pose.roll)
        val ry = arrayOf(doubleArrayOf(cos(y), 0.0, sin(y)), doubleArrayOf(0.0, 1.0, 0.0), doubleArrayOf(-sin(y), 0.0, cos(y)))
        val rx = arrayOf(doubleArrayOf(1.0, 0.0, 0.0), doubleArrayOf(0.0, cos(p), -sin(p)), doubleArrayOf(0.0, sin(p), cos(p)))
        val rz = arrayOf(doubleArrayOf(cos(r), -sin(r), 0.0), doubleArrayOf(sin(r), cos(r), 0.0), doubleArrayOf(0.0, 0.0, 1.0))
        val face = arrayOf(doubleArrayOf(-1.0, 0.0, 0.0), doubleArrayOf(0.0, 1.0, 0.0), doubleArrayOf(0.0, 0.0, -1.0))
        val side = if (mirrored) -1.0 else 1.0
        val sides = arrayOf(doubleArrayOf(side, 0.0, 0.0), doubleArrayOf(0.0, 1.0, 0.0), doubleArrayOf(0.0, 0.0, 1.0))
        val m = mul(mul(face, mul(mul(ry, rx), rz)), sides)
        return DoubleArray(9) { m[it / 3][it % 3] }
    }

    private fun toS(pose: Pose, r: DoubleArray, a: DoubleArray) = doubleArrayOf(
        pose.x + r[0] * a[0] + r[1] * a[1] + r[2] * a[2],
        pose.y + r[3] * a[0] + r[4] * a[1] + r[5] * a[2],
        pose.z + r[6] * a[0] + r[7] * a[1] + r[8] * a[2]
    )

    /** True eye rotations (head frame) that look exactly at the target. */
    fun lookAt(pose: Pose, target: FloatArray, mirrored: Boolean = true): Array<EyeAngles> {
        val r = rotation(pose, mirrored)
        val tx = target[0] / SCREEN.widthPoints * SCREEN.widthCm - SCREEN.cameraXCm
        val ty = SCREEN.cameraYCm - target[1] / SCREEN.heightPoints * SCREEN.heightCm
        return Array(2) { eye ->
            val e = toS(pose, r, GazeGeometry.EYEBALL_CENTER_HEAD[eye])
            val v = doubleArrayOf(tx - e[0], ty - e[1], -e[2])
            val n = sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
            val h = doubleArrayOf(
                (r[0] * v[0] + r[3] * v[1] + r[6] * v[2]) / n,
                (r[1] * v[0] + r[4] * v[1] + r[7] * v[2]) / n,
                (r[2] * v[0] + r[5] * v[1] + r[8] * v[2]) / n
            )
            GazeGeometry.angles(h)
        }
    }

    /** MediaPipe-style landmarks (weak perspective). */
    fun render(
        pose: Pose,
        eyes: Array<EyeAngles>,
        rng: java.util.Random? = null,
        irisNoise: Double = 0.0,
        mirrored: Boolean = true
    ): List<LandmarkPoint> {
        val r = rotation(pose, mirrored)
        // Mirrored: the user's right is on the image's right. Unmirrored: on its left.
        val imageSide = if (mirrored) 1.0 else -1.0
        val pxPerCm = FOCAL_PX / pose.z
        val points = MutableList(478) { LandmarkPoint(0.5f, 0.5f, 0f) }
        fun place(index: Int, a: DoubleArray, noise: Double = 0.0) {
            val s = toS(pose, r, a)
            val nx = if (rng != null && noise > 0) rng.nextGaussian() * noise else 0.0
            val ny = if (rng != null && noise > 0) rng.nextGaussian() * noise else 0.0
            points[index] = LandmarkPoint(
                ((W / 2 + imageSide * s[0] * pxPerCm) / W + nx).toFloat(),
                ((H / 2 - s[1] * pxPerCm) / H + ny).toFloat(),
                ((s[2] - pose.z) * pxPerCm / W).toFloat()
            )
        }
        for (i in 0 until CanonicalFaceModel.count) {
            place(CanonicalFaceModel.indices[i], doubleArrayOf(
                CanonicalFaceModel.x[i].toDouble(), CanonicalFaceModel.y[i].toDouble(), CanonicalFaceModel.z[i].toDouble()
            ), noise = irisNoise / 3)
        }
        // Eyelids open (blink detection needs them) — fixed points around each eye.
        place(159, doubleArrayOf(-3.177186, 2.964136 + 0.25, 3.876973))
        place(145, doubleArrayOf(-3.177186, 2.294265 - 0.25, 3.775704))
        place(386, doubleArrayOf(3.177186, 2.964136 + 0.25, 3.876973))
        place(374, doubleArrayOf(3.177186, 2.294265 - 0.25, 3.775704))
        for (eye in 0..1) {
            val c = GazeGeometry.EYEBALL_CENTER_HEAD[eye]
            val d = GazeGeometry.direction(eyes[eye])
            val iris = DoubleArray(3) { c[it] + GazeGeometry.EYE_RADIUS_CM * d[it] }
            place(if (eye == 0) 468 else 473, iris, irisNoise)
        }
        return points
    }

    fun distanceCm(p: FloatArray, target: FloatArray): Double = hypot(
        ((p[0] - target[0]) / SCREEN.widthPoints * SCREEN.widthCm).toDouble(),
        ((p[1] - target[1]) / SCREEN.heightPoints * SCREEN.heightCm).toDouble()
    )

    private fun mul(a: Array<DoubleArray>, b: Array<DoubleArray>) =
        Array(3) { i -> DoubleArray(3) { j -> (0 until 3).sumOf { a[i][it] * b[it][j] } } }
}
