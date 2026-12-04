package com.movx.movx.core

import kotlin.math.roundToInt

/** Why a clip isn't measured: a reason code from the app's catalogue (reasons.dart), the words and a fix. */
data class Rejection(val code: String, val reason: String, val fix: String)

/** The bowling arm's keypoints (A2 seam). Only [RIGHT] is used until left-arm mirroring is validated. */
enum class ArmSide(val shoulder: Int, val elbow: Int, val wrist: Int) {
    RIGHT(6, 8, 10),
    LEFT(5, 7, 9);

    val joints get() = intArrayOf(shoulder, elbow, wrist)

    companion object {
        /** The arms the pipeline measures today. */
        val supported = setOf(RIGHT)
    }
}

/** What is known about a clip so far. Each stage of the analysis fills in more and runs the chain again. */
data class ClipFacts(
    val taggedFps: Float? = null,
    val frames: Int? = null,
    val peopleFound: Boolean? = null,
    val ahScore: Float? = null,
    val brScore: Float? = null,
    val span: Int? = null,
    val armConfidence: Double? = null,
    val normalSpeedHint: String = "",
)

/** One quality gate (A18). It answers only when it has the facts it needs and they fail. */
fun interface QualityRule {
    fun check(f: ClipFacts): Rejection?
}

/** The thresholds come from the admin's versioned policy (FR-M5-07); defaults are policy 0. */
data class QualityPolicy(
    val minFps: Int = 100,
    val minFrames: Int = 60,
    val minScore: Float = 0.2f,
    val minSpan: Int = 12,
    val minArmConf: Double = 0.4,
)

/** The gates in order; the first that fails names the reason. */
class QualityChain(private val rules: List<QualityRule>) {
    fun first(f: ClipFacts): Rejection? = rules.firstNotNullOfOrNull { it.check(f) }

    companion object {
        fun of(p: QualityPolicy) = QualityChain(listOf(
            QualityRule { f ->
                f.taggedFps?.takeIf { it < p.minFps }?.let {
                    Rejection("low_capture_fps", "This clip was filmed at ${it.roundToInt()} fps.",
                        "movx needs 240 fps slow motion. Record in the app, or in the phone's slow-motion mode.")
                }
            },
            QualityRule { f ->
                f.frames?.takeIf { it < p.minFrames }?.let {
                    Rejection("too_short", "The clip is too short ($it frames).", "Record from the start of the run-up until after release.")
                }
            },
            QualityRule { f ->
                if (f.peopleFound == false) Rejection("no_bowler", "No bowler was found in the clip.", "Film side-on with the whole bowler in frame.") else null
            },
            QualityRule { f ->
                val a = f.ahScore; val b = f.brScore
                if (a != null && b != null && (a < p.minScore || b < p.minScore)) {
                    Rejection("no_delivery", "No delivery was found in the clip.",
                        "Make sure the whole action, from arm horizontal to release, is in the recording.${f.normalSpeedHint}")
                } else null
            },
            QualityRule { f ->
                f.span?.takeIf { it < p.minSpan }?.let {
                    Rejection("not_slow_motion", "This clip doesn't look like 240 fps slow motion.",
                        "Arm horizontal to release lasts only $it frames here; at 240 fps it takes about 18 to 35. " +
                            "Record in the app or in the phone's slow-motion mode, and import the original file, " +
                            "not a WhatsApp or edited copy.")
                }
            },
            QualityRule { f ->
                f.armConfidence?.takeIf { it < p.minArmConf }?.let {
                    Rejection("arm_not_visible", "The bowling arm isn't clearly visible.", "Film from the bowling-arm side, side-on, in good light.")
                }
            },
        ))
    }
}
