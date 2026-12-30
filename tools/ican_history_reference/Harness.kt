package tk.glucodata.drivers.icanhealth

/**
 * Prints the vectors of `ICanHistoryReferenceTests` in `xDrip Tests/ICanProtocolTests.swift` from
 * Glucy's unchanged `ICanHealthHistoryPolicy` (see `run.py`).
 */
fun main() {
    println("# slotRetryDelayMs(sequence, current, failures)")
    val slots = listOf(597 to 600, 540 to 600, 539 to 600, 3 to 600, 5 to 4)
    for ((sequence, current) in slots) {
        val delays = (1..8).map { ICanHealthHistoryPolicy.slotRetryDelayMs(sequence, current, it, false) / 1000 }
        println("delaySeconds($sequence, $current) = $delays")
    }

    println("# dueRecoveryStart(candidates, interval 3, current)")
    val cases = listOf(
        listOf(30, 540, 555) to 600,
        listOf(30, 60) to 600,
        listOf(597, 30) to 600,
        listOf(700, 2) to 600,
        listOf(540, 539) to 600,
    )
    for ((candidates, current) in cases) {
        val start = ICanHealthHistoryPolicy.dueRecoveryStart(candidates.asSequence(), 3, current) { true }
        println("dueRecoveryStart($candidates, $current) = $start")
    }

    println("# preferCoveredTimeline(sessionCandidate - projected in ms, interval)")
    val edge = 300
    val edgeTime = 1_800_000_000_000L
    for ((offset, interval) in listOf(0L to 3, 45_000L to 3, -89_999L to 3, 90_000L to 3, 45_000L to 1, 600_000L to 3)) {
        val projected = edgeTime + (309 - edge) * 60_000L
        val result = ICanHealthHistoryPolicy.preferCoveredTimeline(projected + offset, 309, edge, edgeTime, interval)
        println("preferCovered($offset, $interval) = ${result - projected}")
    }
}
