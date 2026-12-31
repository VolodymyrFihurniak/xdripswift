package tk.glucodata.drivers.sibionics

// Prints the vectors of `xDrip Tests/SibionicsGs1ProTests.swift` from Glucy's unchanged GS1 Pro sources. See run.py.

private val p = SibionicsV3Protocol
private val mac = hexBytes("B77F87E25AF1")
private val iv = p.registeredIv(mac)
private val cnKey = "GKSHGDU0TYA456G4".toByteArray(Charsets.US_ASCII)
private val euKey = "THE544U0TYITE461".toByteArray(Charsets.US_ASCII)

private fun hexBytes(s: String): ByteArray = ByteArray(s.length / 2) { s.substring(it * 2, it * 2 + 2).toInt(16).toByte() }

private fun hex(b: ByteArray): String = b.joinToString("") { "%02X".format(it.toInt() and 0xFF) }

private fun enc(plain: ByteArray): ByteArray = p.applyCipher(SibionicsV3Protocol.FrameCipher.REGISTERED, iv, plain)

private fun u16le(v: Int) = byteArrayOf(v.toByte(), (v shr 8).toByte())

private fun i32le(v: Long) = ByteArray(4) { i -> ((v ushr (i * 8)) and 0xFF).toByte() }

private fun clockPayload(activation: Long): ByteArray =
    byteArrayOf(3) + u16le(7) + i32le(activation) + i32le(1_700_000_100L) + i32le(1_699_999_000L) + u16le(42)

private fun record(seed: Int): ByteArray = ByteArray(16) { (seed + it).toByte() }

private fun page(cmd: Int, start: Int, count: Int, trailer: Int): ByteArray {
    var payload = byteArrayOf(count.toByte())
    if (count > 0) {
        payload += u16le(start)
        repeat(count) { payload += record(start + it) }
        payload += u16le(trailer)
    } else {
        payload += byteArrayOf(0, 0, 0, 0)
    }
    return p.frame(cmd, payload)
}

private class Script(
    keys: List<Pair<String, ByteArray>>,
    sens: String?,
    cursor: Int,
    verified: Boolean,
) {
    var now = 1_700_000_000L
    val session = SibionicsGs1ProSession(
        mac, keys, p.userIdBytes("123456789"), sens?.let { p.sensCodeBytes(it) }, { now }, cursor, verified,
    )

    private fun report(actions: List<SibionicsGs1ProSession.Action>) {
        for (action in actions) {
            when (action) {
                is SibionicsGs1ProSession.Action.Send -> println("S ${hex(action.wire)}")
                is SibionicsGs1ProSession.Action.Page -> println(
                    "P ${"%02X".format(action.cmd)} " + action.records.joinToString(" ") {
                        "${it.index}:${it.reindex}:${it.temp}:${it.current}:${it.displayGlucose}:${it.presentCstate}:${it.dstate}"
                    },
                )
                is SibionicsGs1ProSession.Action.Failed -> println("F")
                else -> Unit
            }
        }
        println("= ${session.currentState} ${session.hasPendingHistory()}")
    }

    fun start() { println("> start"); report(session.start()) }
    fun input(bytes: ByteArray) { println("> in ${hex(bytes)}"); report(session.onNotification(bytes)) }
    fun timeout() { println("> timeout"); report(session.onStepTimeout()) }
    fun advance(seconds: Int) { println("> advance $seconds"); now += seconds }
    fun next() { println("> next"); report(session.requestNextPage()) }
    fun authOk() { start(); input(enc(p.frame(0xE2, byteArrayOf(1, 0)))) }
}

private fun script(name: String, keys: List<Pair<String, ByteArray>>, sens: String?, cursor: Int, verified: Boolean, body: Script.() -> Unit) {
    println("# script $name")
    Script(keys, sens, cursor, verified).body()
}

