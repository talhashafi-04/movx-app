package com.movx.movx

import org.json.JSONObject
import java.io.DataOutputStream
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID

/**
 * Pass 2 on the movx cloud GPU: uploads the cut-out delivery window and gets back keypoints and AH/BR.
 * Network or server trouble surfaces as IOException so the caller can fall back to the phone.
 */
class CloudPass(private val baseUrl: String, private val key: String) {

    fun run(window: File, skip: Int, count: Int, progress: (Double) -> Unit, cancelled: () -> Boolean): JSONObject {
        val boundary = "movx" + UUID.randomUUID().toString().replace("-", "")
        val c = URL(baseUrl.trimEnd('/') + "/v1/window").openConnection() as HttpURLConnection
        try {
            c.requestMethod = "POST"
            c.doOutput = true
            c.connectTimeout = 15_000
            c.readTimeout = 600_000          // a cold start loads the model before answering
            c.setRequestProperty("X-Movx-Key", key)
            c.setRequestProperty("Content-Type", "multipart/form-data; boundary=$boundary")
            fun field(name: String, value: String) =
                "--$boundary\r\nContent-Disposition: form-data; name=\"$name\"\r\n\r\n$value\r\n"
            val head = field("skip", "$skip") + field("count", "$count") +
                "--$boundary\r\nContent-Disposition: form-data; name=\"video\"; filename=\"window.mp4\"\r\n" +
                "Content-Type: video/mp4\r\n\r\n"
            val tail = "\r\n--$boundary--\r\n"
            val total = head.length + window.length() + tail.length
            c.setFixedLengthStreamingMode(total)
            DataOutputStream(c.outputStream).use { out ->
                out.writeBytes(head)
                val buf = ByteArray(64 shl 10)
                var sent = 0L
                window.inputStream().use { input ->
                    while (true) {
                        if (cancelled()) throw Cancelled()
                        val n = input.read(buf)
                        if (n < 0) break
                        out.write(buf, 0, n)
                        sent += n
                        progress(sent.toDouble() / window.length())
                    }
                }
                out.writeBytes(tail)
            }
            val code = c.responseCode
            if (code != 200) {
                val msg = c.errorStream?.bufferedReader()?.readText().orEmpty().take(200)
                throw IOException("cloud returned $code $msg")
            }
            return JSONObject(c.inputStream.bufferedReader().readText())
        } finally {
            c.disconnect()
        }
    }
}
