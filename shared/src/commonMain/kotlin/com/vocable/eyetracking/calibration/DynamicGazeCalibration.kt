package com.vocable.eyetracking.calibration

import com.vocable.eyetracking.geometry.EyeAngles
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.sqrt

/**
 * Self-calibration for the geometric gaze model: no calibration screen.
 *
 * Each eye gets a linear correction per axis, applied to its measured
 * rotation relative to the head:
 *
 *     yaw'   = gainYaw   × yaw   + biasYaw
 *     pitch' = gainPitch × pitch + biasPitch
 *
 * It starts at gain 1, bias 0 (the plain geometric model) and learns from
 * "evidence": moments when we have good reason to think the student was
 * looking at a known point, such as the button they just selected by dwell,
 * or the centre of the screen during a recenter.
 *
 * Design choices for students who will not follow calibration targets:
 * - **Prior pull.** Each parameter is pulled toward its default, so a few
 *   samples from one corner can only nudge it (ridge regression). Gains need
 *   samples spread across the screen before they move far; biases move quickly.
 * - **Forgetting.** Old evidence fades (about [memorySamples] samples), so the
 *   model follows the student through the day.
 * - **Outlier rejection.** A sample that disagrees badly with the current
 *   model (more than [rejectionThresholdDeg]) is ignored: the student was
 *   probably looking elsewhere.
 * - **Weights.** Weak evidence (a dwell selection) counts less than strong
 *   evidence (a deliberate recenter).
 */
