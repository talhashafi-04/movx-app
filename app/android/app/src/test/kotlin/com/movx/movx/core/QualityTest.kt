package com.movx.movx.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** TC-21 style: the gates follow the policy and return the catalogue's reason codes, in order. */
class QualityTest {
    private val chain = QualityChain.of(QualityPolicy())

    @Test fun eachGateHasItsCode() {
        assertEquals("low_capture_fps", chain.first(ClipFacts(taggedFps = 30f))?.code)
        assertEquals("too_short", chain.first(ClipFacts(frames = 40))?.code)
        assertEquals("no_bowler", chain.first(ClipFacts(frames = 500, peopleFound = false))?.code)
        assertEquals("no_delivery", chain.first(ClipFacts(ahScore = 0.9f, brScore = 0.1f))?.code)
        assertEquals("not_slow_motion", chain.first(ClipFacts(span = 8))?.code)
        assertEquals("arm_not_visible", chain.first(ClipFacts(span = 25, armConfidence = 0.2))?.code)
        assertNull(chain.first(ClipFacts(taggedFps = 240f, frames = 500, peopleFound = true, ahScore = 0.9f, brScore = 0.8f,
            span = 25, armConfidence = 0.7)))
    }

    @Test fun thePolicyMovesTheLines() {
        val strict = QualityChain.of(QualityPolicy(minFps = 200, minSpan = 20))
        assertEquals("low_capture_fps", strict.first(ClipFacts(taggedFps = 120f))?.code)
        assertNull(chain.first(ClipFacts(taggedFps = 120f)))
        assertEquals("not_slow_motion", strict.first(ClipFacts(span = 15))?.code)
    }

    @Test fun onlyTheRightArmIsSupported() {
        assertEquals(setOf(ArmSide.RIGHT), ArmSide.supported)
        assertEquals(listOf(6, 8, 10), ArmSide.RIGHT.joints.toList())
    }
}
