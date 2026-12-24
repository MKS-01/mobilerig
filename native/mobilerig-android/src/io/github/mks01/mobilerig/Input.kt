package io.github.mks01.mobilerig

import android.os.SystemClock.uptimeMillis
import android.view.InputDevice
import android.view.InputEvent
import android.view.KeyCharacterMap
import android.view.KeyEvent
import android.view.MotionEvent
import io.github.mks01.mobilerig.Message.Phase
import java.io.DataInputStream
import java.io.IOException
import java.io.InputStream

/** Touches, keys and text from the Mac. A message it does not know ends the connection. */
internal class Input(stream: InputStream, private val pace: Pace) {
    private val from = DataInputStream(stream.buffered())
    private val letters = KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD)

    /** Where each finger that is down is, by its number. */
    private val fingers = sortedMapOf<Int, MotionEvent.PointerCoords>()
    private var touchedAt = 0L
    private var wasRefused = false

    /** Until the Mac hangs up. */
    fun run() {
        Main.hurry()
        key(true, KeyEvent.KEYCODE_WAKEUP)
        key(false, KeyEvent.KEYCODE_WAKEUP)
        try {
            while (true) {
                when (val said = Message.read(from, KeyEvent.getMaxKeyCode())) {
                    is Message.Touch -> touch(said)
                    is Message.Key -> key(said.isDown, said.code)
                    is Message.Text -> type(said.text)
                    Message.GotPicture -> pace.answered()
                }
            }
        } catch (_: IOException) {
            // The connection is done either way.
        }
    }

    @Synchronized
    private fun touch(said: Message.Touch) {
        val (phase, finger, x, y) = said
        val wasDown = finger in fingers
        if (!wasDown && phase != Phase.DOWN) return
        val screen = Hidden.screen()
        fingers.getOrPut(finger) { MotionEvent.PointerCoords() }.let {
            it.x = x * (screen.x - 1)
            it.y = y * (screen.y - 1)
            it.pressure = if (phase == Phase.UP) 0f else 1f
            it.size = 1f
        }
        val isOnly = fingers.size == 1
        val action = when {
            !wasDown -> if (isOnly) MotionEvent.ACTION_DOWN else MotionEvent.ACTION_POINTER_DOWN
            phase == Phase.UP -> if (isOnly) MotionEvent.ACTION_UP else MotionEvent.ACTION_POINTER_UP
            else -> MotionEvent.ACTION_MOVE
        }
        if (action == MotionEvent.ACTION_DOWN) touchedAt = uptimeMillis()
        send(action, finger)
        if (phase == Phase.UP) fingers -= finger
    }

    /** Whatever is held is let go without a tap. */
    @Synchronized
    fun letGo() {
        if (fingers.isNotEmpty()) send(MotionEvent.ACTION_CANCEL, fingers.firstKey())
        fingers.clear()
    }

    private fun send(action: Int, finger: Int) {
        val who = fingers.keys.map {
            MotionEvent.PointerProperties().apply {
                id = it
                toolType = MotionEvent.TOOL_TYPE_FINGER
            }
        }
        val isOneOfMore = action == MotionEvent.ACTION_POINTER_DOWN || action == MotionEvent.ACTION_POINTER_UP
        val index = if (isOneOfMore) fingers.keys.indexOf(finger) shl MotionEvent.ACTION_POINTER_INDEX_SHIFT else 0
        val event = MotionEvent.obtain(
            touchedAt, uptimeMillis(), action or index, fingers.size, who.toTypedArray(), fingers.values.toTypedArray(),
            0, 0, 1f, 1f, 0, 0, InputDevice.SOURCE_TOUCHSCREEN, 0,
        )
        inject(event)
        event.recycle()
    }

    private fun key(isDown: Boolean, code: Int) {
        val now = uptimeMillis()
        val action = if (isDown) KeyEvent.ACTION_DOWN else KeyEvent.ACTION_UP
        inject(KeyEvent(now, now, action, code, 0, 0, KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0, InputDevice.SOURCE_KEYBOARD))
    }

    /** As key presses, so a letter no key makes is left out. */
    private fun type(text: String) {
        for (letter in text) {
            letters.getEvents(charArrayOf(letter))?.forEach {
                it.source = InputDevice.SOURCE_KEYBOARD
                inject(it)
            }
        }
    }

    /** Some makers keep input from adb behind a setting of their own: the picture goes on without it. */
    private fun inject(event: InputEvent) {
        try {
            Hidden.inject(event)
        } catch (_: RuntimeException) {
            if (!wasRefused) Main.say("the phone refused input")
            wasRefused = true
        }
    }
}
