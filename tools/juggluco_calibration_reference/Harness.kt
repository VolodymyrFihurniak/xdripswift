package ref

import tk.glucodata.data.calibration.CalPoint
import tk.glucodata.data.calibration.CalibrationMath
import tk.glucodata.data.calibration.CalibrationTuning
import tk.glucodata.data.calibration.before.CalPoint as OldPoint
import tk.glucodata.data.calibration.before.CalibrationMath as OldMath
import tk.glucodata.data.calibration.before.CalibrationTuning as OldTuning

private const val NOW = 1_700_000_000_000L
private const val HOUR = 3_600_000.0
private const val MMOL = 18.01801801801802

private data class Anchor(val hoursBefore: Double, val x: Double, val y: Double)
private data class Scenario(val name: String, val target: Double, val anchors: List<Anchor>)

private val scenarios: List<Scenario> = listOf(
    Scenario("juggluco", 130.0, listOf(
        Anchor(4.0, 90.0, 110.0), Anchor(3.0, 120.0, 105.0), Anchor(2.0, 160.0, 175.0), Anchor(1.0, 220.0, 200.0))),
    Scenario("weightSwitch", 125.0, listOf(Anchor(4.0, 109.0, 231.0), Anchor(1.0, 174.0, 58.0))),
    Scenario("twoAnchor", 130.0, listOf(Anchor(3.0, 100.0, 115.0), Anchor(1.0, 160.0, 150.0))),
    Scenario("coincident", 120.0, listOf(Anchor(2.0, 120.0, 130.0), Anchor(1.0, 120.0, 145.0))),
    Scenario("tightFit", 130.0, listOf(
        Anchor(3.0, 100.01, 100.02), Anchor(2.0, 130.01, 130.02), Anchor(1.0, 160.01, 160.02))),
    Scenario("tightCluster", 130.0, listOf(Anchor(2.0, 128.0, 130.0), Anchor(1.0, 132.0, 135.0))),
    Scenario("oldAnchors", 130.0, listOf(Anchor(48.0, 100.0, 115.0), Anchor(24.0, 160.0, 150.0))),
    Scenario("nearlyCoincident", 130.0, listOf(Anchor(3.0, 100.0, 110.0), Anchor(1.0, 100.0001, 110.0001))),
    // The pair the fork's old display-unit test used: the fingerstick nearest the reading is 5 mg/dL away.
    Scenario("forkGap", 175.0, listOf(Anchor(2.0, 90.0, 100.0), Anchor(1.0, 180.0, 170.0))),
    // A constant +10 error: every fit, offset fallback and anchor offset agree on it (the fork's older test).
    Scenario("constantOffset", 200.0, listOf(
        Anchor(4.0, 100.0, 110.0), Anchor(3.0, 140.0, 150.0), Anchor(2.0, 180.0, 190.0), Anchor(1.0, 220.0, 230.0))),
    // The two-fingerstick case the fork's older test used (110 at 100, 220 at 200, read at 200 two hours after the first).
    Scenario("legacyPair", 200.0, listOf(Anchor(2.0, 100.0, 110.0), Anchor(1.0, 200.0, 220.0))),
    Scenario("fiveSticks", 150.0, listOf(
        Anchor(70.0, 96.0, 104.0), Anchor(52.0, 131.0, 120.0), Anchor(30.0, 175.0, 168.0),
        Anchor(11.0, 142.0, 151.0), Anchor(2.5, 110.0, 122.0))),
    // 14 fingersticks: more than the twelve the median-slope fit looks at.
    Scenario("fourteen", 140.0, (0 until 14).map { i ->
        val x = 80.0 + 11.0 * i
        Anchor(1.0 + 4.5 * i, x, x * 0.95 + 8.0 + (i % 3) * 3.0 - 3.0)
    }),
)

private val algorithms = listOf(
    "sane_weighted_ols", "xdrip_median_slope", "time_weighted_robust_regression",
    "elastic_time_weighted_interpolation", "adaptive_ensemble",
)
private val modes = listOf("fresh", "balanced", "stable")

