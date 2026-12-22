package com.vocable.eyetracking.geometry

import com.vocable.eyetracking.headpose.FaceFitHeadPose
import com.vocable.eyetracking.headpose.FaceFitHeadPoseSolver
import com.vocable.eyetracking.models.LandmarkPoint
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * The iPad screen in the current interface orientation.
 *
 * Lengths are centimetres; positions are measured from the screen's top-left
 * corner (x right, y down), the same way as UIKit points.
 *
 * @param widthPoints Screen width in points (what the gaze cursor uses).
 * @param heightPoints Screen height in points.
 * @param widthCm Physical width of the visible screen.
 * @param heightCm Physical height of the visible screen.
 * @param cameraXCm Front camera's horizontal position (may be < 0 or > width).
 * @param cameraYCm Front camera's vertical position (negative = above the screen).
 */
data class ScreenGeometry(
    val widthPoints: Float,
    val heightPoints: Float,
    val widthCm: Float,
    val heightCm: Float,
    val cameraXCm: Float,
    val cameraYCm: Float
)

/** One eye's rotation relative to the head, in degrees. */
data class EyeAngles(
    /** > 0 from landmark 33 toward 263 (the image's right for an upright face). */
    val yaw: Double,
    /** > 0 up. */
    val pitch: Double
)

/**
 * Everything the gaze model needs from one camera frame, in real units.
 *
 * Space "S" is fixed to the screen as the user sees it: origin at the front
 * camera, x to the user's right along the screen, y up along the screen,
 * z out of the screen toward the user (cm).
 */
class GazeFrame internal constructor(
    val timestampMs: Long,
    /**
     * Head frame → S (row-major 3×3). Orthogonal, so its transpose is its
     * inverse. For a mirrored image it includes the left–right flip.
     */
    internal val headRotation: DoubleArray,
    /** Eyeball centres in S (cm), index 0 = eye with landmarks 33/133/468, 1 = 362/263/473. Null if unusable. */
    internal val eyeCenters: Array<DoubleArray?>,
    /** Measured eye rotation in the head frame, same indexing. Null if unusable. */
    val eyeAngles: Array<EyeAngles?>,
    /** Distance from the camera to the face (cm). */
    val distanceCm: Double,
    val fitErrorCm: Float
)

/**
 * Head-independent eye gaze geometry.
 *
 * 1. The 3D face fit gives the head's rotation and (with the camera's focal
 *    length) its position in centimetres.
 * 2. Eye landmarks are moved into the head's own frame, so each eye's rotation
 *    is measured relative to the head.
 * 3. A line of sight from each eyeball centre is intersected with the screen.
 *
 * The model's eyeball centres and radius are anatomical averages; a per-student
 * linear correction ([com.vocable.eyetracking.calibration.DynamicGazeCalibration])
 * absorbs individual differences, including the 4–5° gap between the eye's
 * optical axis and where the person actually looks.
 *
 * @param focalLengthPx Camera focal length in camera-frame pixels.
 * @param screen Screen size and camera position for the current orientation.
 * @param imageMirrored True when the camera image is mirrored like a selfie (the
 *   iOS app does this). MediaPipe's landmarks look the same either way, so this
 *   has to come from the camera setup; if it is wrong, the pointer moves the
 *   opposite way sideways.
 * @param faceScale Real face size ÷ canonical (adult) face size. Children ≈ 0.85–0.95.
 */
