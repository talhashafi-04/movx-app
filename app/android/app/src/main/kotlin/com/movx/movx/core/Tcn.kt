package com.movx.movx.core

import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min



/**
 * The AH/BR event TCN ensemble from src/event_tcn.py, run in plain Kotlin.
 * Weights come from tcn.bin (written by export_tcn.py, BatchNorm folded into conv1).
 */
class Tcn private constructor(private val models: List<Weights>, val nIn: Int, private val ch: Int) {

    private class Weights(
        val inpW: FloatArray, val inpB: FloatArray,
        val c1W: List<FloatArray>, val c1B: List<FloatArray>,
        val c2W: List<FloatArray>, val c2B: List<FloatArray>,
        val outW: FloatArray, val outB: FloatArray,
    )

    data class Events(
        /** 0-based frame indexes in the sequence that was passed in. */
        val ah: Int, val br: Int,
        /** Peak ensemble probability at each event, 0..1. */
        val ahScore: Float, val brScore: Float,
        /** Spread (max - min) of the individual models' frames, in frames. */
        val ahSpread: Int, val brSpread: Int,
    )

    /** features: T x nIn row-major. Returns per-model probabilities [model][2][T]. */
    fun probabilitiesPerModel(features: FloatArray, t: Int): List<Array<FloatArray>> = models.map { run(it, features, t) }

    fun predict(features: FloatArray, t: Int): Events {
        val per = probabilitiesPerModel(features, t)
        val p = Array(2) { e -> FloatArray(t) { i -> (per.sumOf { it[e][i].toDouble() } / per.size).toFloat() } }
        val (ah, br) = decode(p)
        val single = per.map { decode(it) }
        val ahs = single.map { it.first }
        val brs = single.map { it.second }
        return Events(ah, br, p[0][ah], p[1][br], ahs.max() - ahs.min(), brs.max() - brs.min())
    }

    private fun run(w: Weights, x: FloatArray, t: Int): Array<FloatArray> {
        var h = FloatArray(ch * t)                                  // channel-major [ch][t]
        for (c in 0 until ch) {
            val b = w.inpB[c]
            for (i in 0 until t) {
                var s = b
                val xo = i * nIn
                val wo = c * nIn
                for (k in 0 until nIn) s += w.inpW[wo + k] * x[xo + k]
                h[c * t + i] = s
            }
        }
        val tmp = FloatArray(ch * t)
        for ((blk, d) in DILATIONS.withIndex()) {
            val w1 = w.c1W[blk]; val b1 = w.c1B[blk]; val w2 = w.c2W[blk]; val b2 = w.c2B[blk]
            for (o in 0 until ch) {                                 // dilated conv, k=3, zero padding d, folded BN, ReLU
                for (i in 0 until t) {
                    var s = b1[o]
                    for (c in 0 until ch) {
                        val wo = (o * ch + c) * 3
                        val ho = c * t
                        val l = i - d
                        val r = i + d
                        if (l >= 0) s += w1[wo] * h[ho + l]
                        s += w1[wo + 1] * h[ho + i]
                        if (r < t) s += w1[wo + 2] * h[ho + r]
                    }
                    tmp[o * t + i] = if (s > 0f) s else 0f
                }
            }
            val next = FloatArray(ch * t)
            for (o in 0 until ch) for (i in 0 until t) {           // 1x1 conv + residual
                var s = b2[o]
                for (c in 0 until ch) s += w2[o * ch + c] * tmp[c * t + i]
                next[o * t + i] = h[o * t + i] + s
            }
            h = next
        }
        return Array(2) { e ->
            FloatArray(t) { i ->
                var s = w.outB[e]
                for (c in 0 until ch) s += w.outW[e * ch + c] * h[c * t + i]
                (1.0 / (1.0 + exp(-s.toDouble()))).toFloat()
            }
        }
    }

    companion object {
        private val DILATIONS = intArrayOf(1, 2, 4, 8, 16)

        fun load(input: InputStream): Tcn {
            val bb = ByteBuffer.wrap(input.readBytes()).order(ByteOrder.LITTLE_ENDIAN)
            require(bb.int == 0x4D4F5654) { "not a tcn.bin file" }
            val nModels = bb.int
            val nIn = bb.int
            val ch = bb.int
            fun read(n: Int) = FloatArray(n) { bb.float }
            val models = List(nModels) {
                val inpW = read(ch * nIn); val inpB = read(ch)
                val c1W = ArrayList<FloatArray>(); val c1B = ArrayList<FloatArray>()
                val c2W = ArrayList<FloatArray>(); val c2B = ArrayList<FloatArray>()
                repeat(DILATIONS.size) {
                    c1W.add(read(ch * ch * 3)); c1B.add(read(ch)); c2W.add(read(ch * ch)); c2B.add(read(ch))
                }
                Weights(inpW, inpB, c1W, c1B, c2W, c2B, read(2 * ch), read(2))
            }
            return Tcn(models, nIn, ch)
        }

        /** Probability-weighted centre of the highest peak in p[lo, hi), as event_tcn.peak(). */
        fun peak(p: FloatArray, lo: Int = 0, hi: Int = p.size, radius: Int = 3): Double {
            var i = lo
            for (j in lo until hi) if (p[j] > p[i]) i = j
            val a = max(lo, i - radius)
            val b = min(hi, i + radius + 1)
            var num = 0.0
            var den = 0.0
            for (j in a until b) { num += j * p[j].toDouble(); den += p[j] }
            return num / den
        }

        /** AH, then BR searched only after AH. 0-based; rounding matches Python's round(). */
        fun decode(p: Array<FloatArray>): Pair<Int, Int> {
            val t = p[0].size
            val ah = Math.rint(peak(p[0])).toInt()
            val br = Math.rint(peak(p[1], lo = min(ah + 1, t - 1))).toInt()
            return ah to br
        }
    }
}