private fun fmt(v: Double?) = if (v == null) "nil" else v.toString()

private fun evaluate(
    a: String, m: String, target: Double, anchors: List<Anchor>, factor: Double,
): Pair<tk.glucodata.data.calibration.AlgorithmComputation, tk.glucodata.data.calibration.before.AlgorithmComputation> {
    val tuning = CalibrationTuning.DEFAULT.copy(algorithm = a, weightMode = m)
    val oldTuning = OldTuning.DEFAULT.copy(algorithm = a, weightMode = m)
    val pts = anchors.map { CalPoint(it.x * factor, it.y * factor, NOW - (it.hoursBefore * HOUR).toLong()) }
    val old = anchors.map { OldPoint(it.x * factor, it.y * factor, NOW - (it.hoursBefore * HOUR).toLong()) }
    return CalibrationMath.computeAlgorithm(a, target * factor, NOW, pts, tuning) to
        OldMath.computeAlgorithm(a, target * factor, NOW, old, oldTuning)
}

// Same generator in port.py: a 64-bit LCG, the top 53 bits as a double in [0, 1).
private class Lcg(var state: ULong) {
    fun next(): Double {
        state = state * 6364136223846793005UL + 1442695040888963407UL
        return (state shr 11).toDouble() / 9007199254740992.0
    }
}

private fun randomScenario(index: Int): Scenario {
    val rng = Lcg(0x9E3779B97F4A7C15UL xor (index.toULong() * 0x100000001B3UL))
    repeat(3) { rng.next() }
    val count = 2 + (rng.next() * 7).toInt()
    val target = 70.0 + rng.next() * 200.0
    val anchors = (0 until count).map {
        val hours = Math.floor(rng.next() * 72.0 * 4.0) / 4.0
        val x = 60.0 + rng.next() * 250.0
        val y = x * (0.85 + rng.next() * 0.3) + (rng.next() - 0.5) * 30.0
        Anchor(hours, x, y)
    }
    return Scenario("rnd$index", target, anchors)
}

fun main(args: Array<String>) {
    val random = args.firstOrNull() == "random"
    val list = if (random) (0 until 200).map { randomScenario(it) } else scenarios
    for (s in list) {
        println("SCN|${s.name}|${s.target}|" + s.anchors.joinToString(",") { "${it.hoursBefore}:${it.x}:${it.y}" })
    }
    for (s in list) {
        for (a in algorithms) for (m in modes) {
            for ((unit, factor) in listOf("mgdl" to 1.0, "mmol" to 1.0 / MMOL)) {
                val (r, o) = evaluate(a, m, s.target, s.anchors, factor)
                println("VEC|${s.name}|$a|$m|$unit|new=${r.prediction / factor}|old=${o.prediction / factor}" +
                    "|anchor=${fmt(r.anchorInfluence)}|conf=${fmt(r.confidence)}")
            }
        }
    }
    if (random) return

    // The continuity probes of JugglucoNG's AdaptiveEnsembleUnitTests, with the margins they leave.
    fun predict(anchors: List<Anchor>, target: Double, algorithm: String) =
        evaluate(algorithm, "fresh", target, anchors, 1.0).first.prediction
    val conflicting = listOf(Anchor(3.0, 100.0, 130.0), Anchor(1.0, 160.0, 100.0))
    val steps = (0..120).map { predict(conflicting, 100.0 + it * 0.5, "sane_weighted_ols") }
    println("CONT|maxStep(<1.0)|${steps.zipWithNext().maxOf { Math.abs(it.second - it.first) }}")
    val two = listOf(Anchor(2.0, 100.0, 120.0), Anchor(1.0, 160.0, 140.0))
    println("CONT|saneJump(<0.01)|" + Math.abs(predict(two, 127.5001, "sane_weighted_ols") - predict(two, 127.4999, "sane_weighted_ols")))
    for (a in listOf("elastic_time_weighted_interpolation", "adaptive_ensemble")) {
        println("CONT|midpointJump(<0.5)|$a|" + Math.abs(predict(two, 130.0001, a) - predict(two, 129.9999, a)))
    }
}
