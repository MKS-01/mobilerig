package io.github.mks01.mobilerig

import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.nio.channels.FileLock
import kotlin.concurrent.thread

/**
 * While charging, the screen stays on for as long as anyone shows it. The phone's own setting comes back after the last
 * one. A file says that the setting is ours, so one that was killed is put right by the next; each holds a share
 * of its lock, which Android lets go of even then.
 */
internal class StayAwake {
    private var mark: RandomAccessFile? = null
    private var share: FileLock? = null

    // Off the picture's way: starting a command takes a moment.
    private val setting = thread(name = "awake") {
        try {
            val mark = RandomAccessFile(File("/data/local/tmp/mobilerig-awake"), "rw").also { mark = it }
            share = mark.channel.lock(0, Long.MAX_VALUE, true)
            val now = settings("get")
            // Any other value is the person's own.
            if (now in OFF || (now == ON && mark.length() > 0)) {
                mark.write(1)
                settings("put", ON)
            }
        } catch (_: IOException) {
            // The screen turns off when it would have.
        }
    }

    fun restore() {
        setting.join(2000)
        val mark = mark ?: return
        try {
            share?.release() ?: return
            // Someone else still shows it: the last one does this.
            val alone = mark.channel.tryLock() ?: return
            if (mark.length() > 0 && settings("get") == ON) settings("put", "0")
            mark.setLength(0)
            alone.release()
        } catch (_: IOException) {
            // The next one puts it right.
        }
    }

    private fun settings(verb: String, vararg value: String): String? {
        val command = ProcessBuilder("settings", verb, "global", "stay_on_while_plugged_in", *value)
        val running = command.redirectErrorStream(true).start()
        return running.inputStream.bufferedReader().use { it.readLine() }.also { running.waitFor() }
    }

    private companion object {
        /** On any charger. */
        const val ON = "15"
        val OFF = listOf("0", "null")
    }
}
