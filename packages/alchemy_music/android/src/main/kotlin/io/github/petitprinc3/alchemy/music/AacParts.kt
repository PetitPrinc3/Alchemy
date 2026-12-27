package io.github.petitprinc3.alchemy.music

import java.io.ByteArrayOutputStream
import java.io.OutputStream

private val RATES = intArrayOf(
    96_000, 88_200, 64_000, 48_000, 44_100, 32_000, 24_000, 22_050, 16_000, 12_000, 11_025, 8_000, 7_350,
)
private const val HEADER = 7
private const val SAMPLES = 1024

/** What a decoder has to know. [profile] is 2 for the usual AAC. */
internal data class AacKind(val profile: Int, val rate: Int, val channels: Int) {
    val hertz: Int get() = RATES[rate]
}

/**
 * Takes the sound (AAC) out of the parts of a list, one after the other, and writes its frames alone.
 *
 * The parts of YouTube are all named "seg.ts". For a sound without its picture, they are not films
 * (MPEG-TS) but the frames of the sound, after one or several labels (ID3). Nothing is taken for granted:
 * a part can also be empty, or begin in the middle of a frame.
 */
internal class AacParts(private val out: OutputStream) {
    var kind: AacKind? = null
        private set
    private var known = IntArray(4096)
    private var count = 0

    /** Of each frame, in bytes */
    val sizes: IntArray get() = known.copyOf(count)
    val seconds: Double get() = kind?.let { count.toDouble() * SAMPLES / it.hertz } ?: 0.0

    /** The first part that gave nothing, to understand what YouTube changed */
    var oddity: String? = null
        private set

    private var parts = 0
    private var rest = ByteArray(0)
    private val film = Film()

    fun add(part: ByteArray) {
        parts++
        val before = count
        frames(rest + if (Film.isOne(part)) film.sound(part) else withoutLabels(part))
        if (count == before && oddity == null) {
            val start = part.take(24).joinToString("") { "%02x".format(it) }
            oddity = "part $parts, ${part.size} bytes, $start" +
                if (Film.isOne(part)) ", streams ${film.kinds}" else ""
        }
    }

    /** They would end up in the middle of a frame that the part before began. */
    private fun withoutLabels(part: ByteArray): ByteArray {
        var i = 0
        while (true) {
            val label = labelAt(part, i)
            if (label == 0) return part.copyOfRange(minOf(i, part.size), part.size)
            i += label
        }
    }

    private fun frames(data: ByteArray) {
        var i = 0
        while (i < data.size) {
            val label = labelAt(data, i)
            if (label > 0) {
                i += label
                continue
            }
            val size = sizeAt(data, i)
            if (size == 0) {
                i++ // Not a frame: on to the next one
                continue
            }
            // Cut there: what is missing opens the next part
            if (size < 0 || i + size > data.size) break
            val header = if (data.at(i + 1) and 1 == 0) HEADER + 2 else HEADER
            if (kind == null) kind = kindAt(data, i)
            out.write(data, i + header, size - header)
            if (count == known.size) known = known.copyOf(count * 2)
            known[count++] = size - header
            i += size
        }
        rest = if (i < data.size) data.copyOfRange(i, data.size) else ByteArray(0)
    }

    /** How long the label (ID3) that begins there is, or 0. */
    private fun labelAt(data: ByteArray, i: Int): Int {
        if (i + 10 > data.size || data.at(i) != 'I'.code || data.at(i + 1) != 'D'.code ||
            data.at(i + 2) != '3'.code
        ) return 0
        val size = (6..9).fold(0) { size, at -> size shl 7 or (data.at(i + at) and 0x7f) }
        val footer = if (data.at(i + 5) and 0x10 != 0) 10 else 0
        return 10 + size + footer
    }

