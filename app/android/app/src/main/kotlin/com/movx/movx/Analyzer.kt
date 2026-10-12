package com.movx.movx

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Matrix
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.SystemClock
import android.provider.OpenableColumns
import com.google.ai.edge.litert.Environment
import com.movx.movx.core.Features
import com.movx.movx.core.PoseDecode
import com.movx.movx.core.Tcn
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** A clip the app can't measure, with a reason and what to do about it (FR13). */
class Rejected(val reason: String, val fix: String) : Exception(reason)

class Cancelled : Exception("cancelled")

/**
 * The V1 two-pass pipeline, all on the phone:
 *  pass 1: small pose model on every frame -> bowler -> TCN -> rough AH/BR
 *  pass 2: big pose model on AH - 60 .. BR + 60 -> bowler -> TCN -> final AH/BR
 * Writes result.json and the window's frames (frames/00000.jpg ...) into outDir.
 */
class Analyzer(
    private val context: Context,
    private val pass1Model: String,
    private val pass2Model: String,
    private val progress: (stage: String, fraction: Double) -> Unit,
    private val cancelled: () -> Boolean,
) {
    private val env by lazy { Environment.create(context) }
    private val tcn by lazy { context.assets.open("models/tcn.bin").use { Tcn.load(it) } }

    fun analyze(uri: Uri, outDir: File): JSONObject {
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(context, uri)
            val total = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)?.toIntOrNull()
                ?: throw Rejected("This video's frames can't be read.", "Try exporting the clip again, or record it in the app.")
            val rotation = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            val durationMs = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0
            val captureFps = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_CAPTURE_FRAMERATE)?.toFloatOrNull()
            if (total < 60) throw Rejected("The clip is too short ($total frames).", "Record from the start of the run-up until after release.")

            // ---- pass 1
            val t0 = SystemClock.elapsedRealtime()
            val rough: FloatArray
            val pass1Acc: String
            PoseModel(context, env, "models/$pass1Model").use { m ->
                pass1Acc = m.accelerator
                rough = runPose(r, rotation, m, 0, total, "Finding the bowler", null)
            }
            val t1 = SystemClock.elapsedRealtime()
            progress("Finding the delivery", 0.0)
            val ev1 = events(rough, total)
                ?: throw Rejected("No bowler was found in the clip.", "Film side-on with the whole bowler in frame.")
            if (ev1.ahScore < MIN_SCORE || ev1.brScore < MIN_SCORE) {
                throw Rejected("No delivery was found in the clip.", "Make sure the whole action, from arm horizontal to release, is in the recording.")
            }
            val ws = max(0, ev1.ah - MARGIN)
            val we = min(total - 1, ev1.br + MARGIN)
            val n = we - ws + 1

            // ---- pass 2
            val framesDir = File(outDir, "frames").apply { mkdirs() }
            val fine: FloatArray
            val pass2Acc: String
            val size = IntArray(2)
            PoseModel(context, env, "models/$pass2Model").use { m ->
                pass2Acc = m.accelerator
                fine = runPose(r, rotation, m, ws, n, "Measuring the delivery", framesDir, size)
            }
            val t2 = SystemClock.elapsedRealtime()
            progress("Finding AH and BR", 0.0)
            val ev2 = events(fine, n) ?: throw Rejected("The bowler was lost during the delivery.", "Keep the whole bowler in frame.")
            val armConf = armVisibility(fine, n)
            if (armConf < MIN_ARM_CONF) {
                throw Rejected("The bowling arm isn't clearly visible.", "Film from the bowling-arm side, side-on, in good light.")
            }
            val t3 = SystemClock.elapsedRealtime()

            val kp = JSONArray()
            for (v in fine) kp.put(if (v.isNaN()) JSONObject.NULL else ((v * 10).roundToInt() / 10.0))
            val res = JSONObject()
                .put("version", 1)
                .put("id", outDir.name)
                .put("createdAt", System.currentTimeMillis())
                .put("source", displayName(uri))
                .put("frameCount", total)
                .put("durationMs", durationMs)
                .put("captureFps", captureFps ?: JSONObject.NULL)
                .put("width", size[0]).put("height", size[1])
                .put("windowStart", ws + 1).put("windowEnd", we + 1)
                .put("ah", ws + ev2.ah + 1).put("br", ws + ev2.br + 1)
                .put("ahScore", ev2.ahScore.toDouble()).put("brScore", ev2.brScore.toDouble())
                .put("ahSpread", ev2.ahSpread).put("brSpread", ev2.brSpread)
                .put("roughAh", ev1.ah + 1).put("roughBr", ev1.br + 1)
                .put("armVisibility", armConf)
                .put("pass1Model", pass1Model).put("pass2Model", pass2Model)
                .put("pass1Accelerator", pass1Acc).put("pass2Accelerator", pass2Acc)
                .put("pass1Ms", t1 - t0).put("pass2Ms", t2 - t1).put("tcnMs", t3 - t2)
                .put("keypoints", kp)
            File(outDir, "result.json").writeText(res.toString())
            return res
        } finally {
            r.release()
        }
    }

    private fun events(kpts: FloatArray, t: Int): Tcn.Events? {
        val any = (0 until t).any { !kpts[it * 51 + 33].isNaN() }      // left hip x present somewhere
        if (!any) return null
        return try {
            tcn.predict(Features.compute(kpts, t), t)
        } catch (e: IllegalArgumentException) {
            null
        }
    }

    /** Mean confidence of the right shoulder, elbow and wrist over the frames with a bowler. */
    private fun armVisibility(kpts: FloatArray, t: Int): Double {
        var s = 0.0
        var c = 0
        for (f in 0 until t) for (k in intArrayOf(6, 8, 10)) {
            val v = kpts[f * 51 + k * 3 + 2]
            if (!v.isNaN()) { s += v; c++ }
        }
        return if (c == 0) 0.0 else s / c
    }

    /** Runs a pose model over frames [start, start + count). Returns count x 17 x 3, NaN where nobody was found. */
    private fun runPose(
        r: MediaMetadataRetriever, rotation: Int, m: PoseModel, start: Int, count: Int,
        stage: String, saveDir: File?, size: IntArray? = null,
    ): FloatArray {
        val out = FloatArray(count * 51) { Float.NaN }
        val rawW = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
        val rawH = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
        val params = MediaMetadataRetriever.BitmapParams().apply { preferredConfig = Bitmap.Config.ARGB_8888 }
        var i = 0
        while (i < count) {
            if (cancelled()) throw Cancelled()
            val chunk = min(CHUNK, count - i)
            val frames = r.getFramesAtIndex(start + i, chunk, params)
            for ((j, raw) in frames.withIndex()) {
                val frame = upright(raw, rotation, rawW, rawH)
                size?.let { it[0] = frame.width; it[1] = frame.height }
                m.detect(frame).let(PoseDecode::largest)?.kpts?.copyInto(out, (i + j) * 51)
                if (saveDir != null) saveJpeg(frame, File(saveDir, "%05d.jpg".format(i + j)))
                if (frame !== raw) frame.recycle()
                raw.recycle()
            }
            i += chunk
            progress(stage, i.toDouble() / count)
        }
        return out
    }

    /**
     * The platform normally returns frames with the video's rotation applied. If a 90/270 degree video
     * comes back in its stored (unrotated) shape, rotate it here so poses are upright.
     */
    private fun upright(b: Bitmap, rotation: Int, rawW: Int, rawH: Int): Bitmap {
        if (rotation % 180 == 0 || rawW == rawH || b.width != rawW || b.height != rawH) return b
        return Bitmap.createBitmap(b, 0, 0, b.width, b.height, Matrix().apply { postRotate(rotation.toFloat()) }, true)
    }

    private fun saveJpeg(b: Bitmap, f: File) {
        val s = min(1f, SAVE_MAX / max(b.width, b.height).toFloat())
        val small = if (s < 1f) Bitmap.createScaledBitmap(b, (b.width * s).roundToInt(), (b.height * s).roundToInt(), true) else b
        FileOutputStream(f).use { small.compress(Bitmap.CompressFormat.JPEG, 88, it) }
        if (small !== b) small.recycle()
    }

    private fun displayName(uri: Uri): String {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) return it.getString(0) ?: "video"
        }
        return uri.lastPathSegment ?: "video"
    }

    companion object {
        const val MARGIN = 60
        const val CHUNK = 8
        const val SAVE_MAX = 1280
        const val MIN_SCORE = 0.2f
        const val MIN_ARM_CONF = 0.4
    }
}
