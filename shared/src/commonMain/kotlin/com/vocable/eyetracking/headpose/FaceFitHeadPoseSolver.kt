package com.vocable.eyetracking.headpose

import com.vocable.eyetracking.models.LandmarkPoint
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.sqrt

/**
 * Head pose from a 3D fit of MediaPipe face landmarks.
 *
 * Angles use the same signs as the classic estimator in
 * [com.vocable.eyetracking.IrisGazeCalculator.estimateHeadPose], measured in
 * the camera image:
 * - [yaw] > 0: the face turns so the nose moves toward the image's right side.
 * - [pitch] > 0: the face tips down (nose moves down in the image).
 * - [roll] > 0: landmark 263 is lower in the image than landmark 33.
 *
 * Unlike the classic estimator these are real angles in degrees, so they do
 * not change with how far the user sits from the camera.
 *
 * @property rotation 3×3 row-major rotation from the canonical model to the
 *   observed face (in the fit's working space; see [isMirrored]).
 * @property translation Where the model's origin lands, in the fit's working
 *   space (pixels): x = ±image x (negated when mirrored), y = −image y,
 *   z = −MediaPipe z × frame width.
 * @property scale Observed pixels per model centimetre.
 * @property fitErrorCm Root-mean-square distance between the fitted model and
 *   the landmarks, in centimetres. Small (well under 1 cm) for a good fit.
 * @property isMirrored True when the camera image was mirrored, so the
 *   landmarks were reflected before fitting.
 */
data class FaceFitHeadPose(
    val yaw: Float,
    val pitch: Float,
    val roll: Float,
    val rotation: FloatArray,
    val translation: FloatArray,
    val scale: Float,
    val fitErrorCm: Float,
    val isMirrored: Boolean
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is FaceFitHeadPose) return false
        return yaw == other.yaw && pitch == other.pitch && roll == other.roll &&
            rotation.contentEquals(other.rotation) && translation.contentEquals(other.translation) &&
            scale == other.scale &&
            fitErrorCm == other.fitErrorCm && isMirrored == other.isMirrored
    }

    override fun hashCode(): Int {
        var result = yaw.hashCode()
        result = 31 * result + pitch.hashCode()
        result = 31 * result + roll.hashCode()
        result = 31 * result + rotation.contentHashCode()
        result = 31 * result + translation.contentHashCode()
        result = 31 * result + scale.hashCode()
        result = 31 * result + fitErrorCm.hashCode()
        result = 31 * result + isMirrored.hashCode()
        return result
    }
}

/**
 * Fits MediaPipe's canonical 3D face to the detected landmarks and reads the
 * head's rotation from the fit.
 *
 * Method: a similarity fit (rotation + uniform scale + translation) between
 * the rigid canonical points and the observed points, solved in closed form
 * with unit quaternions (B. K. P. Horn, "Closed-form solution of absolute
 * orientation using unit quaternions", JOSA A, 1987). MediaPipe's landmarks
 * already carry a relative depth (z), so no camera calibration is needed.
 *
 * Pure Kotlin, no allocation-heavy maths: about 26 points per frame.
 *
 * @param maxFitErrorCm Fits worse than this are rejected (returns null) so the
 *   caller can fall back to the classic estimator.
 */
class FaceFitHeadPoseSolver(var maxFitErrorCm: Float = DEFAULT_MAX_FIT_ERROR_CM) {
    companion object {
        /** A good fit on real faces is a few millimetres; reject above 1.5 cm. */
        const val DEFAULT_MAX_FIT_ERROR_CM = 1.5f

        private const val RAD_TO_DEG = (180.0 / PI).toFloat()
    }

    private val n = CanonicalFaceModel.count
    private val ox = DoubleArray(n)
    private val oy = DoubleArray(n)
    private val oz = DoubleArray(n)

