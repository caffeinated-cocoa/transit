package com.local.transitsf.data

/** Bounds-checked protobuf reader for GTFS-Realtime wire types. */
internal class Wire(private val bytes: ByteArray) {
    data class Tag(val field: Int, val wire: Int)
    private var offset = 0

    fun tag(): Tag? {
        if (offset == bytes.size) return null
        val key = varint()
        val field = key ushr 3
        if (field == 0L || field > Int.MAX_VALUE) malformed()
        return Tag(field.toInt(), (key and 7).toInt())
    }

    fun varint(): Long {
        var value = 0L
        for (shift in 0..63 step 7) {
            if (offset >= bytes.size) malformed()
            val byte = bytes[offset++].toInt() and 0xff
            if (shift == 63 && byte > 1) malformed()
            value = value or ((byte and 0x7f).toLong() shl shift)
            if (byte and 0x80 == 0) return value
        }
        malformed()
    }

    fun chunk(): ByteArray {
        val size = varint()
        if (size < 0 || size > bytes.size - offset) malformed()
        return bytes.copyOfRange(offset, offset + size.toInt()).also { offset += size.toInt() }
    }

    fun skip(wire: Int) {
        when (wire) {
            0 -> varint()
            1 -> advance(8)
            2 -> chunk()
            5 -> advance(4)
            else -> malformed()
        }
    }

    private fun advance(count: Int) {
        if (count > bytes.size - offset) malformed()
        offset += count
    }

    private fun malformed(): Nothing = throw FeedException(FeedException.Reason.INVALID_PAYLOAD)
}
