package com.movx.movx.core

import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs

/** Checks PoseDecode against phone_ref.decode() on a raw YOLO26n output. Needs -Dmovx.fixtures=DIR (uses DIR/decode). */
class PoseDecodeTest {
    @Test
    fun matchesPython() {
        val dir = System.getProperty("movx.fixtures")?.let { File(it, "decode") }
        assumeTrue("set -Dmovx.fixtures", dir?.isDirectory == true)
        for (f in dir!!.listFiles()!!) {
            val bb = ByteBuffer.wrap(f.readBytes()).order(ByteOrder.LITTLE_ENDIAN)
            val w = bb.int; val h = bb.int; val size = bb.int; val n = bb.int; val people = bb.int
            val out = FloatArray(56 * n) { bb.float }
            val expected = FloatArray(51) { bb.float }
            val got = PoseDecode.decode(out, n, PoseDecode.Letterbox.of(w, h, size))
            assertEquals(people, got.size)
            val k = PoseDecode.largest(got)!!.kpts
            val worst = k.indices.maxOf { abs(k[it] - expected[it]) }
            println("${f.name}: ${got.size} people, max keypoint diff $worst")
            assert(worst < 1e-3f) { "keypoints differ by $worst" }
        }
    }
}