    /**
     * @param landmarks MediaPipe Face Mesh landmarks (normalized x, y; relative z).
     * @param frameWidth Camera frame width in pixels (x and z are scaled by it).
     * @param frameHeight Camera frame height in pixels.
     * @return The fitted pose, or null if landmarks are missing or the fit is poor.
     */
    fun solve(landmarks: List<LandmarkPoint>, frameWidth: Float, frameHeight: Float): FaceFitHeadPose? {
        if (landmarks.size <= CanonicalFaceModel.maxIndex) return null
        if (frameWidth <= 0f || frameHeight <= 0f) return null

        // 1. Landmarks → a right-handed space like the model's:
        //    X right, Y up, Z toward the camera (MediaPipe z is smaller when closer).
        for (i in 0 until n) {
            val p = landmarks[CanonicalFaceModel.indices[i]]
            if (!p.x.isFinite() || !p.y.isFinite() || !p.z.isFinite()) return null
            ox[i] = (p.x * frameWidth).toDouble()
            oy[i] = (-p.y * frameHeight).toDouble()
            oz[i] = (-p.z * frameWidth).toDouble()
        }

        // 2. A mirrored camera image swaps left and right, which no rotation can
        //    undo. Detect it from the eye line versus the nose→forehead line and
        //    reflect X before fitting.
        val mirrored = isMirrored(landmarks, frameWidth, frameHeight)
        if (mirrored) {
            for (i in 0 until n) ox[i] = -ox[i]
        }

        // 3. Centre both point sets.
        var mx = 0.0; var my = 0.0; var mz = 0.0
        var cx = 0.0; var cy = 0.0; var cz = 0.0
        for (i in 0 until n) {
            mx += CanonicalFaceModel.x[i]; my += CanonicalFaceModel.y[i]; mz += CanonicalFaceModel.z[i]
            cx += ox[i]; cy += oy[i]; cz += oz[i]
        }
        mx /= n; my /= n; mz /= n
        cx /= n; cy /= n; cz /= n

        // 4. Cross-covariance S = Σ a bᵀ (a = model, b = observed).
        var sxx = 0.0; var sxy = 0.0; var sxz = 0.0
        var syx = 0.0; var syy = 0.0; var syz = 0.0
        var szx = 0.0; var szy = 0.0; var szz = 0.0
        var modelNorm = 0.0
        for (i in 0 until n) {
            val ax = CanonicalFaceModel.x[i] - mx
            val ay = CanonicalFaceModel.y[i] - my
            val az = CanonicalFaceModel.z[i] - mz
            val bx = ox[i] - cx
            val by = oy[i] - cy
            val bz = oz[i] - cz
            sxx += ax * bx; sxy += ax * by; sxz += ax * bz
            syx += ay * bx; syy += ay * by; syz += ay * bz
            szx += az * bx; szy += az * by; szz += az * bz
            modelNorm += ax * ax + ay * ay + az * az
        }

        // 5. Horn's symmetric 4×4 matrix; its top eigenvector is the rotation.
        val nMat = arrayOf(
            doubleArrayOf(sxx + syy + szz, syz - szy, szx - sxz, sxy - syx),
            doubleArrayOf(syz - szy, sxx - syy - szz, sxy + syx, szx + sxz),
            doubleArrayOf(szx - sxz, sxy + syx, -sxx + syy - szz, syz + szy),
            doubleArrayOf(sxy - syx, szx + sxz, syz + szy, -sxx - syy + szz)
        )
        val q = largestEigenvector(nMat) ?: return null
        val qNorm = sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3])
        if (qNorm < 1e-12) return null
        val w = q[0] / qNorm; val x = q[1] / qNorm; val y = q[2] / qNorm; val z = q[3] / qNorm

        val r = doubleArrayOf(
            w * w + x * x - y * y - z * z, 2 * (x * y - w * z), 2 * (x * z + w * y),
            2 * (x * y + w * z), w * w - x * x + y * y - z * z, 2 * (y * z - w * x),
            2 * (x * z - w * y), 2 * (y * z + w * x), w * w - x * x - y * y + z * z
        )

        // 6. Scale and fit error.
        var dot = 0.0
        for (i in 0 until n) {
            val ax = CanonicalFaceModel.x[i] - mx
            val ay = CanonicalFaceModel.y[i] - my
            val az = CanonicalFaceModel.z[i] - mz
            val rx = r[0] * ax + r[1] * ay + r[2] * az
            val ry = r[3] * ax + r[4] * ay + r[5] * az
            val rz = r[6] * ax + r[7] * ay + r[8] * az
            dot += (ox[i] - cx) * rx + (oy[i] - cy) * ry + (oz[i] - cz) * rz
        }
        if (modelNorm <= 0.0) return null
        val scale = dot / modelNorm
        if (!(scale > 1e-9) || !scale.isFinite()) return null

        var sq = 0.0
        for (i in 0 until n) {
            val ax = CanonicalFaceModel.x[i] - mx
            val ay = CanonicalFaceModel.y[i] - my
            val az = CanonicalFaceModel.z[i] - mz
            val ex = (ox[i] - cx) / scale - (r[0] * ax + r[1] * ay + r[2] * az)
            val ey = (oy[i] - cy) / scale - (r[3] * ax + r[4] * ay + r[5] * az)
            val ez = (oz[i] - cz) / scale - (r[6] * ax + r[7] * ay + r[8] * az)
            sq += ex * ex + ey * ey + ez * ez
        }
        val fitErrorCm = sqrt(sq / n).toFloat()
        if (!fitErrorCm.isFinite() || fitErrorCm > maxFitErrorCm) return null

        // 7. Angles from where the model's axes point, back in image space.
        //    Forward = model +z (out of the face); side = model +x (33 → 263).
        val sign = if (mirrored) -1.0 else 1.0
        val fx = sign * r[2]; val fy = r[5]; val fz = r[8]
        val sx = sign * r[0]; val sy = r[3]; val sz = r[6]
        val yaw = atan2(fx, fz).toFloat() * RAD_TO_DEG
        val pitch = atan2(-fy, sqrt(fx * fx + fz * fz)).toFloat() * RAD_TO_DEG
        val roll = atan2(-sy, sqrt(sx * sx + sz * sz)).toFloat() * RAD_TO_DEG

        // Model origin in working space: t = centroid − scale · R · model centroid.
        val tx = cx - scale * (r[0] * mx + r[1] * my + r[2] * mz)
        val ty = cy - scale * (r[3] * mx + r[4] * my + r[5] * mz)
        val tz = cz - scale * (r[6] * mx + r[7] * my + r[8] * mz)

        return FaceFitHeadPose(
            yaw = yaw,
            pitch = pitch,
            roll = roll,
            rotation = FloatArray(9) { r[it].toFloat() },
            translation = floatArrayOf(tx.toFloat(), ty.toFloat(), tz.toFloat()),
            scale = scale.toFloat(),
            fitErrorCm = fitErrorCm,
            isMirrored = mirrored
        )
    }

    /**
     * A landmark expressed in the head's own frame (canonical-model centimetres:
     * x toward the subject's left, y up, z out of the face). Head rotation and
     * distance are removed, which is what makes eye angles head-independent.
     */
    fun toHeadFrame(pose: FaceFitHeadPose, point: LandmarkPoint, frameWidth: Float, frameHeight: Float): DoubleArray {
        val r = pose.rotation
        val t = pose.translation
        val px = (if (pose.isMirrored) -point.x else point.x) * frameWidth - t[0]
        val py = -point.y * frameHeight - t[1]
        val pz = -point.z * frameWidth - t[2]
        val s = pose.scale.toDouble()
        // Rᵀ · (p − t) / s
        return doubleArrayOf(
            (r[0] * px + r[3] * py + r[6] * pz) / s,
            (r[1] * px + r[4] * py + r[7] * pz) / s,
            (r[2] * px + r[5] * py + r[8] * pz) / s
        )
    }

    /**
     * True when left and right are swapped relative to the model: the eye line
     * (33 → 263) and the up line (nose tip → forehead) turn the wrong way.
     */
    private fun isMirrored(landmarks: List<LandmarkPoint>, frameWidth: Float, frameHeight: Float): Boolean {
        val a = landmarks[CanonicalFaceModel.EYE_CORNER_A]
        val b = landmarks[CanonicalFaceModel.EYE_CORNER_B]
        val nose = landmarks[CanonicalFaceModel.NOSE_TIP]
        val forehead = landmarks[CanonicalFaceModel.FOREHEAD]
        val ex = (b.x - a.x) * frameWidth
        val ey = -(b.y - a.y) * frameHeight
        val ux = (forehead.x - nose.x) * frameWidth
        val uy = -(forehead.y - nose.y) * frameHeight
        return ex * uy - ey * ux < 0f
    }

    /**
     * Eigenvector of the largest eigenvalue of a symmetric 4×4 matrix
     * (cyclic Jacobi rotations).
     */
    private fun largestEigenvector(input: Array<DoubleArray>): DoubleArray? {
        val a = Array(4) { input[it].copyOf() }
        val v = Array(4) { i -> DoubleArray(4) { j -> if (i == j) 1.0 else 0.0 } }
        for (sweep in 0 until 50) {
            var off = 0.0
            for (p in 0 until 3) for (qi in p + 1 until 4) off += a[p][qi] * a[p][qi]
            if (off < 1e-20) break
            for (p in 0 until 3) {
                for (qi in p + 1 until 4) {
                    val apq = a[p][qi]
                    if (abs(apq) < 1e-300) continue
                    val theta = (a[qi][qi] - a[p][p]) / (2.0 * apq)
                    val t = (if (theta >= 0) 1.0 else -1.0) / (abs(theta) + sqrt(theta * theta + 1.0))
                    val c = 1.0 / sqrt(t * t + 1.0)
                    val s = t * c
                    for (k in 0 until 4) {
                        val akp = a[k][p]; val akq = a[k][qi]
                        a[k][p] = c * akp - s * akq
                        a[k][qi] = s * akp + c * akq
                    }
                    for (k in 0 until 4) {
                        val apk = a[p][k]; val aqk = a[qi][k]
                        a[p][k] = c * apk - s * aqk
                        a[qi][k] = s * apk + c * aqk
                    }
                    for (k in 0 until 4) {
                        val vkp = v[k][p]; val vkq = v[k][qi]
                        v[k][p] = c * vkp - s * vkq
                        v[k][qi] = s * vkp + c * vkq
                    }
                }
            }
        }
        var best = 0
        for (i in 1 until 4) if (a[i][i] > a[best][best]) best = i
        val out = DoubleArray(4) { v[it][best] }
        return if (out.all { it.isFinite() }) out else null
    }
}
