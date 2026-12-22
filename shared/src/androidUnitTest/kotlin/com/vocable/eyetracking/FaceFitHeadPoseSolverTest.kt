package com.vocable.eyetracking

import com.vocable.eyetracking.headpose.CanonicalFaceModel
import com.vocable.eyetracking.headpose.FaceFitHeadPoseSolver
import com.vocable.eyetracking.models.LandmarkPoint
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.cos
import kotlin.math.sign
import kotlin.math.sin

class FaceFitHeadPoseSolverTest {
    private val solver = FaceFitHeadPoseSolver()

    @Test
    fun frontalFaceIsZero() {
        val pose = solver.solve(SyntheticFace.render(), SyntheticFace.W, SyntheticFace.H)
        assertNotNull(pose)
        pose!!
        assertEquals(0f, pose.yaw, 0.1f)
        assertEquals(0f, pose.pitch, 0.1f)
        assertEquals(0f, pose.roll, 0.1f)
        assertTrue(pose.fitErrorCm < 0.01f)
    }

    @Test
    fun recoversSingleAxisRotations() {
        for (angle in listOf(-35f, -20f, -5f, 5f, 20f, 35f)) {
            val yaw = solver.solve(SyntheticFace.render(yaw = angle), SyntheticFace.W, SyntheticFace.H)!!
            assertEquals("yaw $angle", angle, yaw.yaw, 0.2f)
            assertEquals(0f, yaw.pitch, 0.2f)

            val pitch = solver.solve(SyntheticFace.render(pitch = angle), SyntheticFace.W, SyntheticFace.H)!!
            assertEquals("pitch $angle", angle, pitch.pitch, 0.2f)
            assertEquals(0f, pitch.yaw, 0.2f)

            val roll = solver.solve(SyntheticFace.render(roll = angle), SyntheticFace.W, SyntheticFace.H)!!
            assertEquals("roll $angle", angle, roll.roll, 0.2f)
        }
    }

    @Test
    fun anglesDoNotDependOnDistanceFromCamera() {
        val near = solver.solve(SyntheticFace.render(yaw = 20f, pitch = -10f, pxPerCm = 20f), SyntheticFace.W, SyntheticFace.H)!!
        val far = solver.solve(SyntheticFace.render(yaw = 20f, pitch = -10f, pxPerCm = 5f), SyntheticFace.W, SyntheticFace.H)!!
        assertEquals(near.yaw, far.yaw, 0.1f)
        assertEquals(near.pitch, far.pitch, 0.1f)
        assertEquals(4f, near.scale / far.scale, 0.01f)
    }

    @Test
    fun noisyLandmarksStayClose() {
        val rng = java.util.Random(7)
        repeat(20) {
            val yaw = rng.nextFloat() * 50f - 25f
            val pitch = rng.nextFloat() * 40f - 20f
            val pose = solver.solve(
                SyntheticFace.render(yaw = yaw, pitch = pitch, noiseCm = 0.2f, rng = rng),
                SyntheticFace.W, SyntheticFace.H
            )!!
            assertEquals(yaw, pose.yaw, 3f)
            assertEquals(pitch, pose.pitch, 3f)
        }
    }

    @Test
    fun mirroredImageIsReportedInImageSpace() {
        val normal = solver.solve(SyntheticFace.render(yaw = 20f, pitch = 10f), SyntheticFace.W, SyntheticFace.H)!!
        val mirrored = solver.solve(
            SyntheticFace.render(yaw = 20f, pitch = 10f, mirror = true),
            SyntheticFace.W, SyntheticFace.H
        )!!
        assertTrue(mirrored.fitErrorCm < 0.01f)
        // In the mirrored picture the nose points the other way across the image.
        assertEquals(-normal.yaw, mirrored.yaw, 0.2f)
        assertEquals(normal.pitch, mirrored.pitch, 0.2f)
    }

    @Test
    fun mouthAndJawMovementDoNotChangePose() {
        val closed = SyntheticFace.render(yaw = 10f, pitch = 5f)
        val open = closed.toMutableList()
        open[152] = LandmarkPoint(open[152].x, open[152].y + 0.08f, open[152].z) // chin drops
        open[13] = LandmarkPoint(open[13].x, open[13].y + 0.04f, open[13].z)    // lip
        val a = solver.solve(closed, SyntheticFace.W, SyntheticFace.H)!!
        val b = solver.solve(open, SyntheticFace.W, SyntheticFace.H)!!
        assertEquals(a.yaw, b.yaw, 1e-4f)
        assertEquals(a.pitch, b.pitch, 1e-4f)
    }

    @Test
    fun signsAgreeWithClassicEstimator() {
        val iris = IrisGazeCalculator()
        val eyeball = Eyeball3DGazeCalculator()
        for (angle in listOf(-25f, -10f, 10f, 25f)) {
            val yawFace = SyntheticFace.render(yaw = angle)
            val fitYaw = solver.solve(yawFace, SyntheticFace.W, SyntheticFace.H)!!.yaw
            val irisYaw = iris.estimateHeadPose(yawFace).first
            val eyeYaw = eyeball.estimateHeadPose(yawFace, SyntheticFace.W, SyntheticFace.H).first
            assertEquals("yaw $angle iris", fitYaw.sign, irisYaw.sign)
            assertEquals("yaw $angle eyeball", fitYaw.sign, eyeYaw.sign)

            // Classic pitch has a built-in offset, so compare changes from frontal.
            val irisPitch0 = iris.estimateHeadPose(SyntheticFace.render()).second
            val pitchFace = SyntheticFace.render(pitch = angle)
            val fitPitch = solver.solve(pitchFace, SyntheticFace.W, SyntheticFace.H)!!.pitch
            val irisPitch = iris.estimateHeadPose(pitchFace).second - irisPitch0
            assertEquals("pitch $angle", fitPitch.sign, irisPitch.sign)

            val rollFace = SyntheticFace.render(roll = angle)
            val fitRoll = solver.solve(rollFace, SyntheticFace.W, SyntheticFace.H)!!.roll
            val irisRoll = iris.estimateHeadPose(rollFace).third
            assertEquals("roll $angle", fitRoll.sign, irisRoll.sign)
        }
    }

