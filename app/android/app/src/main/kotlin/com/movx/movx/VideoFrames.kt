package com.movx.movx

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Matrix
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.net.Uri
import java.io.File
import java.nio.ByteBuffer
import kotlin.math.max

/**
 * Reads a video's frames in order with MediaCodec, as upright ARGB bitmaps shrunk by a whole factor towards maxSide.
 * Sequential decoding is much faster than MediaMetadataRetriever seeking, and it doesn't depend on the
 * container's frame count, which is often wrong for slow-motion and shared clips.
 */
class VideoFrames(private val context: Context, private val uri: Uri, private val rotation: Int) {

    /**
     * Calls onFrame(index, bitmap, presentationTimeUs) for frames [start, end]; end = -1 means to the last frame.
     * Returns frames decoded.
     */
    fun decode(start: Int, end: Int, maxSide: Int, onFrame: (Int, Bitmap, Long) -> Unit): Int {
        val ex = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            ex.setDataSource(context, uri, null)
            val track = (0 until ex.trackCount).firstOrNull {
                ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
            } ?: throw IllegalStateException("No video track")
            ex.selectTrack(track)
            val fmt = ex.getTrackFormat(track)
            fmt.setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible)
            val c = MediaCodec.createDecoderByType(fmt.getString(MediaFormat.KEY_MIME)!!)
            codec = c
            c.configure(fmt, null, null, 0)
            c.start()
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var index = 0
            while (true) {
                if (!inputDone) {
                    val i = c.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val n = ex.readSampleData(c.getInputBuffer(i)!!, 0)
                        if (n < 0) {
                            c.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            c.queueInputBuffer(i, 0, n, ex.sampleTime, 0)
                            ex.advance()
                        }
                    }
                }
                val o = c.dequeueOutputBuffer(info, 10_000)
                if (o < 0) continue
                val eos = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                if (info.size > 0 || !eos) {
                    if (index >= start) c.getOutputImage(o)?.use { onFrame(index, upright(toBitmap(it, maxSide)), info.presentationTimeUs) }
                    index++
                }
                c.releaseOutputBuffer(o, false)
                if (eos || (end >= 0 && index > end)) break
            }
            return index
        } finally {
            runCatching { codec?.stop() }
            codec?.release()
            ex.release()
        }
    }

    /**
     * Copies the samples from the keyframe at or before [fromUs] through the end of the GOP holding [toUs]
     * into [out], without re-encoding. Returns the keyframe's time: frames before [fromUs] in the file
     * start there.
     */
    fun cut(fromUs: Long, toUs: Long, out: File): Long {
        val ex = MediaExtractor()
        val mux = MediaMuxer(out.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        try {
            ex.setDataSource(context, uri, null)
            val track = (0 until ex.trackCount).first {
                ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
            }
            ex.selectTrack(track)
            val fmt = ex.getTrackFormat(track)
            val t = mux.addTrack(fmt)
            mux.setOrientationHint(rotation)
            mux.start()
            ex.seekTo(fromUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val key = ex.sampleTime
            val size = if (fmt.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) fmt.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE) else 4 shl 20
            val buf = ByteBuffer.allocate(max(size, 1 shl 20))
            val info = MediaCodec.BufferInfo()
            while (true) {
                val n = ex.readSampleData(buf, 0)
                if (n < 0) break
                val sync = ex.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0
                if (sync && ex.sampleTime > toUs) break
                info.set(0, n, ex.sampleTime, if (sync) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                mux.writeSampleData(t, buf, info)
                ex.advance()
            }
            return key
        } finally {
            runCatching { mux.stop() }
            mux.release()
            ex.release()
        }
    }

    private fun upright(b: Bitmap): Bitmap {
        if (rotation % 360 == 0) return b
        val r = Bitmap.createBitmap(b, 0, 0, b.width, b.height, Matrix().apply { postRotate(rotation.toFloat()) }, true)
        b.recycle()
        return r
    }

    private var yBuf = ByteArray(0)
    private var uBuf = ByteArray(0)
    private var vBuf = ByteArray(0)
    private var argb = IntArray(0)

    /** YUV 4:2:0 (any strides) -> ARGB, shrunk by an integer factor with box averaging of luma. BT.601 limited range. */
    private fun toBitmap(img: Image, maxSide: Int): Bitmap {
        val crop = img.cropRect
        val w = crop.width()
        val h = crop.height()
        val f = max(1, max(w, h) / maxSide)                 // stays at least maxSide on the long side
        val ow = w / f
        val oh = h / f
        val (yp, up, vp) = img.planes
        yBuf = copy(yp.buffer, yBuf); uBuf = copy(up.buffer, uBuf); vBuf = copy(vp.buffer, vBuf)
        val yRow = yp.rowStride; val yPix = yp.pixelStride
        val cRow = up.rowStride; val cPix = up.pixelStride
        val vRow = vp.rowStride; val vPix = vp.pixelStride
        if (argb.size < ow * oh) argb = IntArray(ow * oh)
        val area = f * f
        for (oy in 0 until oh) {
            val y0 = crop.top + oy * f
            for (ox in 0 until ow) {
                val x0 = crop.left + ox * f
                var sum = 0
                for (dy in 0 until f) {
                    val row = (y0 + dy) * yRow
                    for (dx in 0 until f) sum += yBuf[row + (x0 + dx) * yPix].toInt() and 0xFF
                }
                val cx = (x0 + f / 2) / 2
                val cy = (y0 + f / 2) / 2
                val y = sum / area - 16
                val u = (uBuf[cy * cRow + cx * cPix].toInt() and 0xFF) - 128
                val v = (vBuf[cy * vRow + cx * vPix].toInt() and 0xFF) - 128
                val yy = 1192 * max(y, 0)
                val r = clamp((yy + 1634 * v) shr 10)
                val g = clamp((yy - 833 * v - 400 * u) shr 10)
                val b = clamp((yy + 2066 * u) shr 10)
                argb[oy * ow + ox] = (0xFF shl 24) or (r shl 16) or (g shl 8) or b
            }
        }
        return Bitmap.createBitmap(argb, 0, ow, ow, oh, Bitmap.Config.ARGB_8888)
    }

    private fun copy(src: java.nio.ByteBuffer, dst: ByteArray): ByteArray {
        val n = src.remaining()
        val out = if (dst.size >= n) dst else ByteArray(n)
        src.get(out, 0, n)
        return out
    }

    private fun clamp(x: Int) = if (x < 0) 0 else if (x > 255) 255 else x
}
