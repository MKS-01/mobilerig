package io.github.mks01.mobilerig

import android.graphics.Point
import android.media.MediaCodec
import android.media.MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface
import android.media.MediaFormat
import android.os.Bundle
import android.os.SystemClock.uptimeMillis
import android.view.Surface
import java.io.OutputStream
import java.nio.ByteBuffer
import kotlin.math.roundToInt

/** The main display as H.264, each picture sent as soon as it is encoded. */
internal class Screen(private val out: OutputStream, private val pace: Pace) {
    private var box = 0
    private var isEager = true
    private var hasSent = false
    private var message = ByteArray(256 * 1024)

    fun run() {
        out.write("MRV1".toByteArray())
        Main.hurry()
        while (true) {
            val screen = Hidden.screen()
            try {
                stream(screen)
            } catch (e: RuntimeException) {
                if (hasSent || (e !is IllegalStateException && e !is IllegalArgumentException)) throw e
                // Not every encoder takes the hint, so that goes before the size does.
                if (isEager) isEager = false else if (++box == BOXES.size) throw e
            }
        }
    }

    /** Until the phone turns or folds: an encoder's size is fixed. */
    private fun stream(screen: Point) {
        val encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        var surface: Surface? = null
        var mirror: AutoCloseable? = null
        try {
            val can = encoder.codecInfo.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC).videoCapabilities!!
            val scale = minOf(1f, BOXES[box].toFloat() / maxOf(screen.x, screen.y))
            val width = fit(screen.x * scale, can.widthAlignment)
            val height = fit(screen.y * scale, can.heightAlignment)
            encoder.configure(format(width, height), null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            val drawn = encoder.createInputSurface()
            surface = drawn
            encoder.start()
            mirror = Hidden.mirror(drawn, screen, width, height)
            ByteBuffer.wrap(message, HEADER, 8).putInt(width).putInt(height)
            send(SIZE, 8)
            pump(encoder, screen)
        } finally {
            mirror?.close()
            encoder.release()
            surface?.release()
        }
    }

    private fun pump(encoder: MediaCodec, screen: Point) {
        val info = MediaCodec.BufferInfo()
        var looked = uptimeMillis()
        var rate = pace.rate
        while (true) {
            pace.waitForRoom()
            if (rate != pace.rate) {
                rate = pace.rate
                encoder.setParameters(Bundle().apply { putInt(MediaCodec.PARAMETER_KEY_VIDEO_BITRATE, rate) })
            }
            val at = encoder.dequeueOutputBuffer(info, 100_000)
            if (at >= 0) {
                val size = info.size
                if (size > 0) {
                    if (message.size < HEADER + size) message = ByteArray(HEADER + size * 2)
                    val encoded = encoder.getOutputBuffer(at)!!
                    encoded.position(info.offset)
                    encoded.get(message, HEADER, size)
                }
                encoder.releaseOutputBuffer(at, false)
                if (size > 0) sendEncoded(info.flags, size)
            }
            val now = uptimeMillis()
            if (now - looked >= 200) {
                looked = now
                if (Hidden.screen() != screen) return
            }
        }
    }

    private fun sendEncoded(flags: Int, size: Int) {
        if (flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) return send(CONFIG, size)
        pace.sent()
        send(if (flags and MediaCodec.BUFFER_FLAG_KEY_FRAME != 0) KEY else PICTURE, size)
        hasSent = true
    }

    private fun send(kind: Int, size: Int) {
        ByteBuffer.wrap(message).put(kind.toByte()).putInt(size)
        out.write(message, 0, HEADER + size)
    }

    private fun fit(side: Float, step: Int): Int {
        val by = maxOf(2, step)
        return maxOf(by, (side / by).roundToInt() * by)
    }

    private fun format(width: Int, height: Int) =
        MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, pace.rate)
            setInteger(MediaFormat.KEY_FRAME_RATE, FPS)
            setFloat(MediaFormat.KEY_MAX_FPS_TO_ENCODER, FPS.toFloat())
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 10)
            // A still screen sends its last picture again, sharper. Soon, since on a 120 Hz screen a change can come too
            // close behind another and be skipped: this is then what shows it.
            setLong(MediaFormat.KEY_REPEAT_PREVIOUS_FRAME_AFTER, 20_000)
            // One picture in, one out, and ahead of other work.
            setInteger(MediaFormat.KEY_LATENCY, 1)
            setInteger(MediaFormat.KEY_PRIORITY, 0)
            // Clocked for more than it is given, so each picture is done sooner.
            if (isEager) setInteger(MediaFormat.KEY_OPERATING_RATE, FPS * 2)
        }

    private companion object {
        const val SIZE = 1
        const val CONFIG = 2
        const val KEY = 3
        const val PICTURE = 4
        const val HEADER = 5
        const val FPS = 60

        /** The longest side, and what is tried when a phone's encoder refuses it. */
        val BOXES = intArrayOf(1600, 1280, 1024, 800)
    }
}