    @Test
    fun rejectsMissingOrScrambledLandmarks() {
        assertNull(solver.solve(SyntheticFace.render().take(300), SyntheticFace.W, SyntheticFace.H))
        val rng = java.util.Random(3)
        val scrambled = SyntheticFace.render().map {
            LandmarkPoint(rng.nextFloat(), rng.nextFloat(), rng.nextFloat() * 0.1f)
        }
        assertNull(solver.solve(scrambled, SyntheticFace.W, SyntheticFace.H))
        assertNull(solver.solve(SyntheticFace.render(), 0f, 480f))
    }
}

/**
 * Renders the canonical face at a known pose into MediaPipe-style normalized
 * landmarks (weak perspective, z relative and scaled by frame width).
 */
internal object SyntheticFace {
    const val W = 640f
    const val H = 480f

    /** Extra model points used by the classic estimators and the tests. */
    private val extra = mapOf(
        234 to floatArrayOf(-7.664182f, 0.673132f, -2.435867f),
        454 to floatArrayOf(7.664182f, 0.673132f, -2.435867f),
        152 to floatArrayOf(0f, -9.403378f, 4.264492f),
        13 to floatArrayOf(0f, -3.994436f, 5.219482f)
    )

    /**
     * MediaPipe numbers a mirrored face by how it looks, so each side's
     * landmark takes the number of its partner on the other side (33 ↔ 263).
     */
    private fun mirrorIndex(index: Int): Int = mirrorPairs[index] ?: index

    private val mirrorPairs: Map<Int, Int> = listOf(
        33 to 263, 133 to 362, 108 to 337, 116 to 345, 123 to 352,
        50 to 280, 98 to 327, 129 to 358, 234 to 454
    ).flatMap { (a, b) -> listOf(a to b, b to a) }.toMap()

    fun render(
        yaw: Float = 0f,
        pitch: Float = 0f,
        roll: Float = 0f,
        pxPerCm: Float = 12f,
        mirror: Boolean = false,
        noiseCm: Float = 0f,
        rng: java.util.Random = java.util.Random(0)
    ): List<LandmarkPoint> {
        val r = rotation(yaw, pitch, roll)
        val points = MutableList(478) { LandmarkPoint(0.5f, 0.5f, 0f) }
        fun place(index: Int, mx: Float, my: Float, mz: Float) {
            val nx = mx + if (noiseCm > 0f) (rng.nextGaussian() * noiseCm).toFloat() else 0f
            val ny = my + if (noiseCm > 0f) (rng.nextGaussian() * noiseCm).toFloat() else 0f
            val x = r[0] * nx + r[1] * ny + r[2] * mz
            val y = r[3] * nx + r[4] * ny + r[5] * mz
            val z = r[6] * nx + r[7] * ny + r[8] * mz
            var u = (W / 2f + pxPerCm * x) / W
            if (mirror) u = 1f - u
            points[if (mirror) mirrorIndex(index) else index] = LandmarkPoint(u, (H / 2f - pxPerCm * y) / H, -pxPerCm * z / W)
        }
        for (i in 0 until CanonicalFaceModel.count) {
            place(CanonicalFaceModel.indices[i], CanonicalFaceModel.x[i], CanonicalFaceModel.y[i], CanonicalFaceModel.z[i])
        }
        for ((index, p) in extra) place(index, p[0], p[1], p[2])
        return points
    }

    /**
     * Rotation matching the solver's sign conventions:
     * yaw turns the face toward image-right, pitch tips it down,
     * roll lowers landmark 263. Order: yaw · pitch · roll.
     */
    private fun rotation(yawDeg: Float, pitchDeg: Float, rollDeg: Float): FloatArray {
        val y = Math.toRadians(yawDeg.toDouble())
        val p = Math.toRadians(pitchDeg.toDouble())
        val r = Math.toRadians(-rollDeg.toDouble())
        val ry = arrayOf(doubleArrayOf(cos(y), 0.0, sin(y)), doubleArrayOf(0.0, 1.0, 0.0), doubleArrayOf(-sin(y), 0.0, cos(y)))
        val rx = arrayOf(doubleArrayOf(1.0, 0.0, 0.0), doubleArrayOf(0.0, cos(p), -sin(p)), doubleArrayOf(0.0, sin(p), cos(p)))
        val rz = arrayOf(doubleArrayOf(cos(r), -sin(r), 0.0), doubleArrayOf(sin(r), cos(r), 0.0), doubleArrayOf(0.0, 0.0, 1.0))
        val m = mul(mul(ry, rx), rz)
        return FloatArray(9) { m[it / 3][it % 3].toFloat() }
    }

    private fun mul(a: Array<DoubleArray>, b: Array<DoubleArray>) =
        Array(3) { i -> DoubleArray(3) { j -> (0 until 3).sumOf { a[i][it] * b[it][j] } } }
}