class DynamicGazeCalibration(
    /** Ridge strength on gains (deg²). About 5 samples spread ±20° to move a gain freely. */
    var gainStiffness: Double = 2000.0,
    /** Ridge strength on biases (in sample weights). */
    var biasStiffness: Double = 0.5,
    /** Effective memory length, in samples of weight 1. */
    var memorySamples: Double = 150.0,
    /** Samples further than this from the model are rejected (deg); see [currentRejectionThreshold]. */
    var rejectionThresholdDeg: Double = 6.0,
    /** Threshold while the model has little evidence yet (deg). */
    var initialRejectionThresholdDeg: Double = 15.0
) {
    /** One axis of one eye: weighted sums for ridge least squares. */
    private class Axis {
        var sw = 0.0; var sm = 0.0; var st = 0.0; var smm = 0.0; var smt = 0.0
        var gain = 1.0
        var bias = 0.0

        fun decay(factor: Double) {
            sw *= factor; sm *= factor; st *= factor; smm *= factor; smt *= factor
        }

        fun add(m: Double, t: Double, w: Double) {
            sw += w; sm += w * m; st += w * t; smm += w * m * m; smt += w * m * t
        }

        /** Minimise Σw(g·m + b − t)² + λg(g − 1)² + λb·b². */
        fun solve(lambdaG: Double, lambdaB: Double) {
            val a11 = smm + lambdaG
            val a12 = sm
            val a22 = sw + lambdaB
            val b1 = smt + lambdaG * 1.0
            val b2 = st
            val det = a11 * a22 - a12 * a12
            if (abs(det) < 1e-12) return
            gain = ((b1 * a22 - a12 * b2) / det).coerceIn(0.4, 2.5)
            bias = ((a11 * b2 - a12 * b1) / det).coerceIn(-25.0, 25.0)
        }

        fun apply(m: Double) = gain * m + bias
    }

    private val axes = Array(2) { arrayOf(Axis(), Axis()) } // [eye][0 = yaw, 1 = pitch]

    /** Total accepted evidence (sum of weights, after forgetting). */
    var evidence: Double = 0.0
        private set

    /** Accepted / rejected sample counts since the last reset (not decayed). */
    var acceptedCount: Int = 0
        private set
    var rejectedCount: Int = 0
        private set

    /** Running RMS of accepted, unforced residuals before each update (deg). */
    var residualRmsDeg: Double = 0.0
        private set

    /** Unforced samples behind [residualRmsDeg]. */
    private var residualSamples = 0

    /** Apply the correction to one eye's measured rotation. */
    fun correct(eye: Int, measured: EyeAngles): EyeAngles = EyeAngles(
        yaw = axes[eye][0].apply(measured.yaw),
        pitch = axes[eye][1].apply(measured.pitch)
    )

    fun gains(eye: Int): DoubleArray = doubleArrayOf(axes[eye][0].gain, axes[eye][1].gain)
    fun biases(eye: Int): DoubleArray = doubleArrayOf(axes[eye][0].bias, axes[eye][1].bias)

    /** The rejection threshold right now: lenient until there is some evidence. */
    fun currentRejectionThreshold(): Double =
        if (evidence < 3.0) initialRejectionThresholdDeg
        else max(rejectionThresholdDeg, 3.0 * residualRmsDeg)

    /**
     * One piece of evidence for one moment: the measured eye rotations and the
     * rotations that would have looked exactly at the known target.
     * Eyes that are null in either array are skipped.
     *
     * @param weight 1 = ordinary evidence. Dwell selections ≈ 0.5; recenter ≈ 3.
     * @param force Skip outlier rejection (for deliberate actions like recenter).
     * @return True if the sample was accepted.
     */
    fun addSample(
        measured: Array<EyeAngles?>,
        truth: Array<EyeAngles?>,
        weight: Double,
        force: Boolean = false
    ): Boolean {
        if (weight <= 0.0) return false
        // Residual of the current model, averaged over the usable eyes.
        var sq = 0.0
        var eyes = 0
        for (eye in 0..1) {
            val m = measured[eye] ?: continue
            val t = truth[eye] ?: continue
            val c = correct(eye, m)
            val dy = c.yaw - t.yaw
            val dp = c.pitch - t.pitch
            sq += dy * dy + dp * dp
            eyes++
        }
        if (eyes == 0) return false
        val residual = sqrt(sq / eyes)
        if (!force && residual > currentRejectionThreshold()) {
            rejectedCount++
            return false
        }

        val decay = (1.0 - weight / memorySamples).coerceIn(0.5, 1.0)
        evidence = evidence * decay + weight
        // A forced sample skipped the outlier check, so it may be a mistake;
        // keep it out of the residual that sets the rejection threshold.
        if (!force) {
            residualRmsDeg = if (residualSamples == 0) residual
            else sqrt(0.9 * residualRmsDeg * residualRmsDeg + 0.1 * residual * residual)
            residualSamples++
        }
        acceptedCount++

        for (eye in 0..1) {
            val m = measured[eye] ?: continue
            val t = truth[eye] ?: continue
            axes[eye][0].decay(decay)
            axes[eye][1].decay(decay)
            axes[eye][0].add(m.yaw, t.yaw, weight)
            axes[eye][1].add(m.pitch, t.pitch, weight)
            axes[eye][0].solve(gainStiffness, biasStiffness)
            axes[eye][1].solve(gainStiffness, biasStiffness)
        }
        return true
    }

    fun reset() {
        for (eye in 0..1) for (a in 0..1) axes[eye][a] = Axis()
        evidence = 0.0
        acceptedCount = 0
        rejectedCount = 0
        residualRmsDeg = 0.0
        residualSamples = 0
    }

    /** Compact text form for [com.vocable.platform.Storage.saveString]. */
    fun serialize(): String {
        val values = ArrayList<Double>()
        for (eye in 0..1) for (a in 0..1) {
            val x = axes[eye][a]
            values += listOf(x.sw, x.sm, x.st, x.smm, x.smt, x.gain, x.bias)
        }
        values += listOf(evidence, residualRmsDeg, acceptedCount.toDouble(), rejectedCount.toDouble())
        return "v1;" + values.joinToString(",")
    }

    /** Restore from [serialize]. Returns false (and leaves defaults) on bad input. */
    fun deserialize(text: String): Boolean {
        if (!text.startsWith("v1;")) return false
        val values = text.removePrefix("v1;").split(",").map { it.toDoubleOrNull() ?: return false }
        if (values.size != 2 * 2 * 7 + 4 || values.any { !it.isFinite() }) return false
        var i = 0
        for (eye in 0..1) for (a in 0..1) {
            val x = Axis()
            x.sw = values[i++]; x.sm = values[i++]; x.st = values[i++]; x.smm = values[i++]; x.smt = values[i++]
            x.gain = values[i++]; x.bias = values[i++]
            axes[eye][a] = x
        }
        evidence = values[i++]
        residualRmsDeg = values[i++]
        acceptedCount = values[i++].toInt()
        rejectedCount = values[i].toInt()
        residualSamples = if (residualRmsDeg > 0.0) acceptedCount else 0
        return true
    }
}
