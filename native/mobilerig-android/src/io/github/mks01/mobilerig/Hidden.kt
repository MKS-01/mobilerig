package io.github.mks01.mobilerig

import android.graphics.Point
import android.graphics.Rect
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.os.Build
import android.os.IBinder
import android.view.InputEvent
import android.view.Surface

/** The calls that Android's SDK leaves out, as AOSP declares them. The shell user may make each one. */
internal object Hidden {
    private const val MAIN_DISPLAY = 0
    private const val DO_NOT_WAIT = 0
    private val INT = Int::class.javaPrimitiveType!!

    private val displays by lazy {
        val type = Class.forName("android.hardware.display.DisplayManagerGlobal")
        type.getMethod("getInstance").invoke(null) to type.getMethod("getDisplayInfo", INT)
    }

    private val inputs by lazy {
        // Moved out of InputManager in Android 14.
        val type = Class.forName("android.hardware.input." + if (Build.VERSION.SDK_INT >= 34) "InputManagerGlobal" else "InputManager")
        type.getMethod("getInstance").invoke(null) to type.getMethod("injectInputEvent", InputEvent::class.java, INT)
    }

    /** The main display's size the way it is held now. */
    fun screen(): Point = known("this Android does not say how large its screen is") {
        val (from, ask) = displays
        val info = ask.invoke(from, MAIN_DISPLAY)!!
        fun side(name: String) = info.javaClass.getField(name).getInt(info)
        Point(side("logicalWidth"), side("logicalHeight"))
    }

    fun inject(event: InputEvent) {
        known("this Android takes no input") {
            val (to, inject) = inputs
            inject.invoke(to, event, DO_NOT_WAIT)
        }
    }

    /** Draws the main display on a surface too, until closed. */
    fun mirror(surface: Surface, screen: Point, width: Int, height: Int): AutoCloseable =
        known("the phone did not share its screen") {
            val create = try {
                DisplayManager::class.java.getMethod("createVirtualDisplay", String::class.java, INT, INT, INT, Surface::class.java)
            } catch (_: NoSuchMethodException) {
                return oldMirror(surface, screen, width, height)
            }
            val display = create.invoke(null, "mobilerig", width, height, MAIN_DISPLAY, surface) as VirtualDisplay
            AutoCloseable { display.release() }
        }

    /** Before Android had the call above. */
    private fun oldMirror(surface: Surface, screen: Point, width: Int, height: Int): AutoCloseable {
        val control = Class.forName("android.view.SurfaceControl")
        val token = IBinder::class.java
        fun call(name: String, vararg with: Pair<Class<*>, Any?>): Any? =
            control.getMethod(name, *with.map { it.first }.toTypedArray()).invoke(null, *with.map { it.second }.toTypedArray())

        val display = call("createDisplay", String::class.java to "mobilerig", Boolean::class.javaPrimitiveType!! to false)
        call("openTransaction")
        try {
            call("setDisplaySurface", token to display, Surface::class.java to surface)
            call(
                "setDisplayProjection", token to display, INT to 0,
                Rect::class.java to Rect(0, 0, screen.x, screen.y), Rect::class.java to Rect(0, 0, width, height),
            )
            call("setDisplayLayerStack", token to display, INT to MAIN_DISPLAY)
        } finally {
            call("closeTransaction")
        }
        return AutoCloseable { call("destroyDisplay", token to display) }
    }

    private inline fun <T> known(otherwise: String, call: () -> T): T = try {
        call()
    } catch (e: ReflectiveOperationException) {
        throw UnsupportedOperationException(otherwise, e)
    }
}
