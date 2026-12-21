package com.vocable.eyetracking

import com.vocable.eyetracking.smoothing.OneEuroFilter2D
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.sqrt

class OneEuroFilter2DTest {
    private val dt = 1f / 30f

    @Test
    fun firstSamplePassesThroughAndConstantInputStaysPut() {
        val filter = OneEuroFilter2D()
        val first = filter.update(0.3f, -0.2f, dt)
        assertEquals(0.3f, first[0], 1e-6f)
        assertEquals(-0.2f, first[1], 1e-6f)
        repeat(60) {
            val out = filter.update(0.3f, -0.2f, dt)
            assertEquals(0.3f, out[0], 1e-5f)
            assertEquals(-0.2f, out[1], 1e-5f)
        }
    }

    @Test
    fun jitterWhileFixatingIsStronglyReduced() {
        val filter = OneEuroFilter2D()
        val rng = java.util.Random(42)
        val raw = ArrayList<Float>()
        val out = ArrayList<Float>()
        repeat(300) {
            val x = 0.3f + (rng.nextGaussian() * 0.05).toFloat()
            raw += x
            out += filter.update(x, 0f, dt)[0]
        }
        // Skip the first second while the filter settles.
        val rawStd = std(raw.drop(30))
        val outStd = std(out.drop(30))
        assertTrue("raw=$rawStd filtered=$outStd", outStd < rawStd * 0.4f)
    }

    @Test
    fun followsAJumpFasterThanAFixedLowPass() {
        val oneEuro = OneEuroFilter2D(minCutoffHz = 1f, beta = 0.5f)
        val fixed = OneEuroFilter2D(minCutoffHz = 1f, beta = 0f) // plain 1 Hz low-pass
        oneEuro.update(0f, 0f, dt)
        fixed.update(0f, 0f, dt)

        var oneEuroFrames = -1
        var fixedFrames = -1
        for (frame in 1..90) {
            if (oneEuroFrames < 0 && oneEuro.update(1f, 0f, dt)[0] >= 0.9f) oneEuroFrames = frame
            if (fixedFrames < 0 && fixed.update(1f, 0f, dt)[0] >= 0.9f) fixedFrames = frame
        }
        assertTrue("one euro never reached 90%", oneEuroFrames > 0)
        assertTrue("fixed never reached 90%", fixedFrames > 0)
        // One Euro reaches 90% of a full-screen jump within a third of a second.
        assertTrue("one euro took $oneEuroFrames frames", oneEuroFrames <= 10)
        assertTrue("one euro $oneEuroFrames vs fixed $fixedFrames", oneEuroFrames < fixedFrames)
    }

    @Test
    fun longGapRestartsInsteadOfLagging() {
        val filter = OneEuroFilter2D()
        repeat(30) { filter.update(-0.5f, 0f, dt) }
        val afterGap = filter.update(0.8f, 0.1f, 2.0f)
        assertEquals(0.8f, afterGap[0], 1e-6f)
        assertEquals(0.1f, afterGap[1], 1e-6f)
    }

    @Test
    fun invalidDtFallsBackToDefault() {
        val filter = OneEuroFilter2D()
        filter.update(0f, 0f, dt)
        val out = filter.update(1f, 1f, 0f)
        assertTrue(out[0].isFinite() && out[0] > 0f && out[0] < 1f)
    }

    private fun std(values: List<Float>): Float {
        val mean = values.average()
        return sqrt(values.sumOf { (it - mean) * (it - mean) } / values.size).toFloat()
    }
}
