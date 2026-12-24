package io.github.mks01.mobilerig

import android.os.SystemClock
import java.util.concurrent.TimeUnit.MILLISECONDS
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/**
 * How much the link takes. The Mac answers each picture; when every answer of a while is late, pictures are waiting
 * somewhere on the way, and the next ones are made smaller until none do. One late answer is only Wi-Fi.
 */
internal class Pace(private val clock: () -> Long = SystemClock::uptimeMillis) {
    private val lock = ReentrantLock()
    private val answer = lock.newCondition()
    private val sent = ArrayDeque<Long>()
    private var quickest = UNKNOWN
    private var quickestLately = UNKNOWN
    private var lookedAt = 0L
    private var changedAt = 0L

    /** Bits a second. */
    @Volatile
    var rate = MOST
        private set

    fun sent() = lock.withLock { sent.addLast(clock()) }

    fun answered(): Unit = lock.withLock {
        val at = sent.removeFirstOrNull() ?: return
        val now = clock()
        quickest = minOf(quickest, now - at)
        quickestLately = minOf(quickestLately, now - at)
        if (now - lookedAt >= LOOK_EVERY_MS) {
            when {
                quickestLately <= quickest + LATE_MS -> if (now - changedAt >= RAISE_EVERY_MS) change(rate / 4 * 5, now)
                rate > LEAST -> change(rate / 10 * 7, now)
                else -> quickest = quickestLately // Nothing left to lower: the link itself is slower now.
            }
            lookedAt = now
            quickestLately = UNKNOWN
        }
        answer.signalAll()
    }

    /** Holds the next picture back while late ones are on the way. The screen's newest is taken after. */
    fun waitForRoom(): Unit = lock.withLock {
        val until = clock() + 1000
        while (sent.size >= WAITING && clock() - sent.first() > quickest + LATE_MS) {
            val left = until - clock()
            if (left <= 0) return
            answer.await(left, MILLISECONDS)
        }
    }

    private fun change(to: Int, now: Long) {
        rate = to.coerceIn(LEAST, MOST)
        changedAt = now
    }

    private companion object {
        const val MOST = 8_000_000
        const val LEAST = 1_000_000

        /** Longer than the quickest answer by this much is a queue, not the link's own delay. */
        const val LATE_MS = 40
        const val LOOK_EVERY_MS = 150
        const val RAISE_EVERY_MS = 1000

        /** Pictures on the way at most, once they are late: more would only be old when they arrive. */
        const val WAITING = 3
        const val UNKNOWN = Long.MAX_VALUE / 2
    }
}
