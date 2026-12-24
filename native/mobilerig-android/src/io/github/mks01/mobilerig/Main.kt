package io.github.mks01.mobilerig

import android.net.LocalServerSocket
import android.net.LocalSocket
import android.os.Looper
import android.os.Process
import java.io.IOException
import kotlin.concurrent.thread
import kotlin.system.exitProcess

/**
 * An Android phone's screen out and its input in, over one connection that adb forwards. Started by adb as the
 * shell user, with nothing installed on the phone. It ends with the connection. The bytes are in docs/PROTOCOL.md.
 */
object Main {
    private const val WAIT_MS = 15_000L
    private var input: Input? = null
    private var awake: StayAwake? = null

    @JvmStatic
    fun main(args: Array<String>) {
        val name = args.singleOrNull()
        if (name == null || !name.matches(Regex("mobilerig_[0-9a-f]{16}"))) {
            say("usage: Main mobilerig_<16 hex digits>")
            exitProcess(2)
        }
        try {
            @Suppress("DEPRECATION") Looper.prepareMainLooper()
            val link = accept(name)
            val pace = Pace()
            val hands = Input(link.inputStream, pace)
            synchronized(this) {
                input = hands
                awake = StayAwake()
            }
            thread(name = "input") {
                try {
                    hands.run()
                } finally {
                    end(0)
                }
            }
            Screen(link.outputStream, pace).run()
        } catch (_: IOException) {
            end(0) // The Mac hung up.
        } catch (e: Throwable) {
            say(e.toString())
            end(1)
        }
    }

    /** Only adb reaches this: any app on the phone may try the name, so who is calling is checked. */
    private fun accept(name: String): LocalSocket {
        val giveUp = thread(isDaemon = true, name = "wait") {
            try {
                Thread.sleep(WAIT_MS)
                end(1)
            } catch (_: InterruptedException) {
                // Someone came.
            }
        }
        val server = LocalServerSocket(name)
        try {
            while (true) {
                val link = server.accept()
                if (isAdb(link.peerCredentials.uid)) {
                    giveUp.interrupt()
                    return link
                }
                link.close()
            }
        } finally {
            server.close()
        }
    }

    /** Leaves the phone as it was: no finger down, its own screen timeout back. */
    @Synchronized
    fun end(status: Int) {
        input?.letGo()
        awake?.restore()
        Runtime.getRuntime().halt(status)
    }

    /** This thread goes ahead of the phone's own work, as its drawing does. */
    fun hurry() {
        try {
            Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_DISPLAY)
        } catch (_: SecurityException) {
            // It is only slower.
        }
    }

    fun say(text: String) = System.err.println("mobilerig-android: $text")
}

/** adb's own user on the phone, or root where adb runs as that. */
internal fun isAdb(uid: Int) = uid == Process.SHELL_UID || uid == Process.ROOT_UID
