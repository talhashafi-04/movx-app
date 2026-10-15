package com.movx.movx.core

import kotlin.math.max
import kotlin.math.min

/**
 * Turns the raw output of an Ultralytics YOLO26 pose LiteRT export into people, in original-image pixels.
 * Output layout is [56, N]: cx, cy, w, h, score, then 17 x (x, y, conf), all coordinates normalised to the input size.
 * Mirrors decode() in phone_ref.py; the training poses came from Ultralytics' own predict with the same thresholds.
 * End-to-end exports (the fine-tuned movx models) are [N, 57] instead: x1, y1, x2, y2, score, class, then
 * 17 x (x, y, conf) in input pixels, already NMS'd; see decodeEndToEnd.
 */
object PoseDecode {
    const val CONF = 0.25f
    const val IOU = 0.7f

    class Person(val x1: Float, val y1: Float, val x2: Float, val y2: Float, val score: Float, val kpts: FloatArray) {
        val area get() = (x2 - x1) * (y2 - y1)
    }

    /** Letterbox geometry: input = original * scale + (padX, padY), inside an inputSize square. */
    class Letterbox(val inputSize: Int, val scale: Float, val padX: Float, val padY: Float) {
        companion object {
            fun of(w: Int, h: Int, inputSize: Int): Letterbox {
                val s = min(inputSize.toFloat() / w, inputSize.toFloat() / h)
                val nw = Math.round(w * s)
                val nh = Math.round(h * s)
                return Letterbox(inputSize, s, ((inputSize - nw) / 2).toFloat(), ((inputSize - nh) / 2).toFloat())
            }
        }
    }

    /** [rows, cols] is the output's shape without the batch dimension. */
    fun decode(out: FloatArray, rows: Int, cols: Int, lb: Letterbox): List<Person> =
        if (rows == 56) decode(out, cols, lb) else decodeEndToEnd(out, rows, cols, lb)

    fun decodeEndToEnd(out: FloatArray, n: Int, cols: Int, lb: Letterbox): List<Person> {
        val people = ArrayList<Person>()
        for (j in 0 until n) {
            val o = j * cols
            val score = out[o + 4]
            if (score <= CONF) continue
            val k = FloatArray(51)
            for (p in 0 until 17) {
                k[3 * p] = (out[o + 6 + 3 * p] - lb.padX) / lb.scale
                k[3 * p + 1] = (out[o + 7 + 3 * p] - lb.padY) / lb.scale
                k[3 * p + 2] = out[o + 8 + 3 * p]
            }
            people.add(Person((out[o] - lb.padX) / lb.scale, (out[o + 1] - lb.padY) / lb.scale,
                (out[o + 2] - lb.padX) / lb.scale, (out[o + 3] - lb.padY) / lb.scale, score, k))
        }
        return people
    }

    fun decode(out: FloatArray, n: Int, lb: Letterbox): List<Person> {
        val s = lb.inputSize.toFloat()
        val cand = ArrayList<Person>()
        for (j in 0 until n) {
            val score = out[4 * n + j]
            if (score <= CONF) continue
            val cx = (out[j] * s - lb.padX) / lb.scale
            val cy = (out[n + j] * s - lb.padY) / lb.scale
            val w = out[2 * n + j] * s / lb.scale
            val h = out[3 * n + j] * s / lb.scale
            val k = FloatArray(51)
            for (p in 0 until 17) {
                k[3 * p] = (out[(5 + 3 * p) * n + j] * s - lb.padX) / lb.scale
                k[3 * p + 1] = (out[(6 + 3 * p) * n + j] * s - lb.padY) / lb.scale
                k[3 * p + 2] = out[(7 + 3 * p) * n + j]
            }
            cand.add(Person(cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2, score, k))
        }
        cand.sortByDescending { it.score }
        val kept = ArrayList<Person>()
        for (c in cand) if (kept.none { iou(it, c) > IOU }) kept.add(c)
        return kept
    }

    private fun iou(a: Person, b: Person): Float {
        val iw = max(0f, min(a.x2, b.x2) - max(a.x1, b.x1))
        val ih = max(0f, min(a.y2, b.y2) - max(a.y1, b.y1))
        val inter = iw * ih
        return inter / (a.area + b.area - inter)
    }

    /** The bowler, as in training: the largest person in the frame. */
    fun largest(people: List<Person>): Person? = people.maxByOrNull { it.area }
}
