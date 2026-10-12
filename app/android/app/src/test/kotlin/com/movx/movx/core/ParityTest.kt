package com.movx.movx.core

import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs

/**
 * Checks the Kotlin features and TCN against fixtures written by the Python code (ref/export_tcn.py).
 * Set -Dmovx.fixtures=DIR (with tcn.bin and the clip .bin files) to run it.
 */
class ParityTest {
    private val dir = System.getProperty("movx.fixtures")?.let(::File)

    private class Fixture(val t: Int, val nf: Int, val ah: Int, val br: Int, val kpts: FloatArray, val feats: FloatArray, val probs: FloatArray)

    private fun load(f: File): Fixture {
        val bb = ByteBuffer.wrap(f.readBytes()).order(ByteOrder.LITTLE_ENDIAN)
        val t = bb.int; val nf = bb.int; val ah = bb.int; val br = bb.int
        fun read(n: Int) = FloatArray(n) { bb.float }
        return Fixture(t, nf, ah, br, read(t * 51), read(t * nf), read(2 * t))
    }

    @Test
    fun matchesPython() {
        assumeTrue("set -Dmovx.fixtures", dir != null)
        val tcn = File(dir, "tcn.bin").inputStream().use { Tcn.load(it) }
        val clips = dir!!.listFiles { f -> f.name.endsWith(".bin") && f.name != "tcn.bin" }!!.sorted()
        var worstFeat = 0f
        var worstProb = 0f
        for (c in clips) {
            val fx = load(c)
            val feats = Features.compute(fx.kpts, fx.t)
            for (i in feats.indices) worstFeat = maxOf(worstFeat, abs(feats[i] - fx.feats[i]))
            val per = tcn.probabilitiesPerModel(feats, fx.t)
            for (e in 0..1) for (i in 0 until fx.t) {
                val p = per.map { it[e][i] }.average().toFloat()
                worstProb = maxOf(worstProb, abs(p - fx.probs[e * fx.t + i]))
            }
            val ev = tcn.predict(feats, fx.t)
            println("${c.name}: AH ${ev.ah + 1} (py ${fx.ah})  BR ${ev.br + 1} (py ${fx.br})  spread ${ev.ahSpread}/${ev.brSpread}")
            assertEquals("${c.name} AH", fx.ah, ev.ah + 1)
            assertEquals("${c.name} BR", fx.br, ev.br + 1)
        }
        println("${clips.size} clips, max feature diff $worstFeat, max probability diff $worstProb")
        assert(worstFeat < 1e-4f) { "features differ by $worstFeat" }
        assert(worstProb < 1e-4f) { "probabilities differ by $worstProb" }
    }
}
