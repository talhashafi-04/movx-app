package com.movx.movx

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.SystemClock
import android.provider.OpenableColumns
import com.google.ai.edge.litert.Environment
import com.movx.movx.core.Features
import com.movx.movx.core.ClipCheck
import com.movx.movx.core.PoseDecode
import com.movx.movx.core.Tcn
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** A clip the app can't measure (FR13). [code] is from the fixed catalogue in the app (reasons.dart, FR-M5-05). */
class Rejected(val code: String, val reason: String, val fix: String, val detail: String? = null) : Exception(reason)

class Cancelled : Exception("cancelled")

/** Writes to a temp file, flushes it to disk, then renames it over [f], so a kill never leaves half a file (NFR-R4). */
fun writeAtomic(f: File, text: String) {
    val tmp = File(f.parentFile, f.name + ".tmp")
    FileOutputStream(tmp).use { it.write(text.toByteArray()); it.fd.sync() }
    if (!tmp.renameTo(f)) { f.delete(); check(tmp.renameTo(f)) { "can't save ${f.name}" } }
}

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

    // Quality gates from the versioned screening policy the app passes in (FR-M5-07); defaults match policy 0.
    private var minScore = MIN_SCORE
    private var minArmConf = MIN_ARM_CONF
    private var minFps = MIN_FPS
    private var minSpan = MIN_SPAN

    private fun readPolicy(meta: Map<String, Any?>) {
        val p = meta["policy"] as? Map<*, *> ?: return
        (p["rejectScore"] as? Number)?.let { minScore = it.toFloat() }
        (p["minArmConf"] as? Number)?.let { minArmConf = it.toDouble() }
        (p["minFps"] as? Number)?.let { minFps = it.toFloat() }
        (p["minSpan"] as? Number)?.let { minSpan = it.toInt() }
    }
    private val tcn by lazy { context.assets.open("models/tcn.bin").use { Tcn.load(it) } }

    /**
     * The quick clip check (UX add, F arm check): metadata and the small pose model on 12 frames spread over
     * the clip, in a few seconds, so a coach hears about a wrong frame rate, a short clip, no bowler or the
     * wrong side before the full analysis. Returns facts only; the app applies the policy.
     */
    fun quickCheck(uri: Uri): Map<String, Any?> {
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(context, uri)
        } catch (e: Exception) {
            r.release()
            return mapOf("ok" to false, "code" to "cant_open")
        }
        try {
            val rotation = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            val durationMs = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0
            val captureFps = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_CAPTURE_FRAMERATE)?.toFloatOrNull()?.takeIf { it > 0f }
            val frames = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)?.toIntOrNull()
            val samples = ArrayList<FloatArray>()
            PoseModel(context, env, "models/$pass1Model").use { m ->
                for (i in 0 until 12) {
                    val t = durationMs * 1000 * (i + 1) / 13
                    val b = r.getScaledFrameAtTime(t, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, PASS1_SIDE, PASS1_SIDE) ?: continue
                    val up = if (rotation % 360 == 0) b else android.graphics.Bitmap.createBitmap(
                        b, 0, 0, b.width, b.height, android.graphics.Matrix().apply { postRotate(rotation.toFloat()) }, true)
                    val k = FloatArray(51) { Float.NaN }
                    m.detect(up).let(PoseDecode::largest)?.kpts?.copyInto(k)
                    samples.add(k)
                    if (up !== b) up.recycle()
                    b.recycle()
                }
            }
            return mapOf(
                "ok" to true,
                "durationMs" to durationMs,
                "captureFps" to captureFps?.toDouble(),
                "playFps" to if (frames != null && durationMs > 0) frames * 1000.0 / durationMs else null,
                "frames" to frames,
                "bowlerFound" to ClipCheck.bowlerFound(samples),
                "nearArm" to ClipCheck.nearArm(samples),
            )
        } finally {
            r.release()
        }
    }

    /** [meta] (coach, bowler, session, thresholds, app version) is written into result.json with the
     *  measurement, so a delivery is never saved without its owner (A3). */
    fun analyze(uri: Uri, outDir: File, meta: Map<String, Any?> = emptyMap()): JSONObject {
        readPolicy(meta)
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
            throw Rejected("cant_open", "This video can't be opened.", "Try exporting the clip again as MP4, or record it in the app.")
        } finally {
            r.release()
        }
        // A slow-motion tag below 100 fps means the camera really filmed at that rate (FR4).
        val tagged = captureFps?.takeIf { it > 0f }
        if (tagged != null && tagged < minFps) {
            throw Rejected("low_capture_fps", "This clip was filmed at ${tagged.roundToInt()} fps.",
                "movx needs 240 fps slow motion. Record in the app, or in the phone's slow-motion mode.")
        }
        val video = VideoFrames(context, uri, rotation)

        // ---- pass 1: every frame, small
        val t0 = SystemClock.elapsedRealtime()
        val roughList = ArrayList<FloatArray>()
        val pass1Acc: String
        var people1 = 0
        var size1 = ""
        PoseModel(context, env, "models/$pass1Model").use { m ->
            pass1Acc = m.accelerator
            video.decode(0, -1, PASS1_SIDE) { i, frame ->
                if (cancelled()) throw Cancelled()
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
        val playFps = if (durationMs > 0) total * 1000f / durationMs else 0f
        // Known capture rate: the slow-motion tag (in-app and most phone slow-motion files), or a file that
        // plays at a high rate. A slow-motion clip re-shared at 30 fps (WhatsApp, editors) has neither, so its
        // rate is judged from the delivery itself below.
        val knownFps: Float? = tagged ?: playFps.takeIf { it >= minFps }
        val fpsNote = "Plays at ${playFps.roundToInt()} fps, " +
            (if (tagged != null) "tagged ${tagged.roundToInt()} fps." else "no slow-motion tag.")
        val diag = "Read $total frames ($size1, rotation $rotation). Person found in $people1. Model on $pass1Acc. $fpsNote"
        val normalSpeed = if (knownFps == null)
            " It plays at ${playFps.roundToInt()} fps with no slow-motion tag: if it was filmed at normal speed, movx can't measure it." else ""
        if (total < 60) throw Rejected("too_short", "The clip is too short ($total frames).", "Record from the start of the run-up until after release.", diag)
        val t1 = SystemClock.elapsedRealtime()
        progress("Finding the delivery", 0.0)
        val ev1 = events(rough, total)
            ?: throw Rejected("no_bowler", "No bowler was found in the clip.", "Film side-on with the whole bowler in frame.", diag)
        if (ev1.ahScore < minScore || ev1.brScore < minScore) {
            throw Rejected("no_delivery", "No delivery was found in the clip.",
                "Make sure the whole action, from arm horizontal to release, is in the recording.$normalSpeed", diag)
        }
        checkSpan(ev1.br - ev1.ah, diag)
        val ws = max(0, ev1.ah - MARGIN)
        val we = min(total - 1, ev1.br + MARGIN)

        // ---- pass 2: the delivery window, chosen model, frames saved for replay
        val framesDir = File(outDir, "frames").apply { mkdirs() }
        val fine = FloatArray((we - ws + 1) * 51) { Float.NaN }
        var n = 0
        val pass2Acc: String
        val size = IntArray(2)
        PoseModel(context, env, "models/$pass2Model").use { m ->
            pass2Acc = m.accelerator
            video.decode(ws, we, SAVE_MAX) { i, frame ->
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
        val t2 = SystemClock.elapsedRealtime()
        progress("Finding AH and BR", 0.0)
        val ev2 = (if (n > 0) events(fine, n) else null)
            ?: throw Rejected("bowler_lost", "The bowler was lost during the delivery.", "Keep the whole bowler in frame.", diag)
        checkSpan(ev2.br - ev2.ah, diag)
        val armConf = armVisibility(fine, n)
        if (armConf < minArmConf) {
            throw Rejected("arm_not_visible", "The bowling arm isn't clearly visible.", "Film from the bowling-arm side, side-on, in good light.", diag)
        }
        val t3 = SystemClock.elapsedRealtime()

        val kp = JSONArray()
        for (idx in 0 until n * 51) fine[idx].let { kp.put(if (it.isNaN()) JSONObject.NULL else ((it * 10).roundToInt() / 10.0)) }
        val res = JSONObject()
            .put("version", 2)
            .put("id", outDir.name)
            .put("createdAt", System.currentTimeMillis())
            .put("source", displayName(uri))
            .put("frameCount", total)
            .put("durationMs", durationMs)
            .put("captureFps", captureFps ?: JSONObject.NULL)
            .put("playFps", (playFps * 100).roundToInt() / 100.0)
            .put("fps", (knownFps ?: 240f).toDouble())
            .put("fpsAssumed", knownFps == null)
            .put("width", size[0]).put("height", size[1])
            .put("windowStart", ws + 1).put("windowEnd", ws + n)
            .put("ah", ws + ev2.ah + 1).put("br", ws + ev2.br + 1)
            .put("ahScore", ev2.ahScore.toDouble()).put("brScore", ev2.brScore.toDouble())
            .put("ahSpread", ev2.ahSpread).put("brSpread", ev2.brSpread)
            .put("roughAh", ev1.ah + 1).put("roughBr", ev1.br + 1)
            .put("armVisibility", armConf)
            .put("pass1Model", pass1Model).put("pass2Model", pass2Model)
            .put("pass1Accelerator", pass1Acc).put("pass2Accelerator", pass2Acc)
            .put("pass1Ms", t1 - t0).put("pass2Ms", t2 - t1).put("tcnMs", t3 - t2)
            .put("keypoints", kp)
            .put("models", JSONObject(modelHashes(listOf(pass1Model, pass2Model, "tcn.bin"))))
        for ((k, v) in meta) if (!res.has(k)) res.put(k, JSONObject.wrap(v) ?: JSONObject.NULL)
        writeAtomic(File(outDir, "result.json"), res.toString())
        return res
    }

    /**
     * Arm horizontal to release takes 18 to 35 frames at 240 fps on the 84 labelled clips. A clip filmed at
     * 60 fps or slower gives 9 or fewer, and the event model still answers with moderate confidence, so
     * a short span is the reliable sign of a normal-speed clip.
     */
    private fun checkSpan(span: Int, diag: String) {
        if (span < minSpan) {
            throw Rejected("not_slow_motion", "This clip doesn't look like 240 fps slow motion.",
                "Arm horizontal to release lasts only $span frames here; at 240 fps it takes about 18 to 35. " +
                    "Record in the app or in the phone's slow-motion mode, and import the original file, " +
                    "not a WhatsApp or edited copy.", diag)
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

    /** SHA-256 of each model file, so a result names the exact weights it came from (FR-M13-03). */
    private fun modelHashes(names: List<String>): Map<String, String> = names.associateWith { name ->
        hashes.getOrPut(name) {
            val md = MessageDigest.getInstance("SHA-256")
            context.assets.open("models/$name").use { inp ->
                val buf = ByteArray(1 shl 16)
                while (true) { val r = inp.read(buf); if (r < 0) break; md.update(buf, 0, r) }
            }
            md.digest().joinToString("") { "%02x".format(it) }
        }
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
        private val hashes = mutableMapOf<String, String>()
        const val MARGIN = 60
        const val PASS1_SIDE = 640
        const val SAVE_MAX = 1280
        const val MIN_SCORE = 0.2f
        const val MIN_ARM_CONF = 0.4
        const val MIN_FPS = 100f
        const val MIN_SPAN = 12
    }
}