class GazeGeometry(
    var focalLengthPx: Float,
    var screen: ScreenGeometry,
    var imageMirrored: Boolean,
    var faceScale: Float = 1f
) {
    companion object {
        /** How far the eyeball centre sits behind the line between the eye corners (cm). */
        const val EYEBALL_DEPTH_CM = 1.0
        /** Eyeball centre to iris centre (cm). */
        const val EYE_RADIUS_CM = 1.15

        /** Midpoints of each eye's corners in the canonical face (cm). */
        private val CORNER_MID = arrayOf(
            doubleArrayOf((-4.445859 - 1.856432) / 2, (2.663991 + 2.585245) / 2, (3.173422 + 3.757904) / 2),
            doubleArrayOf((4.445859 + 1.856432) / 2, (2.663991 + 2.585245) / 2, (3.173422 + 3.757904) / 2)
        )

        /** Eyeball centres in the head frame (cm). */
        internal val EYEBALL_CENTER_HEAD: Array<DoubleArray> = Array(2) {
            doubleArrayOf(CORNER_MID[it][0], CORNER_MID[it][1], CORNER_MID[it][2] - EYEBALL_DEPTH_CM)
        }

        internal const val LEFT_IRIS = 468   // pairs with corners 33 / 133
        internal const val RIGHT_IRIS = 473  // pairs with corners 362 / 263

        private const val RAD = PI / 180.0

        /** Unit direction in the head frame for a yaw/pitch (degrees). */
        fun direction(angles: EyeAngles): DoubleArray {
            val y = angles.yaw * RAD
            val p = angles.pitch * RAD
            return doubleArrayOf(sin(y) * cos(p), sin(p), cos(y) * cos(p))
        }

        /** Yaw/pitch (degrees) of a head-frame direction. */
        fun angles(d: DoubleArray): EyeAngles = EyeAngles(
            yaw = atan2(d[0], d[2]) / RAD,
            pitch = atan2(d[1], sqrt(d[0] * d[0] + d[2] * d[2])) / RAD
        )
    }

    /**
     * Measure a frame.
     * @param pose A successful face fit for these landmarks.
     * @return Null if the fit or focal length is unusable.
     */
    fun measure(
        pose: FaceFitHeadPose,
        landmarks: List<LandmarkPoint>,
        frameWidth: Float,
        frameHeight: Float,
        solver: FaceFitHeadPoseSolver,
        timestampMs: Long,
        eyeOpen: BooleanArray = booleanArrayOf(true, true)
    ): GazeFrame? {
        if (focalLengthPx <= 0f || pose.scale <= 0f) return null
        val k = faceScale.toDouble()
        val s = pose.scale.toDouble()
        val f = focalLengthPx.toDouble()

        // Head frame → S: the fit's space has x along the image, y up and z toward
        // the camera. S has z toward the user and x to the user's right, which is
        // the image's right in a mirrored image and its left otherwise.
        // So R_S = diag(±1, 1, -1) · R_fit.
        val sx = if (imageMirrored) 1.0 else -1.0
        val r = pose.rotation
        val rS = doubleArrayOf(
            sx * r[0], sx * r[1], sx * r[2],
            r[3].toDouble(), r[4].toDouble(), r[5].toDouble(),
            -r[6].toDouble(), -r[7].toDouble(), -r[8].toDouble()
        )

        // Head origin in S (weak perspective): pixels → cm at the face's depth.
        val t = pose.translation
        val uOrigin = t[0]
        val vOrigin = -t[1]
        val cmPerPx = k / s
        val origin = doubleArrayOf(
            sx * (uOrigin - frameWidth / 2.0) * cmPerPx,
            -(vOrigin - frameHeight / 2.0) * cmPerPx,
            f * k / s
        )

        val centers = arrayOfNulls<DoubleArray>(2)
        val eyeAngles = arrayOfNulls<EyeAngles>(2)
        for (eye in 0..1) {
            val ec = EYEBALL_CENTER_HEAD[eye]
            centers[eye] = doubleArrayOf(
                origin[0] + k * (rS[0] * ec[0] + rS[1] * ec[1] + rS[2] * ec[2]),
                origin[1] + k * (rS[3] * ec[0] + rS[4] * ec[1] + rS[5] * ec[2]),
                origin[2] + k * (rS[6] * ec[0] + rS[7] * ec[1] + rS[8] * ec[2])
            )
            val irisIndex = if (eye == 0) LEFT_IRIS else RIGHT_IRIS
            if (!eyeOpen[eye] || landmarks.size <= irisIndex) continue
            val iris = solver.toHeadFrame(pose, landmarks[irisIndex], frameWidth, frameHeight)
            val dx = iris[0] - ec[0]
            val dy = iris[1] - ec[1]
            val rr = EYE_RADIUS_CM * EYE_RADIUS_CM
            // Use the iris's sideways/vertical offset only; MediaPipe depth is noisy.
            val dz = sqrt(max(rr - dx * dx - dy * dy, 0.1 * rr))
            val norm = sqrt(dx * dx + dy * dy + dz * dz)
            eyeAngles[eye] = angles(doubleArrayOf(dx / norm, dy / norm, dz / norm))
        }

        return GazeFrame(
            timestampMs = timestampMs,
            headRotation = rS,
            eyeCenters = centers,
            eyeAngles = eyeAngles,
            distanceCm = origin[2],
            fitErrorCm = pose.fitErrorCm
        )
    }

    /**
     * Where an eye's line of sight meets the screen, in points.
     * @param angles Eye rotation in the head frame (already calibrated).
     * @return (x, y) in points, or null if the eye is looking away from the screen plane.
     */
    fun project(frame: GazeFrame, eye: Int, angles: EyeAngles): FloatArray? {
        val e = frame.eyeCenters[eye] ?: return null
        val dh = direction(angles)
        val r = frame.headRotation
        val dx = r[0] * dh[0] + r[1] * dh[1] + r[2] * dh[2]
        val dy = r[3] * dh[0] + r[4] * dh[1] + r[5] * dh[2]
        val dz = r[6] * dh[0] + r[7] * dh[1] + r[8] * dh[2]
        if (dz > -0.05) return null // parallel to, or away from, the screen
        val lambda = -e[2] / dz
        val xS = e[0] + lambda * dx
        val yS = e[1] + lambda * dy
        return screenCmToPoints(xS, yS)
    }

    /**
     * The eye rotation (head frame) that would look exactly at [targetX], [targetY]
     * (points) in this frame. This is the "truth" a calibration sample pairs
     * with the measured rotation.
     */
    fun anglesToward(frame: GazeFrame, eye: Int, targetX: Float, targetY: Float): EyeAngles? {
        val e = frame.eyeCenters[eye] ?: return null
        val xCm = targetX / screen.widthPoints * screen.widthCm
        val yCm = targetY / screen.heightPoints * screen.heightCm
        val tx = xCm - screen.cameraXCm
        val ty = screen.cameraYCm - yCm
        var vx = tx - e[0]
        var vy = ty - e[1]
        var vz = 0.0 - e[2]
        val n = sqrt(vx * vx + vy * vy + vz * vz)
        if (n < 1e-6) return null
        vx /= n; vy /= n; vz /= n
        val r = frame.headRotation
        // Rᵀ · v : S → head frame
        val hx = r[0] * vx + r[3] * vy + r[6] * vz
        val hy = r[1] * vx + r[4] * vy + r[7] * vz
        val hz = r[2] * vx + r[5] * vy + r[8] * vz
        return angles(doubleArrayOf(hx, hy, hz))
    }

    private fun screenCmToPoints(xS: Double, yS: Double): FloatArray {
        val xCm = screen.cameraXCm + xS
        val yCm = screen.cameraYCm - yS
        return floatArrayOf(
            (xCm / screen.widthCm * screen.widthPoints).toFloat(),
            (yCm / screen.heightCm * screen.heightPoints).toFloat()
        )
    }
}
