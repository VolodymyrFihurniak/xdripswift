// Prints the vectors used by `SibionicsGs3ProtocolTests.swift` and `SibionicsGs3SessionTests.swift`, computed with
// Glucy's unchanged GS3 sources (run.py copies them next to this file). The page scenarios below walk the same steps as
// `SibionicsGs3BleManager.processPage`, using only the reference's own parser, storage policy and timing functions.
package tk.glucodata.drivers.sibionics

import tk.glucodata.drivers.sibionics.SibionicsGs3Protocol.FrameCipher

private const val MINUTE = 60_000L
private const val NOW = 1_800_000_000_000L
private const val SENTINEL = 0xFF01

private fun hex(bytes: ByteArray): String = bytes.joinToString(" ") { "%02X".format(it.toInt() and 0xFF) }
private fun bytes(text: String): ByteArray =
    text.split(' ').filter { it.isNotBlank() }.map { it.toInt(16).toByte() }.toByteArray()

private fun le16(value: Int) = byteArrayOf((value and 0xFF).toByte(), ((value ushr 8) and 0xFF).toByte())

/** One 16 byte record; `current` is given in plain mmol/L x10 and layered the way the sensor sends it. */
private fun record(
    current: Int,
    display: Int = SENTINEL,
    deliveryState: Int = 1,
    presentCstate: Int = 0,
    temperature: Int = 350,
    trend: Int = 2,
): ByteArray = le16(temperature) + le16(10073) + le16(current xor 0x2CFC) + le16(display) + le16(0x2CFC) +
    byteArrayOf((trend or (presentCstate shl 3)).toByte(), ((deliveryState shl 2) or (1 shl 5)).toByte()) +
    le16(10990) + le16(11106)

private fun pageFrame(cmd: Int, start: Int, trailer: Int, records: List<ByteArray>): ByteArray {
    var payload = byteArrayOf(records.size.toByte()) + le16(start)
    records.forEach { payload += it }
    payload += le16(trailer)
    return SibionicsGs3Protocol.frame(cmd, payload)
}

private class State(
    var anchorMs: Long = 0L,
    var minIndex: Int = 0,
    var previousAnchorMs: Long = 0L,
    var boundaries: List<Gs3ClockBoundary> = emptyList(),
    var cursor: Int = 0,
    var lastLiveIndex: Int = -1,
    var latestReadingMs: Long = 0L,
    val policy: SibionicsGs1ProStoragePolicy,
)

private fun decisionText(decision: SibionicsGs1ProStoragePolicy.Decision) =
    "i=${decision.index} auto=${decision.autoMgdl} raw=${decision.rawMgdl} temp=${decision.tempC}"

