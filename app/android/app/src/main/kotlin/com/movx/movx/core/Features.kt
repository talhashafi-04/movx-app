package com.movx.movx.core

import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Per-frame TCN input features, a line-for-line port of clip_features() in src/event_tcn.py.
 * Keep the two in step: FeaturesTest checks this against fixtures written by the Python code.
 */
object Features {
    const val N_KPT = 17
    const val N_FEATURES = 34 + 34 + 17 + 12
    private const val L_SHOULDER = 5
    private const val R_SHOULDER = 6
    private const val R_ELBOW = 8
    private const val R_WRIST = 10
    private const val L_HIP = 11
    private const val R_HIP = 12

    /** kpts: T x 17 x 3 (x, y, conf) in pixels, NaN where no person. Returns T x N_FEATURES, row-major. */
    fun compute(kpts: FloatArray, t: Int): FloatArray {
        val xy = DoubleArray(t * 34)
        for (i in 0 until t * N_KPT) {
            xy[2 * i] = kpts[3 * i].toDouble()
            xy[2 * i + 1] = kpts[3 * i + 1].toDouble()
        }
        val norm = normalise(xy, t)
        val out = FloatArray(t * N_FEATURES)
        val arm = armAngles(norm, t)
        for (f in 0 until t) {
            val o = f * N_FEATURES
            for (j in 0 until 34) {
                val v = norm[f * 34 + j]
                out[o + j] = v.toFloat()
                out[o + 34 + j] = (if (f == 0) 0.0 else v - norm[(f - 1) * 34 + j]).toFloat()
            }
            for (k in 0 until N_KPT) {
                val c = kpts[(f * N_KPT + k) * 3 + 2]
                out[o + 68 + k] = if (c.isNaN()) 0f else c
            }
            for (j in 0 until 12) out[o + 85 + j] = arm[f * 12 + j].toFloat()
        }
        return out
    }

    /** Centre on the hips (gaps filled from neighbours) and scale by the median torso length. */
    private fun normalise(xy: DoubleArray, t: Int): DoubleArray {
        val hip = DoubleArray(2 * t)
        val torsoLen = ArrayList<Double>()
        for (f in 0 until t) {
            for (d in 0..1) {
                hip[2 * f + d] = (xy[f * 34 + 2 * L_HIP + d] + xy[f * 34 + 2 * R_HIP + d]) / 2
            }
            val sx = (xy[f * 34 + 2 * L_SHOULDER] + xy[f * 34 + 2 * R_SHOULDER]) / 2 - hip[2 * f]
            val sy = (xy[f * 34 + 2 * L_SHOULDER + 1] + xy[f * 34 + 2 * R_SHOULDER + 1]) / 2 - hip[2 * f + 1]
            val len = sqrt(sx * sx + sy * sy)
            if (!len.isNaN()) torsoLen.add(len)
        }
        val torso = median(torsoLen)
        val good = (0 until t).filter { !hip[2 * it].isNaN() && !hip[2 * it + 1].isNaN() }
        require(good.isNotEmpty()) { "no frame with both hips visible" }
        val centre = DoubleArray(2 * t)
        for (d in 0..1) {
            for (f in 0 until t) centre[2 * f + d] = interp(f, good) { hip[2 * it + d] }
        }
        val out = DoubleArray(34 * t)
        for (f in 0 until t) for (k in 0 until N_KPT) for (d in 0..1) {
            val v = (xy[f * 34 + 2 * k + d] - centre[2 * f + d]) / torso
            out[f * 34 + 2 * k + d] = if (v.isNaN()) 0.0 else v
        }
        return out
    }

    /** numpy.interp at integer x over known points xs (sorted), clamped at both ends. */
    private inline fun interp(x: Int, xs: List<Int>, y: (Int) -> Double): Double {
        if (x <= xs.first()) return y(xs.first())
        if (x >= xs.last()) return y(xs.last())
        var lo = 0
        var hi = xs.size - 1
        while (hi - lo > 1) {
            val mid = (lo + hi) / 2
            if (xs[mid] <= x) lo = mid else hi = mid
        }
        val x0 = xs[lo]
        val x1 = xs[hi]
        if (x0 == x) return y(x0)
        return y(x0) + (y(x1) - y(x0)) * (x - x0) / (x1 - x0)
    }

    private fun median(v: List<Double>): Double {
        if (v.isEmpty()) return Double.NaN
        val s = v.sorted()
        val n = s.size
        return if (n % 2 == 1) s[n / 2] else (s[n / 2 - 1] + s[n / 2]) / 2
    }

    /** sin/cos of upper arm, forearm and shoulder-to-wrist of the bowling (right) arm, plus their change. */
    private fun armAngles(xy: DoubleArray, t: Int): DoubleArray {
        val pairs = arrayOf(intArrayOf(R_SHOULDER, R_ELBOW), intArrayOf(R_ELBOW, R_WRIST), intArrayOf(R_SHOULDER, R_WRIST))
        val a = DoubleArray(6 * t)
        for (f in 0 until t) for ((p, ab) in pairs.withIndex()) {
            val vx = xy[f * 34 + 2 * ab[1]] - xy[f * 34 + 2 * ab[0]]
            val vy = xy[f * 34 + 2 * ab[1] + 1] - xy[f * 34 + 2 * ab[0] + 1]
            val ang = atan2(vy, vx)
            a[f * 6 + 2 * p] = sin(ang)
            a[f * 6 + 2 * p + 1] = cos(ang)
        }
        val out = DoubleArray(12 * t)
        for (f in 0 until t) for (j in 0 until 6) {
            out[f * 12 + j] = a[f * 6 + j]
            out[f * 12 + 6 + j] = if (f == 0) 0.0 else a[f * 6 + j] - a[(f - 1) * 6 + j]
        }
        return out
    }
}
