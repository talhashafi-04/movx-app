package com.movx.movx.core

/**
 * The quick clip check's decisions (TC-16, TC-17), kept free of Android so they can be unit tested.
 * Input: keypoints of a few frames sampled across the clip, 17 x (x, y, conf) each, NaN when nobody was found.
 */
object ClipCheck {
    const val LEFT_SHOULDER = 5; const val RIGHT_SHOULDER = 6
    const val LEFT_ELBOW = 7; const val RIGHT_ELBOW = 8
    const val LEFT_WRIST = 9; const val RIGHT_WRIST = 10

    /** A bowler is found when a person is in at least a third of the sampled frames (at least 2). */
    fun bowlerFound(samples: List<FloatArray>): Boolean {
        val seen = samples.count { k -> !k[3 * LEFT_SHOULDER].isNaN() || !k[3 * RIGHT_SHOULDER].isNaN() }
        return seen >= 2 && seen * 3 >= samples.size
    }

    /**
     * Which arm faces the camera: "right", "left" or "unsure". Filmed from the bowling-arm side, a right-arm
     * bowler's right shoulder, elbow and wrist are nearer the camera and found with more confidence than the
     * left ones. A clear margin is needed; anything closer is "unsure" and doesn't block.
     */
    fun nearArm(samples: List<FloatArray>, margin: Float = 0.12f): String {
        var r = 0f; var l = 0f; var n = 0
        for (k in samples) {
            if (k[3 * LEFT_SHOULDER].isNaN() && k[3 * RIGHT_SHOULDER].isNaN()) continue
            fun c(j: Int) = k[3 * j + 2].let { if (it.isNaN()) 0f else it }
            r += (c(RIGHT_SHOULDER) + c(RIGHT_ELBOW) + c(RIGHT_WRIST)) / 3
            l += (c(LEFT_SHOULDER) + c(LEFT_ELBOW) + c(LEFT_WRIST)) / 3
            n++
        }
        if (n == 0) return "unsure"
        val d = (r - l) / n
        return when {
            d > margin -> "right"
            d < -margin -> "left"
            else -> "unsure"
        }
    }
}
