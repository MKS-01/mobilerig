package io.github.mks01.mobilerig

import java.io.ByteArrayInputStream
import java.io.DataInputStream
import java.io.IOException

/** What can be tried without a phone. `build.sh test` runs it. */
fun main() {
    // Only adb's own user on the phone gets in: not an app, nor Android's system user.
    check(isAdb(2000) && isAdb(0))
    for (uid in listOf(10123, 1000, 1010123, -1)) check(!isAdb(uid)) { "$uid was let in" }

    fun read(vararg bytes: Int) =
        Message.read(DataInputStream(ByteArrayInputStream(ByteArray(bytes.size) { bytes[it].toByte() })), lastKey = 300)
    check(read(1, 1, 9, 255, 255, 0, 0) == Message.Touch(Message.Phase.MOVE, 9, 1f, 0f))
    check(read(2, 1, 0, 187) == Message.Key(true, 187))
    check(read(3, 0, 2, 0xC3, 0xA9) == Message.Text("é"))
    check(read(4) == Message.GotPicture)
    val bad = listOf(
        intArrayOf(9), intArrayOf(0), intArrayOf(1, 3, 0, 0, 0, 0, 0), intArrayOf(1, 0, 10, 0, 0, 0, 0),
        intArrayOf(2, 2, 0, 4), intArrayOf(2, 1, 255, 255), intArrayOf(3, 4, 177) + IntArray(1201), intArrayOf(3, 0, 5, 65),
    )
    for (one in bad) {
        val isRefused = try { read(*one); false } catch (_: IOException) { true }
        check(isRefused) { "${one.take(4)} was taken" }
    }

    // One late answer changes nothing, a while of them lowers the rate, and it comes back after.
    var now = 1000L
    val pace = Pace { now }
    fun answers(took: Long, times: Int) = repeat(times) {
        pace.sent()
        now += took
        pace.answered()
    }
    answers(10, 100)
    answers(100, 1)
    answers(10, 100)
    check(pace.rate == 8_000_000)
    answers(100, 20)
    val low = pace.rate
    check(low < 4_000_000) { "$low" }
    answers(10, 2000)
    check(pace.rate == 8_000_000) { "${pace.rate}" }
    println("mobilerig-android: all passed")
}
