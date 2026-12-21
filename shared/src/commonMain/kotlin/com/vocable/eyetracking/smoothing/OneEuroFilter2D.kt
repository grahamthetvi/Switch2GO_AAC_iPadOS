package com.vocable.eyetracking.smoothing

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sqrt

/**
 * One Euro filter for a 2D gaze point.
 *
 * Published method: Casiez, Roussel and Vogel, "1€ Filter: A Simple Speed-based
 * Low-pass Filter for Noisy Input in Interactive Systems", CHI 2012.
 *
 * It is a low-pass filter whose cutoff rises with the speed of the signal:
 * - While the eyes rest on a tile, speed is low, so the cutoff stays near
 *   [minCutoffHz] and jitter is smoothed heavily.
 * - When the eyes jump to another tile, speed is high, so the cutoff rises
 *   by [beta] × speed and the cursor follows quickly with little lag.
 *
 * Both axes share one cutoff computed from the 2D speed, so diagonal and
 * straight movements are treated the same way.
 *
 * @param minCutoffHz Cutoff while still. Lower = steadier, more lag.
 * @param beta How much speed raises the cutoff. Higher = less lag on jumps.
 * @param derivativeCutoffHz Cutoff used to smooth the speed estimate itself.
 */
class OneEuroFilter2D(
    var minCutoffHz: Float = DEFAULT_MIN_CUTOFF_HZ,
    var beta: Float = DEFAULT_BETA,
    var derivativeCutoffHz: Float = DEFAULT_DERIVATIVE_CUTOFF_HZ
) {
    companion object {
        const val DEFAULT_MIN_CUTOFF_HZ = 1.0f
        const val DEFAULT_BETA = 0.5f
        const val DEFAULT_DERIVATIVE_CUTOFF_HZ = 1.0f

        /** Used when the caller has no usable frame interval. */
        const val DEFAULT_DT = 1f / 30f

        /** A gap longer than this (camera paused) restarts the filter. */
        const val MAX_DT = 0.5f

        /** Smoothing factor for an exponential low-pass at [cutoffHz]. */
        fun alpha(dtSeconds: Float, cutoffHz: Float): Float {
            val tau = 1f / (2f * PI.toFloat() * cutoffHz)
            return 1f / (1f + tau / dtSeconds)
        }
    }

    private var hasState = false
    private var x = 0f
    private var y = 0f
    private var dx = 0f
    private var dy = 0f

    /**
     * Filter one sample.
     * @param dtSeconds Time since the previous sample.
     * @return Filtered (x, y).
     */
    fun update(rawX: Float, rawY: Float, dtSeconds: Float = DEFAULT_DT): FloatArray {
        val dt = if (dtSeconds > 0f && dtSeconds.isFinite()) dtSeconds else DEFAULT_DT
        if (!hasState || dt > MAX_DT) {
            // First sample, or the stream stalled: start fresh instead of
            // treating the gap as one very fast movement.
            hasState = true
            x = rawX
            y = rawY
            dx = 0f
            dy = 0f
            return floatArrayOf(x, y)
        }

        // 1. Smoothed speed estimate.
        val aD = alpha(dt, derivativeCutoffHz)
        dx += aD * ((rawX - x) / dt - dx)
        dy += aD * ((rawY - y) / dt - dy)
        val speed = sqrt(dx * dx + dy * dy)

        // 2. Speed-dependent cutoff, then low-pass the position.
        val cutoff = minCutoffHz.coerceAtLeast(0.01f) + abs(beta) * speed
        val a = alpha(dt, cutoff)
        x += a * (rawX - x)
        y += a * (rawY - y)
        return floatArrayOf(x, y)
    }

    fun reset() {
        hasState = false
        x = 0f
        y = 0f
        dx = 0f
        dy = 0f
    }
}
