package com.movx.movx

import android.content.Context
import android.graphics.Bitmap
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
import java.io.IOException
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** A clip the app can't measure, with a reason and what to do about it (FR13). */
class Rejected(val reason: String, val fix: String, val detail: String? = null) : Exception(reason)

class Cancelled : Exception("cancelled")

/**
 * The V1 two-pass pipeline, all on the phone:
 *  pass 1: small pose model on every frame -> bowler -> TCN -> rough AH/BR
 *  pass 2: big pose model on AH - 60 .. BR + 60 -> bowler -> TCN -> final AH/BR
 *          (pass2Model "cloud": the window is cut out and measured on the movx cloud GPU,
 *           falling back to the phone's accurate model if the cloud can't be reached)
 * Writes result.json and the window's frames (frames/00000.jpg ...) into outDir.
 */
class Analyzer(
    private val context: Context,
    private val pass1Model: String,
    private val pass2Model: String,
    private val cloud: CloudPass?,
    private val progress: (stage: String, fraction: Double) -> Unit,
    private val cancelled: () -> Boolean,
) {
    private val env by lazy { Environment.create(context) }
    private val tcn by lazy { context.assets.open("models/tcn.bin").use { Tcn.load(it) } }

    fun analyze(uri: Uri, outDir: File): JSONObject {
        val r = MediaMetadataRetriever()
        val rotation: Int
        val durationMs: Long
        val captureFps: Float?
        val estimate: Int
        try {
            r.setDataSource(context, uri)
            rotation = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            durationMs = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0
            captureFps = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_CAPTURE_FRAMERATE)?.toFloatOrNull()
            estimate = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)?.toIntOrNull()
                ?: (durationMs * 30 / 1000).toInt()
        } catch (e: Exception) {
            throw Rejected("This video can't be opened.", "Try exporting the clip again as MP4, or record it in the app.")
        } finally {
            r.release()
        }
        val video = VideoFrames(context, uri, rotation)

        // ---- pass 1: every frame, small
        val t0 = SystemClock.elapsedRealtime()
        val roughList = ArrayList<FloatArray>()
        val pts = ArrayList<Long>()
        val pass1Acc: String
        var people1 = 0
        var size1 = ""
        PoseModel(context, env, "models/$pass1Model").use { m ->
            pass1Acc = m.accelerator
            video.decode(0, -1, PASS1_SIDE) { i, frame, ptsUs ->
                if (cancelled()) throw Cancelled()
                pts.add(ptsUs)
                if (i == 0) size1 = "${frame.width}x${frame.height}"
                val k = FloatArray(51) { Float.NaN }
                m.detect(frame).let(PoseDecode::largest)?.let { people1++; it.kpts.copyInto(k) }
                roughList.add(k)
                frame.recycle()
                if (i % 8 == 0) progress("Finding the bowler", min(0.99, i.toDouble() / max(estimate, 1)))
            }
        }
        val total = roughList.size
        val rough = FloatArray(total * 51).also { a -> roughList.forEachIndexed { i, k -> k.copyInto(a, i * 51) } }
        val diag = "Read $total frames ($size1, rotation $rotation). Person found in $people1. Model on $pass1Acc."
        if (total < 60) throw Rejected("The clip is too short ($total frames).", "Record from the start of the run-up until after release.", diag)
        val t1 = SystemClock.elapsedRealtime()
        progress("Finding the delivery", 0.0)
        val ev1 = events(rough, total)
            ?: throw Rejected("No bowler was found in the clip.", "Film side-on with the whole bowler in frame.", diag)
        if (ev1.ahScore < MIN_SCORE || ev1.brScore < MIN_SCORE) {
            throw Rejected("No delivery was found in the clip.",
                "Make sure the whole action, from arm horizontal to release, is in the recording.", diag)
        }
        val ws = max(0, ev1.ah - MARGIN)
        val we = min(total - 1, ev1.br + MARGIN)

        // ---- pass 2: the delivery window, chosen model, frames saved for replay
        val framesDir = File(outDir, "frames").apply { mkdirs() }
        val fine = FloatArray((we - ws + 1) * 51) { Float.NaN }
        var n = 0
        var pass2Acc: String
        var usedModel = pass2Model
        var cloudEv: Tcn.Events? = null
        var cloudNote: String? = null
        val size = IntArray(2)
        if (pass2Model == CLOUD) {
            try {
                val c = cloud ?: throw IOException("no cloud configured in this build")
                val r = cloudPass(c, video, pts, ws, we, outDir)
                if (r.has("rejected")) r.getJSONObject("rejected").let {
                    throw Rejected(it.getString("reason"), it.getString("fix"), diag + " Measured on the cloud GPU.")
                }
                val frames = r.getInt("frames")
                val kp = r.getJSONArray("keypoints")
                for (idx in 0 until min(kp.length(), fine.size)) if (!kp.isNull(idx)) fine[idx] = kp.getDouble(idx).toFloat()
                cloudEv = Tcn.Events(r.getInt("ah"), r.getInt("br"),
                    r.getDouble("ahScore").toFloat(), r.getDouble("brScore").toFloat(),
                    r.getDouble("ahSpread").toInt(), r.getDouble("brSpread").toInt())
                // keypoints come in the server's full-resolution pixels; rescaled below to the saved frames
                size[0] = r.getInt("width"); size[1] = r.getInt("height")
                n = min(frames, we - ws + 1)
                usedModel = r.optString("model", "cloud")
                pass2Acc = "cloud GPU"
            } catch (e: IOException) {
                cloudNote = "Cloud unreachable (${e.message}); measured on the phone instead."
                usedModel = FALLBACK
                pass2Acc = ""
            }
        } else pass2Acc = ""

        if (cloudEv != null) {
            // keypoints are in; decode the window only to save the replay frames
            val srcW = size[0].toFloat(); val srcH = size[1].toFloat()
            var saved = 0
            video.decode(ws, ws + n - 1, SAVE_MAX) { i, frame, _ ->
                if (cancelled()) throw Cancelled()
                val j = i - ws
                if (j == 0) { size[0] = frame.width; size[1] = frame.height }
                saveJpeg(frame, File(framesDir, "%05d.jpg".format(j)))
                frame.recycle()
                saved = j + 1
                progress("Saving the replay", saved.toDouble() / n)
            }
            val sx = size[0] / srcW; val sy = size[1] / srcH
            for (f in 0 until n) for (k in 0 until 17) {
                val o = f * 51 + k * 3
                fine[o] *= sx; fine[o + 1] *= sy
            }
            n = min(n, saved)
        } else {
            PoseModel(context, env, "models/$usedModel").use { m ->
                pass2Acc = m.accelerator
                video.decode(ws, we, SAVE_MAX) { i, frame, _ ->
                    if (cancelled()) throw Cancelled()
                    val j = i - ws
                    size[0] = frame.width; size[1] = frame.height
                    m.detect(frame).let(PoseDecode::largest)?.kpts?.copyInto(fine, j * 51)
                    saveJpeg(frame, File(framesDir, "%05d.jpg".format(j)))
                    frame.recycle()
                    n = j + 1
                    progress("Measuring the delivery", n.toDouble() / (we - ws + 1))
                }
            }
        }
        val t2 = SystemClock.elapsedRealtime()
        progress("Finding AH and BR", 0.0)
        val ev2 = cloudEv ?: (if (n > 0) events(fine, n) else null)
            ?: throw Rejected("The bowler was lost during the delivery.", "Keep the whole bowler in frame.", diag)
        val armConf = armVisibility(fine, n)
        if (armConf < MIN_ARM_CONF) {
            throw Rejected("The bowling arm isn't clearly visible.", "Film from the bowling-arm side, side-on, in good light.", diag)
        }
        val t3 = SystemClock.elapsedRealtime()

        val kp = JSONArray()
        for (idx in 0 until n * 51) fine[idx].let { kp.put(if (it.isNaN()) JSONObject.NULL else ((it * 10).roundToInt() / 10.0)) }
        val res = JSONObject()
            .put("version", 1)
            .put("id", outDir.name)
            .put("createdAt", System.currentTimeMillis())
            .put("source", displayName(uri))
            .put("frameCount", total)
            .put("durationMs", durationMs)
            .put("captureFps", captureFps ?: JSONObject.NULL)
            .put("width", size[0]).put("height", size[1])
            .put("windowStart", ws + 1).put("windowEnd", ws + n)
            .put("ah", ws + ev2.ah + 1).put("br", ws + ev2.br + 1)
            .put("ahScore", ev2.ahScore.toDouble()).put("brScore", ev2.brScore.toDouble())
            .put("ahSpread", ev2.ahSpread).put("brSpread", ev2.brSpread)
            .put("roughAh", ev1.ah + 1).put("roughBr", ev1.br + 1)
            .put("armVisibility", armConf)
            .put("pass1Model", pass1Model).put("pass2Model", usedModel)
            .put("cloudNote", cloudNote ?: JSONObject.NULL)
            .put("pass1Accelerator", pass1Acc).put("pass2Accelerator", pass2Acc)
            .put("pass1Ms", t1 - t0).put("pass2Ms", t2 - t1).put("tcnMs", t3 - t2)
            .put("keypoints", kp)
        File(outDir, "result.json").writeText(res.toString())
        return res
    }

    /** Cuts frames [ws]..[we] out of the clip without re-encoding and measures them on the cloud GPU. */
    private fun cloudPass(c: CloudPass, video: VideoFrames, pts: List<Long>, ws: Int, we: Int, outDir: File): JSONObject {
        progress("Uploading the delivery", 0.0)
        val cut = File(outDir, "window.mp4")
        try {
            val key = video.cut(pts[ws], pts[we], cut)
            val skip = (0 until ws).count { pts[it] >= key }      // frames between the keyframe and ws
            return c.run(cut, skip, we - ws + 1, {
                if (it < 1.0) progress("Uploading the delivery", it) else progress("Measuring on the cloud GPU", 0.5)
            }, cancelled).also {
                progress("Measuring on the cloud GPU", 1.0)
            }
        } finally {
            cut.delete()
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
        const val PASS1_SIDE = 640
        const val SAVE_MAX = 1280
        const val MIN_SCORE = 0.2f
        const val MIN_ARM_CONF = 0.4
        const val CLOUD = "cloud"
        const val FALLBACK = "yolo26x-pose_int8w.tflite"
    }
}
