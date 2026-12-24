package io.github.mks01.mobilerig

import java.io.DataInputStream
import java.io.IOException

/** What the Mac says, as docs/PROTOCOL.md has it. */
internal sealed interface Message {
    enum class Phase { DOWN, MOVE, UP }

    /** `x` and `y` are fractions of the screen. */
    data class Touch(val phase: Phase, val finger: Int, val x: Float, val y: Float) : Message
    data class Key(val isDown: Boolean, val code: Int) : Message
    data class Text(val text: String) : Message
    data object GotPicture : Message

    companion object {
        private const val FINGERS = 10
        private const val LONGEST_TEXT = 1200

        /** The next one. Anything unknown, too long or out of range throws, and the connection ends with it. */
        fun read(from: DataInputStream, lastKey: Int): Message = when (from.readUnsignedByte()) {
            1 -> Touch(
                Phase.entries.getOrNull(from.readUnsignedByte()) ?: throw IOException("bad touch"),
                from.readUnsignedByte().also { if (it >= FINGERS) throw IOException("bad finger") },
                from.readUnsignedShort() / 65535f,
                from.readUnsignedShort() / 65535f,
            )
            2 -> {
                val down = from.readUnsignedByte()
                val code = from.readUnsignedShort()
                if (down > 1 || code > lastKey) throw IOException("bad key")
                Key(down == 1, code)
            }
            3 -> {
                val size = from.readUnsignedShort()
                if (size > LONGEST_TEXT) throw IOException("text too long")
                Text(String(ByteArray(size).also(from::readFully)))
            }
            4 -> GotPicture
            else -> throw IOException("unknown message")
        }
    }
}