private fun process(label: String, state: State, frame: ByteArray, now: Long, nextCursor: Int, isV3: Boolean = true) {
    val page = SibionicsGs3Protocol.parse(frame) as SibionicsGs3Protocol.Message.GlucosePage
    println("== $label page start=${page.startIndex} trailer=${page.trailer} now=$now frame=${hex(frame)}")
    val storable: Set<Int>
    var decisions = emptyList<SibionicsGs1ProStoragePolicy.Decision>()
    var revisions = emptyList<SibionicsGs1ProStoragePolicy.Decision>()
    var plausible = emptyList<SibionicsGs3Protocol.Record>()
    if (isV3) {
        val evaluation = state.policy.evaluate(page.records.mapNotNull { it.toV3GsRecord() })
        decisions = evaluation.decisions
        val decided = decisions.map { it.index }.toSet()
        revisions = state.policy.pendingRevisionDecisions().filter { it.index !in decided }
        storable = decided
        decisions.forEach { println("   decision ${decisionText(it)}") }
        revisions.forEach { println("   revision ${decisionText(it)}") }
    } else {
        plausible = page.records.filter { it.isPlausible }
        storable = plausible.map { it.index }.toSet()
        plausible.forEach { println("   plausible i=${it.index} mgdl=${it.mgdl}") }
    }
    println("   dropped=${page.records.size - storable.size}")
    val reference = page.records.filter { it.index in storable }.minByOrNull { it.ageRecords }
        ?: page.records.minByOrNull { it.ageRecords }?.takeIf { state.anchorMs <= 0L }
    val resolved = reference?.let {
        SibionicsGs3ReadingTime.resolveAnchor(
            state.anchorMs, state.minIndex, it, state.lastLiveIndex, state.cursor, state.latestReadingMs, now,
            state.previousAnchorMs, state.boundaries,
        )
    } ?: SibionicsGs3Anchor(state.anchorMs, state.minIndex, state.previousAnchorMs, state.boundaries)
    val drift = reference?.let {
        SibionicsGs3ReadingTime.backwardClockDriftMs(resolved.anchorMs, it, state.lastLiveIndex, now)
    }
    println("   anchor=${resolved.anchorMs} minIndex=${resolved.minIndex} ref=${reference?.index} drift=$drift")
    var future = 0
    fun time(index: Int, revision: Boolean) = SibionicsGs3ReadingTime.sampleTimeMs(
        index, state.cursor, resolved.anchorMs, resolved.previousAnchorMs, resolved.minIndex, revision,
        resolved.boundaries,
    )
    val readings = if (isV3) decisions.map { it.index } else plausible.map { it.index }
    readings.forEach { index ->
        val sample = time(index, false)
        if (sample != null && sample > now + 2 * MINUTE) future++
        println("   time i=$index sample=$sample")
    }
    revisions.forEach { println("   revisionTime i=${it.index} sample=${time(it.index, true)}") }
    println("   future=$future")
    if (future > 0) return
    state.anchorMs = resolved.anchorMs
    state.minIndex = resolved.minIndex
    state.previousAnchorMs = resolved.previousAnchorMs
    state.boundaries = resolved.boundaries
    state.cursor = nextCursor
    if (isV3) state.policy.commitStored(decisions + revisions)
    val newest = (if (isV3) decisions.filter { it.autoMgdl != null }.map { it.index } else plausible.map { it.index })
        .maxOrNull()
    val newestRecord = page.records.firstOrNull { it.index == newest }
    val newestSample = newest?.let { time(it, false) }
    if (newestRecord != null && newestSample != null && newestRecord.ageRecords == 0 &&
        newestRecord.index > state.lastLiveIndex && kotlin.math.abs(now - newestSample) <= 3 * MINUTE
    ) {
        state.lastLiveIndex = newestRecord.index
        state.latestReadingMs = newestSample
        println("   live i=${newestRecord.index}")
    }
    val pending = state.policy.pendingRevisions.keys
    var watermark = maxOf(state.policy.watermark, nextCursor)
    pending.minOrNull()?.let { watermark = minOf(watermark, maxOf(it - 1, 0)) }
    val floor = state.policy.anchorsSnapshot().entries.lastOrNull { it.key <= watermark }
    println("   after cursor=${state.cursor} watermark=$watermark anchorIndex=${floor?.key} anchorDelta=${floor?.value} pending=$pending")
}

private fun captured(name: String, cmd: Int, index: Int, raw: String) {
    val payload = byteArrayOf(1) + le16(index) + bytes(raw) + le16(0)
    val page = SibionicsGs3Protocol.parse(SibionicsGs3Protocol.frame(cmd, payload)) as SibionicsGs3Protocol.Message.GlucosePage
    val record = page.records.single()
    val v3 = record.toV3GsRecord()!!
    println(
        "captured $name temp=${v3.temp} current=${v3.current} " +
            "currentDecoded=${SibionicsGs1ProStoragePolicy.decryptGlucoseField(v3.current)} " +
            "display=${v3.displayGlucose} algorithm=${v3.algorithmGlucose} trend=${v3.trend} " +
            "presentCstate=${v3.presentCstate} dstate=${v3.dstate} glucoseX10=${record.glucoseX10}",
    )
}

