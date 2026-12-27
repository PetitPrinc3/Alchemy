package io.github.petitprinc3.alchemy.music

import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.io.File

private const val SAMPLES = 1024

/** Puts the frames of a sound (AAC) in a file that any player reads, with its index at the start. */
internal object M4aFile {
    /** @param frames all of them, one after the other, each of [sizes] bytes */
    fun write(frames: File, kind: AacKind, sizes: IntArray, to: File) {
        val type = box("ftyp") {
            writeBytes("M4A ")
            writeInt(0)
            for (brand in listOf("M4A ", "mp42", "isom")) writeBytes(brand)
        }
        // Where the sound begins only depends on how long the index is, not on what it says
        val start = type.size + index(kind, sizes, 0).size + 8
        val length = frames.length()
        require(start + length < Int.MAX_VALUE) { "too long" }
        to.outputStream().use { out ->
            out.write(type)
            out.write(index(kind, sizes, start))
            DataOutputStream(out).run {
                writeInt((length + 8).toInt())
                writeBytes("mdat")
                flush()
            }
            frames.inputStream().use { it.copyTo(out) }
        }
    }

    private fun box(name: String, content: DataOutputStream.() -> Unit): ByteArray {
        val inside = ByteArrayOutputStream().also { DataOutputStream(it).content() }
        return ByteArrayOutputStream(inside.size() + 8).also {
            DataOutputStream(it).run {
                writeInt(inside.size() + 8)
                writeBytes(name)
            }
            inside.writeTo(it)
        }.toByteArray()
    }

    /** With a version and flags, as most of them. */
    private fun full(name: String, flags: Int = 0, content: DataOutputStream.() -> Unit) = box(name) {
        writeInt(flags)
        content()
    }

    private fun DataOutputStream.zeros(count: Int) = write(ByteArray(count))

    private fun DataOutputStream.matrix() {
        for (value in intArrayOf(0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000)) writeInt(value)
    }

    private fun index(kind: AacKind, sizes: IntArray, start: Int): ByteArray {
        val length = sizes.size * SAMPLES // In samples: more than ten hours fit
        return box("moov") {
            write(full("mvhd") {
                zeros(8)
                writeInt(kind.hertz)
                writeInt(length)
                writeInt(0x10000) // Speed
                writeShort(0x100) // Volume
                zeros(10)
                matrix()
                zeros(24)
                writeInt(2) // The next track, if there was one
            })
            write(box("trak") {
                write(full("tkhd", flags = 7) {
                    zeros(8)
                    writeInt(1)
                    zeros(4)
                    writeInt(length)
                    zeros(12)
                    writeShort(0x100)
                    zeros(2)
                    matrix()
                    zeros(8)
                })
                write(box("mdia") {
                    write(full("mdhd") {
                        zeros(8)
                        writeInt(kind.hertz)
                        writeInt(length)
                        writeShort(0x55c4) // No language
                        zeros(2)
                    })
                    write(full("hdlr") {
                        zeros(4)
                        writeBytes("soun")
                        zeros(12)
                        writeBytes("Sound\u0000")
                    })
                    write(box("minf") {
                        write(full("smhd") { zeros(4) })
                        write(box("dinf") {
                            write(full("dref") {
                                writeInt(1)
                                write(full("url ", flags = 1) {})
                            })
                        })
                        write(table(kind, sizes, start))
                    })
                })
            })
        }
    }

    private fun table(kind: AacKind, sizes: IntArray, start: Int) = box("stbl") {
        write(full("stsd") {
            writeInt(1)
            write(box("mp4a") {
                zeros(6)
                writeShort(1)
                zeros(8)
                writeShort(if (kind.channels == 0) 2 else kind.channels)
                writeShort(16)
                zeros(4)
                writeShort(kind.hertz)
                zeros(2)
                write(description(kind, sizes))
            })
        })
        write(full("stts") {
            writeInt(1)
            writeInt(sizes.size)
            writeInt(SAMPLES)
        })
        // All in one piece
        write(full("stsc") {
            writeInt(1)
            writeInt(1)
            writeInt(sizes.size)
            writeInt(1)
        })
        write(full("stsz") {
            zeros(4)
            writeInt(sizes.size)
            sizes.forEach(::writeInt)
        })
        write(full("stco") {
            writeInt(1)
            writeInt(start)
        })
    }

    private fun description(kind: AacKind, sizes: IntArray) = full("esds") {
        val bits = sizes.sumOf { it.toLong() } * 8
        val rate = if (sizes.isEmpty()) 0
        else (bits * kind.hertz / (sizes.size.toLong() * SAMPLES)).toInt()
        writeByte(3)
        writeByte(25)
        writeShort(1)
        writeByte(0)
        writeByte(4)
        writeByte(17)
        writeByte(0x40) // AAC
        writeByte(0x15) // A sound
        writeByte(0)
        writeShort(0x1800)
        writeInt(rate)
        writeInt(rate)
        writeByte(5)
        writeByte(2)
        writeShort(kind.profile shl 11 or (kind.rate shl 7) or (kind.channels shl 3))
        writeByte(6)
        writeByte(1)
        writeByte(2)
    }
}
