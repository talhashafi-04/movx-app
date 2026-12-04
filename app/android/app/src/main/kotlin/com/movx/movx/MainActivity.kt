package com.movx.movx

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Bridge between the Flutter UI and the native pipeline.
 * Flutter -> native: pickVideo, recordVideo, analyze, cancel, analysesDir, device.
 * Native -> Flutter: progress, done, rejected, failed, cancelled.
 */
class MainActivity : FlutterActivity() {
    private lateinit var channel: MethodChannel
    private val ui = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    @Volatile private var cancel = false
    @Volatile private var running = false

    override fun onCreate(savedInstanceState: Bundle?) {
        // Keep the last crash so the next launch can show it on screen.
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, e ->
            runCatching { crashFile().writeText("${Build.MANUFACTURER} ${Build.MODEL}, Android ${Build.VERSION.RELEASE}, ${Build.SUPPORTED_ABIS.joinToString()}\n\n${e.stackTraceToString()}") }
            previous?.uncaughtException(thread, e)
        }
        super.onCreate(savedInstanceState)
    }

    private fun crashFile() = File(filesDir, "crash.txt")

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "movx/pipeline")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "analysesDir" -> result.success(analysesDir().absolutePath)
                "lastCrash" -> {
                    val f = crashFile()
                    result.success(if (f.exists()) f.readText().also { f.delete() } else null)
                }
                "device" -> result.success("${Build.MANUFACTURER} ${Build.MODEL}")
                "pickVideo" -> {
                    pending = result
                    startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE); type = "video/*"
                    }, PICK)
                }
                "recordVideo" -> {
                    pending = result
                    startActivityForResult(Intent(this, RecordActivity::class.java), RECORD)
                }
                "analyze" -> {
                    if (running) { result.error("busy", "An analysis is already running", null); return@setMethodCallHandler }
                    val uri = Uri.parse(call.argument<String>("uri")!!)
                    val pass2 = call.argument<String>("pass2Model") ?: DEFAULT_PASS2
                    // The app makes a unique id (UUIDv7) so two phones never collide (A1); the timestamp is a fallback.
                    val id = call.argument<String>("id") ?: SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
                    val meta = call.argument<Map<String, Any?>>("meta") ?: emptyMap()
                    result.success(id)
                    analyze(uri, id, pass2, meta)
                }
                "cancel" -> { cancel = true; result.success(null) }
                else -> result.notImplemented()
            }
        }
    }

    private fun analysesDir() = File(filesDir, "analyses").apply { mkdirs() }

    private fun send(method: String, args: Map<String, Any?>) = ui.post { channel.invokeMethod(method, args) }

    private fun analyze(uri: Uri, id: String, pass2: String, meta: Map<String, Any?>) {
        cancel = false
        running = true
        val out = File(analysesDir(), id).apply { mkdirs() }
        Thread {
            var lastSent = 0L
            val analyzer = Analyzer(this, PASS1, pass2, { stage, f ->
                val now = System.currentTimeMillis()
                if (now - lastSent > 150 || f >= 1.0) {
                    lastSent = now
                    send("progress", mapOf("id" to id, "stage" to stage, "fraction" to f))
                }
            }, { cancel })
            try {
                analyzer.analyze(uri, out, meta)
                send("done", mapOf("id" to id))
            } catch (e: Rejected) {
                out.deleteRecursively()
                send("rejected", mapOf("id" to id, "code" to e.code, "reason" to e.reason, "fix" to e.fix, "detail" to e.detail))
            } catch (e: Cancelled) {
                out.deleteRecursively()
                send("cancelled", mapOf("id" to id))
            } catch (t: Throwable) {
                out.deleteRecursively()
                send("failed", mapOf("id" to id, "message" to "${t.javaClass.simpleName}: ${t.message}"))
            } finally {
                running = false
            }
        }.start()
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        val r = pending ?: return
        pending = null
        if (requestCode == PICK || requestCode == RECORD) {
            r.success(if (resultCode == Activity.RESULT_OK) data?.data?.toString() else null)
        }
    }

    companion object {
        const val PICK = 1
        const val RECORD = 2
        const val PASS1 = "yolo26n-pose.tflite"
        const val DEFAULT_PASS2 = "yolo26x-pose_int8w.tflite"
    }
}
