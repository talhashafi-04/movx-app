package com.movx.movx

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import com.google.ai.edge.litert.Accelerator
import com.google.ai.edge.litert.CompiledModel
import com.google.ai.edge.litert.Environment
import com.movx.movx.core.PoseDecode
import kotlin.math.min

/** One YOLO26 pose model on LiteRT. Tries the GPU first and falls back to 4 CPU threads. */
class PoseModel(context: Context, env: Environment, val asset: String) : AutoCloseable {
    private var model: CompiledModel
    var accelerator: String
        private set
    private var inputs: List<com.google.ai.edge.litert.TensorBuffer>
    private var outputs: List<com.google.ai.edge.litert.TensorBuffer>
    val inputSize: Int
    private val outRows: Int
    private val outCols: Int
    private val boxed: Bitmap
    private val canvas: Canvas
    private val paint = Paint(Paint.FILTER_BITMAP_FLAG)
    private val pixels: IntArray
    private val input: FloatArray

    init {
        var m: CompiledModel? = null
        var acc = "CPU"
        try {
            m = CompiledModel.create(context.assets, asset, CompiledModel.Options(Accelerator.GPU, Accelerator.CPU), env)
            acc = "GPU"
        } catch (e: Exception) {
        }
        if (m == null) m = cpu(context, env)
        model = m
        accelerator = acc
        val inDims = model.getInputTensorType("args_0").layout?.dimensions ?: listOf(1, 3, 640, 640)
        val outDims = model.getOutputTensorType("output_0").layout?.dimensions ?: listOf(1, 56, 8400)
        inputSize = inDims[2]
        outRows = outDims[1]
        outCols = outDims[2]
        inputs = model.createInputBuffers()
        outputs = model.createOutputBuffers()
        boxed = Bitmap.createBitmap(inputSize, inputSize, Bitmap.Config.ARGB_8888)
        canvas = Canvas(boxed)
        pixels = IntArray(inputSize * inputSize)
        input = FloatArray(3 * inputSize * inputSize)
        if (accelerator == "GPU" && !selfTest(context)) {
            // Some GPU drivers run the model but return garbage. If the bundled test frame's bowler
            // isn't found, switch to the CPU.
            closeModel()
            model = cpu(context, env)
            accelerator = "CPU (GPU failed self-test)"
            inputs = model.createInputBuffers()
            outputs = model.createOutputBuffers()
        }
    }

    private fun cpu(context: Context, env: Environment) = CompiledModel.create(context.assets, asset,
        CompiledModel.Options(Accelerator.CPU).apply { cpuOptions = CompiledModel.CpuOptions(4, null, null) }, env)

    /** The bowler in assets/selftest.jpg (640x360) stands around x 150-290, y 115-355. */
    private fun selfTest(context: Context): Boolean = try {
        val b = context.assets.open("selftest.jpg").use { BitmapFactory.decodeStream(it) }
        val p = PoseDecode.largest(detect(b))
        b.recycle()
        p != null && p.score >= 0.5f && (p.x1 + p.x2) / 2 in 180f..260f && (p.y1 + p.y2) / 2 in 190f..280f
    } catch (e: Exception) {
        false
    }

    /** All people in the frame, in the frame's pixel coordinates. */
    fun detect(frame: Bitmap): List<PoseDecode.Person> {
        val lb = PoseDecode.Letterbox.of(frame.width, frame.height, inputSize)
        val w = Math.round(frame.width * lb.scale).toFloat()
        val h = Math.round(frame.height * lb.scale).toFloat()
        canvas.drawColor(Color.rgb(114, 114, 114))
        canvas.drawBitmap(frame, null, RectF(lb.padX, lb.padY, lb.padX + w, lb.padY + h), paint)
        boxed.getPixels(pixels, 0, inputSize, 0, 0, inputSize, inputSize)
        val plane = inputSize * inputSize
        for (k in 0 until plane) {                       // NCHW, RGB, 0..1
            val p = pixels[k]
            input[k] = ((p shr 16) and 0xFF) / 255f
            input[plane + k] = ((p shr 8) and 0xFF) / 255f
            input[2 * plane + k] = (p and 0xFF) / 255f
        }
        inputs[0].writeFloat(input)
        model.run(inputs, outputs)
        return PoseDecode.decode(outputs[0].readFloat(), outRows, outCols, lb)
    }

    override fun close() = closeModel()

    private fun closeModel() {
        inputs.forEach { it.close() }
        outputs.forEach { it.close() }
        model.close()
    }

    companion object {
        fun minDim(b: Bitmap) = min(b.width, b.height)
    }
}