fun main() {
    val both = listOf("cn" to cnKey, "eu" to euKey)
    val cn = listOf("cn" to cnKey)

    println("# userid")
    for (id in listOf("123456789", "9223372036854775807", "9223372036854775808", "18446744073709551615", "0", "abc123", "12a")) {
        println("$id ${hex(p.userIdBytes(id))}")
    }
    println("# sens")
    for (code in listOf("1A2B", " 0x458c ", "45 8C", "458C", "45-8C", "45C", "xyz9", "0X12AB")) {
        println("'$code' ${p.sensCodeBytes(code)?.let { hex(it) } ?: "null"}")
    }

    println("# builders")
    val userId = p.userIdBytes("123456789")
    for ((name, key) in both) {
        println("auth-$name-plain ${hex(p.buildAuthId(SibionicsV3Protocol.FrameCipher.PLAIN, null, 0, mac, userId, key))}")
        println("auth-$name-registered ${hex(p.buildAuthId(SibionicsV3Protocol.FrameCipher.REGISTERED, iv, 0, mac, userId, key))}")
    }
    for (subtype in listOf(3, 14, 18)) {
        println("sysinfo$subtype ${hex(p.buildSysInfoQuery(SibionicsV3Protocol.FrameCipher.PLAIN, null, subtype))}")
    }
    println("bindin ${hex(p.buildBindInSingleSens(SibionicsV3Protocol.FrameCipher.PLAIN, null, 1_700_000_000L, userId, p.sensCodeBytes("458C")!!))}")
    for (first in listOf(0, 43, 0x1234, 65535)) {
        println("getdata$first ${hex(p.buildGetSingleData(SibionicsV3Protocol.FrameCipher.PLAIN, null, true, first, 10))}")
    }

    script("activation", both, "1A2B", 0, true) {
        authOk()
        input(enc(p.frame(0xF0, clockPayload(0))))
        input(enc(p.frame(0x38, byteArrayOf(1, 0) + i32le(1_700_000_005L) + byteArrayOf(0))))
        input(enc(page(0x39, 0, 10, 5)))
        input(enc(page(0x39, 10, 5, 0)))
        advance(10); next()
        advance(25); next()
        input(enc(page(0x32, 15, 1, 0)))
        advance(100); next()
    }
    script("resume", cn, "1A2B", 100, true) {
        authOk()
        input(enc(p.frame(0xF0, clockPayload(1_699_000_000L))))
        input(enc(p.frame(0x39, byteArrayOf(0, 5))))
        advance(31); next()
        input(enc(p.frame(0x39, byteArrayOf(0, 2))))
        advance(100); next()
    }
    script("failover", both, "1A2B", 0, true) {
        start()
        input(enc(p.frame(0xE2, byteArrayOf(0, 4))))
        timeout()
        timeout()
    }
    script("plain", cn, "458C", 0, true) {
        start()
        timeout()
        input(p.frame(0xE2, byteArrayOf(1, 0)))
        input(p.frame(0xF0, clockPayload(0)))
        input(p.frame(0x38, byteArrayOf(0, 3) + i32le(0) + byteArrayOf(0)))
    }
    script("fragments", cn, "1A2B", 99, true) {
        authOk()
        input(enc(p.frame(0xF0, clockPayload(1_699_000_000L))))
        val wire = enc(page(0x39, 100, 2, 7))
        input(wire.copyOfRange(0, 5))
        input(wire.copyOfRange(5, 20))
        input(wire.copyOfRange(20, wire.size))
        input(enc(p.frame(0x39, byteArrayOf(1, 0))))
        input(enc(page(0x39, 102, 7, 0)))
        input(enc(page(0x32, 109, 1, 0)) + enc(page(0x32, 110, 1, 0)))
    }
    script("clock-timeouts", cn, "1A2B", 0, true) {
        authOk()
        timeout()
        timeout()
        timeout()
    }
    script("no-label", cn, null, 0, true) {
        authOk()
        input(enc(p.frame(0xF0, clockPayload(0))))
        input(enc(p.frame(0x39, byteArrayOf(0, 6))))
        advance(100); next()
    }
    script("unverified", cn, "1A2B", 0, false) {
        authOk()
        input(enc(p.frame(0xF0, clockPayload(0))))
        input(enc(page(0x39, 0, 0, 0)))
        advance(31); next()
    }
    script("late-clock", cn, "1A2B", 0, true) {
        authOk()
        timeout()
        input(enc(p.frame(0xF0, clockPayload(1_699_000_000L))))
        input(enc(p.frame(0xF0, clockPayload(1_699_000_001L))))
    }

    println("# label")
    val labels = listOf(
        "\u001D01069728316429921126052117271120" + "10LTD2260517B\u001D210D2S2260517FR79\u001D240GJ8TV9X458C",
        "]d201069728316429921126052117271120" + "10ltd2260517b^]210d2s2260517fr79^]240gj8tv9x458c",
        "01069728316429921126052117271120" + "10LTD2260517B" + "210D2S2260517FR79" + "240GJ8TV9X458C",
        "01069728316429921126052117271120" + "10LTD2260517B\u001D210D2S2260517FR79",
    )
    for (label in labels) {
        val udi = LabelReference.parse(label)
        println(
            udi?.let { "${it.batch} ${it.serial} ${it.additional} ${it.connectionCode} ${it.sensToken} ${it.bleIdentity}" }
                ?: "null",
        )
    }
    println("# policy-first-record")
    val records = (0..2).map {
        SibionicsV3Protocol.Message.GsRecord(
            index = it, reindex = 2 - it, temp = 370, dump = 0, current = SibionicsGs1ProStoragePolicy.decryptGlucoseField(72), displayGlucose = 72,
            algorithmGlucose = 0, trend = 0, presentCstate = 0, algorithmCstate = 0, tstate = 0, dstate = 1,
            algorithmReserved = 0, ceVoltage = 0, reVoltage = 0,
        )
    }
    val evaluation = SibionicsGs1ProStoragePolicy().evaluate(records)
    println(evaluation.decisions.joinToString(" ") { "${it.index}:${it.autoMgdl}" })
    println("# serial-match")
    for ((expected, read) in listOf("0D2S2260517FR79" to "0d2s2260517fr79", "0D2S2260517FR79" to "B7:7F:87:E2:5A:F1")) {
        println("$expected $read ${LabelReference.serialMatches(expected, read)}")
    }
}
