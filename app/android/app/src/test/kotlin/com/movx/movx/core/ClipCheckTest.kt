package com.movx.movx.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** TC-16 (bowler found) and TC-17 (arm side) for the quick clip check. */
class ClipCheckTest {
    private fun person(right: Float, left: Float) = FloatArray(51) { 0f }.also { k ->
        for (j in listOf(ClipCheck.RIGHT_SHOULDER, ClipCheck.RIGHT_ELBOW, ClipCheck.RIGHT_WRIST)) k[3 * j + 2] = right
        for (j in listOf(ClipCheck.LEFT_SHOULDER, ClipCheck.LEFT_ELBOW, ClipCheck.LEFT_WRIST)) k[3 * j + 2] = left
        k[3 * ClipCheck.LEFT_SHOULDER] = 100f; k[3 * ClipCheck.RIGHT_SHOULDER] = 110f
    }
    private val nobody = FloatArray(51) { Float.NaN }

    @Test fun bowlerFoundNeedsAThirdOfTheSamples() {
        assertTrue(ClipCheck.bowlerFound(List(4) { person(0.9f, 0.5f) } + List(8) { nobody }))
        assertFalse(ClipCheck.bowlerFound(List(3) { person(0.9f, 0.5f) } + List(9) { nobody }))
        assertFalse(ClipCheck.bowlerFound(List(12) { nobody }))
    }

    @Test fun nearArmFollowsTheMoreVisibleSide() {
        assertEquals("right", ClipCheck.nearArm(List(6) { person(0.9f, 0.5f) }))
        assertEquals("left", ClipCheck.nearArm(List(6) { person(0.4f, 0.85f) }))
        assertEquals("unsure", ClipCheck.nearArm(List(6) { person(0.7f, 0.65f) }))
        assertEquals("unsure", ClipCheck.nearArm(List(6) { nobody }))
    }
}