private fun protocolVectors() {
    val mac = bytes("C1 02 03 A4 B5 F6")
    val authV3 = SibionicsGs3Protocol.buildAuthV3(mac)
    val authV2 = SibionicsGs3Protocol.buildAuthV2(mac)
    println("authV3.plain=${hex(authV3)}")
    FrameCipher.entries.forEach { println("authV3.$it=${hex(SibionicsGs3Protocol.applyCipher(it, mac, authV3)!!)}") }
    println("authV2.plain=${hex(authV2)}")
    println("authV2.RC4=${hex(SibionicsGs3Protocol.applyCipher(FrameCipher.RC4, mac, authV2)!!)}")
    val data = ByteArray(53) { (it * 7 + 3).toByte() }
    println("aesOfb53=${hex(SibionicsGs3Protocol.aesOfb(SibionicsGs3Protocol.AUTH_KEY, SibionicsGs3Protocol.registeredIv(mac), data))}")
    println("glucoseKeystream=${hex(SibionicsGs3Protocol.aesOfb(SibionicsGs3Protocol.GLUCOSE_KEY, ByteArray(16), ByteArray(2)))}")
    val time = 0x6543_2101L
    println("bindIn=${hex(SibionicsGs3Protocol.buildBindIn(time))}")
    println("idBind1=${hex(SibionicsGs3Protocol.buildIdBind(1))}")
    println("activate=${hex(SibionicsGs3Protocol.buildActivate(time))}")
    println("time=${hex(SibionicsGs3Protocol.buildTime(time))}")
    println("getDataV3=${hex(SibionicsGs3Protocol.buildGetDataV3(0x1234))}")
    println("getDataV2=${hex(SibionicsGs3Protocol.buildGetDataV2(0x1234))}")
    println("ackE2=${hex(SibionicsGs3Protocol.frame(0xE2, bytes("01 00")))}")
    println("recordHelper=${hex(record(current = 118, display = 115))}")
}

private fun capturedVectors() {
    captured("r600", 0x39, 600, "CA 2D 75 27 D1 2C 36 00 CA 2C 02 04 BD 2A 61 2B")
    captured("r696", 0x39, 696, "B6 2D 77 27 BC 2C 01 FF C6 2C 00 04 C4 2A 61 2B")
    captured("r705", 0x39, 705, "B0 2D 77 27 C5 2C 37 00 CB 2C 01 04 CD 2A 61 2B")
    captured("r707", 0x39, 707, "B2 2D 70 27 BD 2C 01 FF CB 2C 01 04 D6 2A 61 2B")
    captured("r708", 0x32, 708, "B3 2D 75 27 BC 2C 01 FF CB 2C 01 04 D6 2A 61 2B")
}

private fun pageScenarios() {
    // a new sensor's first history page, the next live page, then a rolled back phone clock
    val first = State(policy = SibionicsGs1ProStoragePolicy())
    process(
        "first", first,
        pageFrame(
            0x39, 1, 0,
            listOf(
                record(100, deliveryState = 2), record(101), record(102, display = 99), record(104),
                record(103), record(105, display = 100),
            ),
        ),
        NOW, 6,
    )
    process("next", first, pageFrame(0x32, 7, 0, listOf(record(108))), NOW + MINUTE, 7)
    process("rolledBack", first, pageFrame(0x32, 8, 0, listOf(record(110))), NOW - 9 * MINUTE, 8)

    // raw only minutes, then the sensor's value arrives in a history page and corrects them
    val late = State(policy = SibionicsGs1ProStoragePolicy())
    process("rawOnly", late, pageFrame(0x32, 51, 0, listOf(record(120), record(121))), NOW, 0)
    process("lateAnchor", late, pageFrame(0x39, 50, 2, listOf(record(100, display = 90))), NOW + MINUTE / 2, 50)

    // a live value carried from an earlier correction, then a nearer value of the sensor revises it
    val revised = State(
        anchorMs = NOW - 52 * MINUTE,
        cursor = 49,
        latestReadingMs = NOW - 3 * MINUTE,
        lastLiveIndex = 49,
        policy = SibionicsGs1ProStoragePolicy(initialWatermark = 49, seededAnchors = mapOf(40 to -4)),
    )
    process("seededLive", revised, pageFrame(0x32, 52, 0, listOf(record(121))), NOW, 49)
    process(
        "revision", revised,
        pageFrame(0x39, 50, 1, listOf(record(100, display = 90), record(105))),
        NOW + MINUTE / 2, 51,
    )

    // V2 sensors report finished values in the current field
    val v2 = State(policy = SibionicsGs1ProStoragePolicy())
    process("v2", v2, pageFrame(0x39, 1, 0, listOf(record(55), record(0), record(610))), NOW, 3, isV3 = false)
}

