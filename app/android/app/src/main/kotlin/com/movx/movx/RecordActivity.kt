package com.movx.movx

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraConstrainedHighSpeedCaptureSession
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.MediaRecorder
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.util.Range
import android.util.Size
import android.view.Gravity
import android.view.Surface
import android.view.TextureView
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.TextView
import java.io.File

/**
 * In-app recording at 240 fps (FR1) with a start/stop button, using Camera2's constrained
 * high-speed session. Exposure and white balance are locked once recording starts.
 * Returns the recorded file's Uri, or RESULT_CANCELED.
 */
class RecordActivity : Activity() {
    private lateinit var texture: TextureView
    private lateinit var button: Button
    private lateinit var status: TextView
    private val thread = HandlerThread("camera").apply { start() }
    private val bg = Handler(thread.looper)
    private var camera: CameraDevice? = null
    private var session: CameraConstrainedHighSpeedCaptureSession? = null
    private var recorder: MediaRecorder? = null
    private var previewSurface: Surface? = null
    private var file: File? = null
    private var size = Size(1920, 1080)
    private var fps = 240
    private var recording = false
    private var startedAt = 0L

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        texture = TextureView(this)
        status = TextView(this).apply { setTextColor(Color.WHITE); textSize = 15f; setPadding(32, 48, 32, 16) }
        button = Button(this).apply { text = "Start"; textSize = 18f; setOnClickListener { toggle() } }
        setContentView(FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(texture, FrameLayout.LayoutParams(-1, -1))
            addView(status, FrameLayout.LayoutParams(-1, -2, Gravity.TOP))
            addView(button, FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply { bottomMargin = 64 })
        })
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.CAMERA), 1)
        } else start()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) start() else finish()
    }

    private fun start() {
        if (texture.isAvailable) openCamera()
        else texture.surfaceTextureListener = object : TextureView.SurfaceTextureListener {
            override fun onSurfaceTextureAvailable(st: SurfaceTexture, w: Int, h: Int) = openCamera()
            override fun onSurfaceTextureSizeChanged(st: SurfaceTexture, w: Int, h: Int) {}
            override fun onSurfaceTextureDestroyed(st: SurfaceTexture) = true
            override fun onSurfaceTextureUpdated(st: SurfaceTexture) {}
        }
    }

    @SuppressLint("MissingPermission")
    private fun openCamera() {
        val cm = getSystemService(CAMERA_SERVICE) as CameraManager
        val id = cm.cameraIdList.firstOrNull { id ->
            val c = cm.getCameraCharacteristics(id)
            c.get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_BACK &&
                c.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES)!!
                    .contains(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES_CONSTRAINED_HIGH_SPEED_VIDEO)
        }
        if (id == null) {
            status.text = "This phone's camera API doesn't offer high-speed video. Record with the phone's slow-motion mode and import the clip instead."
            button.isEnabled = false
            return
        }
        val map = cm.getCameraCharacteristics(id).get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)!!
        val sizes = map.highSpeedVideoSizes.filter { s -> map.getHighSpeedVideoFpsRangesFor(s).any { it.upper >= 240 } }
        size = sizes.firstOrNull { it.width == 1920 && it.height == 1080 } ?: sizes.maxByOrNull { it.width * it.height }
            ?: map.highSpeedVideoSizes.maxBy { it.width * it.height }
        fps = map.getHighSpeedVideoFpsRangesFor(size).maxOf { it.upper }.coerceAtMost(240)
        status.text = "Side-on, whole bowler in frame. ${size.width}x${size.height} at $fps fps." +
            if (fps < 240) "\nThis camera tops out at $fps fps; AH and BR may be less exact." else ""
        cm.openCamera(id, object : CameraDevice.StateCallback() {
            override fun onOpened(c: CameraDevice) { camera = c; createSession() }
            override fun onDisconnected(c: CameraDevice) { c.close() }
            override fun onError(c: CameraDevice, e: Int) { c.close(); runOnUiThread { status.text = "Camera error $e" } }
        }, bg)
    }

    private fun prepareRecorder(): MediaRecorder {
        val dir = File(filesDir, "recordings").apply { mkdirs() }
        file = File(dir, "rec_${System.currentTimeMillis()}.mp4")
        // MediaRecorder(Context) only exists from Android 12.
        val r = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(this) else @Suppress("DEPRECATION") MediaRecorder()
        return r.apply {
            setVideoSource(MediaRecorder.VideoSource.SURFACE)
            setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            setOutputFile(file!!.absolutePath)
            setVideoEncoder(MediaRecorder.VideoEncoder.H264)
            setVideoSize(size.width, size.height)
            setVideoFrameRate(fps)
            setCaptureRate(fps.toDouble())
            setVideoEncodingBitRate(if (size.width >= 1920) 80_000_000 else 40_000_000)
            setOrientationHint(90)
            prepare()
        }
    }

    private fun createSession() {
        val st = texture.surfaceTexture!!.apply { setDefaultBufferSize(size.width, size.height) }
        val preview = Surface(st).also { previewSurface = it }
        val rec = prepareRecorder().also { recorder = it }
        camera!!.createConstrainedHighSpeedCaptureSession(listOf(preview, rec.surface), object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(s: CameraCaptureSession) {
                session = s as CameraConstrainedHighSpeedCaptureSession
                repeat(preview, rec.surface, lock = false)
            }
            override fun onConfigureFailed(s: CameraCaptureSession) { runOnUiThread { status.text = "Couldn't start the high-speed camera." } }
        }, bg)
    }

    private fun repeat(preview: Surface, rec: Surface, lock: Boolean) {
        val s = session ?: return
        val req = camera!!.createCaptureRequest(CameraDevice.TEMPLATE_RECORD).apply {
            addTarget(preview); addTarget(rec)
            set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, Range(fps, fps))
            set(CaptureRequest.CONTROL_AE_LOCK, lock)
            set(CaptureRequest.CONTROL_AWB_LOCK, lock)
        }.build()
        s.setRepeatingBurst(s.createHighSpeedRequestList(req), null, bg)
    }

    private fun toggle() {
        val rec = recorder ?: return
        if (!recording) {
            rec.start()
            recording = true
            startedAt = SystemClock.elapsedRealtime()
            button.text = "Stop"
            previewSurface?.let { repeat(it, rec.surface, lock = true) }
            tick()
        } else {
            recording = false
            button.isEnabled = false
            try { session?.stopRepeating() } catch (_: Exception) {}
            try { rec.stop() } catch (e: RuntimeException) { file?.delete(); file = null }
            setResult(if (file != null) RESULT_OK else RESULT_CANCELED, file?.let { Intent().setData(Uri.fromFile(it)) })
            finish()
        }
    }

    private fun tick() {
        if (!recording) return
        status.text = "Recording %.1f s".format((SystemClock.elapsedRealtime() - startedAt) / 1000.0)
        status.postDelayed({ tick() }, 100)
    }

    override fun onDestroy() {
        super.onDestroy()
        try { session?.close() } catch (_: Exception) {}
        camera?.close()
        recorder?.release()
        thread.quitSafely()
    }
}