    /** How long the frame that begins there is, with its header: 0 if it is not one, -1 if it is cut. */
    private fun sizeAt(data: ByteArray, i: Int): Int {
        if (data.at(i) != 0xff) return 0
        if (i + 1 < data.size && data.at(i + 1) and 0xf6 != 0xf0) return 0
        if (i + HEADER > data.size) return -1
        val size = data.at(i + 3) and 3 shl 11 or (data.at(i + 4) shl 3) or (data.at(i + 5) shr 5)
        if (size <= HEADER + 2 || data.at(i + 2) shr 2 and 15 >= RATES.size) return 0
        // Two bytes can look like a header by chance. The others say the same as the first, and are
        // followed by another one
        if (kind != null) return if (kindAt(data, i) == kind) size else 0
        val next = i + size
        if (next + 1 >= data.size) return size
        return if (data.at(next) == 0xff && data.at(next + 1) and 0xf6 == 0xf0) size else 0
    }

    private fun kindAt(data: ByteArray, i: Int) = AacKind(
        profile = (data.at(i + 2) shr 6) + 1,
        rate = data.at(i + 2) shr 2 and 15,
        channels = data.at(i + 2) and 1 shl 2 or (data.at(i + 3) shr 6),
    )
}

/** A part of a film (MPEG-TS), where the sound comes in small packets between those of the picture. */
private class Film {
    private var program = -1
    private var sound = -1

    /** Of what the film says that it holds */
    var kinds = emptyList<Int>()
        private set

    fun sound(film: ByteArray): ByteArray {
        val out = ByteArrayOutputStream(film.size)
        for (start in 0..film.size - PACKET step PACKET) {
            if (film.at(start) != SYNC) break
            val isFirst = film.at(start + 1) and 0x40 != 0
            val stream = film.short(start + 1) and 0x1fff
            val control = film.at(start + 3) shr 4 and 3
            var data = start + 4
            if (control and 1 == 0) continue // Nothing but filling
            if (control and 2 != 0) data += 1 + film.at(data)
            val end = start + PACKET
            if (data >= end - 1) continue
            when (stream) {
                0 -> if (isFirst) readPrograms(film, data + 1 + film.at(data), end)
                program -> if (isFirst) readStreams(film, data + 1 + film.at(data), end)
                sound -> {
                    // A packet of several begins with a few words on its own
                    if (isFirst && data + 8 < end) data += 9 + film.at(data + 8)
                    if (data < end) out.write(film, data, end - data)
                }
            }
        }
        return out.toByteArray()
    }

    private fun lastOf(film: ByteArray, table: Int, end: Int) =
        minOf(table + 3 + (film.short(table + 1) and 0xfff) - 4, end - 4)

    private fun readPrograms(film: ByteArray, table: Int, end: Int) {
        if (table + 12 > end) return
        (table + 8..lastOf(film, table, end) step 4)
            .firstOrNull { film.short(it) != 0 }
            ?.let { program = film.short(it + 2) and 0x1fff }
    }

    private fun readStreams(film: ByteArray, table: Int, end: Int) {
        if (table + 12 > end) return
        val streams = mutableListOf<Pair<Int, Int>>()
        var i = table + 12 + (film.short(table + 10) and 0xfff)
        val last = lastOf(film, table, end)
        while (i < last) {
            streams += film.at(i) to (film.short(i + 1) and 0x1fff)
            i += 5 + (film.short(i + 3) and 0xfff)
        }
        kinds = streams.map { it.first }
        streams.firstOrNull { it.first == AAC }?.let { sound = it.second }
    }

    companion object {
        private const val PACKET = 188
        private const val SYNC = 0x47
        private const val AAC = 0x0f

        fun isOne(part: ByteArray) = part.size >= PACKET && part.at(0) == SYNC &&
            (part.size == PACKET || part.at(PACKET) == SYNC)
    }
}

private fun ByteArray.at(i: Int) = this[i].toInt() and 0xff

private fun ByteArray.short(i: Int) = at(i) shl 8 or at(i + 1)