private fun timingVectors() {
    val trend = SibionicsProtocol.Trend.NOT_DETERMINED
    val start = 1_790_200_000_000L
    var state = SibionicsGs3Anchor(start, 0)
    for (index in 51..53) {
        val now = start + (index + (index - 50) * 5) * MINUTE
        state = SibionicsGs3ReadingTime.resolveAnchor(
            state.anchorMs, state.minIndex, SibionicsGs3Protocol.Record(index, 60, trend, 0, byteArrayOf()),
            index - 1, 10, now - 6 * MINUTE, now, state.previousAnchorMs, state.boundaries,
        )
        println("corrections index=$index now=$now anchor=${state.anchorMs} minIndex=${state.minIndex} previous=${state.previousAnchorMs} boundaries=${state.boundaries}")
    }
    for (index in 50..53) {
        val plain = SibionicsGs3ReadingTime.sampleTimeMs(index, 10, state.anchorMs, state.previousAnchorMs, state.minIndex, false, state.boundaries)
        val revision = SibionicsGs3ReadingTime.sampleTimeMs(index, 53, state.anchorMs, state.previousAnchorMs, state.minIndex, true, state.boundaries)
        println("corrections time i=$index plain=$plain revision=$revision")
    }
    println("corrections time51cursor52=${SibionicsGs3ReadingTime.sampleTimeMs(51, 52, state.anchorMs, state.previousAnchorMs, state.minIndex, false, state.boundaries)}")

    val anchor = 1_790_200_000_000L
    val time = anchor + 20 * MINUTE
    val fresh = SibionicsGs3Protocol.Record(21, 60, trend, 0, byteArrayOf())
    val replay = fresh.copy(index = 20)
    val forward = time + 5 * MINUTE
    val overlap = time - 10 * MINUTE
    val after = time + MINUTE
    fun resolve(record: SibionicsGs3Protocol.Record, now: Long, previous: Long = anchor, latest: Long = time, stored: Int = 17) =
        SibionicsGs3ReadingTime.resolveAnchor(previous, 0, record, 20, stored, latest, now)
    println("rollback replayForward=${resolve(replay, forward)}")
    println("rollback overlap=${resolve(fresh, overlap)} drift=${SibionicsGs3ReadingTime.backwardClockDriftMs(anchor, fresh, 20, overlap)}")
    println("rollback after=${resolve(fresh.copy(index = 31), after)}")
    println("rollback forward=${resolve(fresh, forward)} drift=${SibionicsGs3ReadingTime.backwardClockDriftMs(anchor, fresh, 20, forward)}")
    println("rollback initial=${resolve(fresh, forward, previous = 0L, latest = 0L, stored = 0)}")
    val shifted = forward - 21 * MINUTE
    for (index in listOf(17, 18, 21)) {
        println("shifted time i=$index ${SibionicsGs3ReadingTime.sampleTimeMs(index, 17, shifted, anchor, 21)}")
    }
    val backward = anchor - 10 * MINUTE
    for (index in listOf(49, 51, 61)) {
        println("backfill time i=$index ${SibionicsGs3ReadingTime.sampleTimeMs(index, 10, backward, anchor, 61)}")
    }
}

fun main() {
    protocolVectors()
    capturedVectors()
    pageScenarios()
    timingVectors()
}
