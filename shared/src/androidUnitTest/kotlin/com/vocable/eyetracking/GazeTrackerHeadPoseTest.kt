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

    private fun tracker(face: List<LandmarkPoint>): GazeTracker {
        // Put each iris between its eye corners so the gaze maths has valid input.
        val withIris = face.toMutableList()
        withIris[468] = midpoint(face[33], face[133])
        withIris[473] = midpoint(face[362], face[263])
        return GazeTracker(FakeDetector(withIris), 1024, 768, NoStorage)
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
