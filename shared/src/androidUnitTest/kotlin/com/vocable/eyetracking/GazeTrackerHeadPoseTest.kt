package com.vocable.eyetracking

import com.vocable.eyetracking.models.CalibrationData
import com.vocable.eyetracking.models.GazeResult
import com.vocable.eyetracking.models.HeadPoseMethod
import com.vocable.eyetracking.models.LandmarkPoint
import com.vocable.eyetracking.models.SmoothingMode
import com.vocable.eyetracking.models.TrackingMethod
import com.vocable.platform.FaceLandmarkDetector
import com.vocable.platform.FaceLandmarkResult
import com.vocable.platform.Storage
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class GazeTrackerHeadPoseTest {

    @Test
    fun faceFitMatchesClassicCompensationScaleAtReferenceDistance() {
        for (method in listOf(TrackingMethod.IRIS_2D, TrackingMethod.EYEBALL_3D)) {
            val face = SyntheticFace.render(yaw = 15f, pitch = 10f)
            val classic = run(face, HeadPoseMethod.CLASSIC, method)
            val fit = run(face, HeadPoseMethod.FACE_FIT_3D, method)
            // Same feel at a normal distance: within a quarter of the classic value.
            assertEquals("$method yaw", classic.headYaw, fit.headYaw, abs(classic.headYaw) * 0.25f)
            assertEquals("$method pitch", classic.headPitch, fit.headPitch, abs(classic.headPitch) * 0.25f + 2f)
        }
    }

    @Test
    fun faceFitYawDoesNotGrowWhenUserMovesCloser() {
        val far = SyntheticFace.render(yaw = 20f, pxPerCm = 6f)
        val near = SyntheticFace.render(yaw = 20f, pxPerCm = 16f)

        val classicFar = run(far, HeadPoseMethod.CLASSIC).headYaw
        val classicNear = run(near, HeadPoseMethod.CLASSIC).headYaw
        assertTrue("classic should change with distance", classicNear > classicFar * 2f)

        val fitFar = run(far, HeadPoseMethod.FACE_FIT_3D).headYaw
        val fitNear = run(near, HeadPoseMethod.FACE_FIT_3D).headYaw
        assertEquals(fitFar, fitNear, 0.05f)
    }

    @Test
    fun lastFaceFitIsExposedOnlyInFaceFitMode() {
        val face = SyntheticFace.render(yaw = 12f)
        val tracker = tracker(face)
        tracker.headPoseMethod = HeadPoseMethod.CLASSIC
        runBlocking { tracker.processFrame() }
        assertNull(tracker.getLastFaceFit())

        tracker.headPoseMethod = HeadPoseMethod.FACE_FIT_3D
        runBlocking { tracker.processFrame() }
        val fit = tracker.getLastFaceFit()
        assertNotNull(fit)
        assertEquals(12f, fit!!.yaw, 0.2f)
    }

    /**
     * A frame or two of rejected fit must not switch to the classic estimate,
     * which is on a different scale when the user sits close.
     */
    @Test
    fun rejectedFaceFitHoldsTheLastGoodPoseBeforeFallingBack() {
        val good = withIris(SyntheticFace.render(yaw = 20f, pxPerCm = 24f))
        val bad = spoilFit(good)
        val tracker = GazeTracker(SequenceDetector(listOf(good) + List(30) { bad }), 1024, 768, NoStorage)
        tracker.headPoseMethod = HeadPoseMethod.FACE_FIT_3D

        val first = runBlocking { tracker.processFrame() }!!
        assertNotNull(tracker.getLastFaceFit())
        val second = runBlocking { tracker.processFrame() }!!
        assertNull("the spoiled frame's fit must be rejected", tracker.getLastFaceFit())
        assertEquals(first.headYaw, second.headYaw, 1e-6f)

        // A recenter calls reset(); that must not drop the held pose either.
        tracker.reset()
        val afterReset = runBlocking { tracker.processFrame() }!!
        assertEquals(first.headYaw, afterReset.headYaw, 1e-6f)

        // After the hold time (frames are 33 ms apart) the classic estimate takes over.
        var late: GazeResult? = null
        repeat(20) { late = runBlocking { tracker.processFrame() } }
        val classic = run(bad, HeadPoseMethod.CLASSIC).headYaw
        assertEquals(classic, late!!.headYaw, 1e-6f)
        assertTrue("the hold must have mattered", abs(classic - first.headYaw) > 0.5f)
    }

    @Test
    fun oneEuroModeRunsThroughTheTracker() {
        val tracker = tracker(SyntheticFace.render())
        tracker.smoothingMode = SmoothingMode.ONE_EURO
        tracker.setOneEuroParameters(minCutoffHz = 1f, beta = 0.5f)
        repeat(5) {
            val result = runBlocking { tracker.processFrame() }
            assertNotNull(result)
            assertTrue(result!!.gazeX.isFinite() && result.gazeY.isFinite())
        }
    }

    private fun run(
        face: List<LandmarkPoint>,
        method: HeadPoseMethod,
        tracking: TrackingMethod = TrackingMethod.IRIS_2D
    ): GazeResult {
        val tracker = tracker(face)
        tracker.headPoseMethod = method
        tracker.trackingMethod = tracking
        return runBlocking { tracker.processFrame() }!!
    }

    private fun tracker(face: List<LandmarkPoint>): GazeTracker =
        GazeTracker(FakeDetector(withIris(face)), 1024, 768, NoStorage)

    /** Put each iris between its eye corners so the gaze maths has valid input. */
    private fun withIris(face: List<LandmarkPoint>): List<LandmarkPoint> {
        val withIris = face.toMutableList()
        withIris[468] = midpoint(face[33], face[133])
        withIris[473] = midpoint(face[362], face[263])
        return withIris
    }

    /** Move the cheekbones far out of place so the 3D fit is rejected; the
     *  classic estimator's points (nose, forehead, eye corners) are untouched. */
    private fun spoilFit(face: List<LandmarkPoint>): List<LandmarkPoint> {
        val spoiled = face.toMutableList()
        for (i in listOf(116, 345, 123, 352, 50, 280)) {
            val p = face[i]
            spoiled[i] = LandmarkPoint(p.x + 0.3f, p.y + 0.3f, p.z)
        }
        return spoiled
    }

    private class SequenceDetector(private val frames: List<List<LandmarkPoint>>) : FaceLandmarkDetector {
        private var t = 0L
        private var index = 0
        override fun initialize(useGpu: Boolean) = true
        override suspend fun detectLandmarks(): FaceLandmarkResult {
            t += 33
            val face = frames[minOf(index++, frames.size - 1)]
            return FaceLandmarkResult(face, SyntheticFace.W.toInt(), SyntheticFace.H.toInt(), t)
        }
        override fun isReady() = true
        override fun isUsingGpu() = false
        override fun close() {}
    }

    private fun midpoint(a: LandmarkPoint, b: LandmarkPoint) =
        LandmarkPoint((a.x + b.x) / 2f, (a.y + b.y) / 2f, (a.z + b.z) / 2f)

    private class FakeDetector(private val face: List<LandmarkPoint>) : FaceLandmarkDetector {
        private var t = 0L
        override fun initialize(useGpu: Boolean) = true
        override suspend fun detectLandmarks(): FaceLandmarkResult {
            t += 33
            return FaceLandmarkResult(face, SyntheticFace.W.toInt(), SyntheticFace.H.toInt(), t)
        }
        override fun isReady() = true
        override fun isUsingGpu() = false
        override fun close() {}
    }

    private object NoStorage : Storage {
        override fun saveCalibrationData(data: CalibrationData, mode: String) = false
        override fun loadCalibrationData(mode: String): CalibrationData? = null
        override fun deleteCalibrationData(mode: String) = false
        override fun saveString(key: String, value: String) {}
        override fun loadString(key: String, defaultValue: String) = defaultValue
        override fun saveFloat(key: String, value: Float) {}
        override fun loadFloat(key: String, defaultValue: Float) = defaultValue
        override fun saveBoolean(key: String, value: Boolean) {}
        override fun loadBoolean(key: String, defaultValue: Boolean) = defaultValue
        override fun saveInt(key: String, value: Int) {}
        override fun loadInt(key: String, defaultValue: Int) = defaultValue
    }
}
