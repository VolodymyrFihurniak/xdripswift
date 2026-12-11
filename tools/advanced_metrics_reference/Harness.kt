package harness

import tk.glucodata.R
import tk.glucodata.ui.GlucosePoint
import tk.glucodata.ui.stats.DayBreakdown
import tk.glucodata.ui.stats.StatsAnalytics
import tk.glucodata.ui.stats.StatsTargets
import java.io.File
import kotlin.math.sqrt

private val targets = StatsTargets()

private fun load(file: File): List<GlucosePoint> = file.readLines().filter { it.isNotBlank() }.map { line ->
    val (timestamp, value) = line.split(",")
    GlucosePoint(value = value.toFloat(), time = "", timestamp = timestamp.toLong())
}

private fun line(dataset: String, name: String, value: Any) = println("VEC|$dataset|$name|$value")

private val labelNames = mapOf(
    R.string.gvi_excellent to "excellent", R.string.gvi_good to "good",
    R.string.gvi_moderate to "moderate", R.string.gvi_poor to "poor",
    R.string.psg_stable to "stable", R.string.psg_elevated to "elevated",
    R.string.psg_low to "low", R.string.psg_unstable to "unstable"
)

/** The numbers StatsViewModel.buildSummary wires together, one call each, on unchanged StatsAnalytics. */
private fun summarise(dataset: String, history: List<GlucosePoint>) {
    val values = history.map { it.value }
    val sorted = values.sorted()
    val count = sorted.size
    val avg = sorted.sum() / count.toFloat()
    val median = if (count % 2 == 0) (sorted[count / 2 - 1] + sorted[count / 2]) / 2f else sorted[count / 2]
    val p25 = StatsAnalytics.percentile(sorted, 0.25f)
    val p75 = StatsAnalytics.percentile(sorted, 0.75f)
    val variance = sorted.fold(0.0) { acc, value -> val diff = value - avg; acc + diff * diff } / count.toDouble()
    val stdDev = sqrt(variance).toFloat()
    val cv = if (avg > 0f) stdDev / avg * 100f else 0f

    val variabilityHistory = StatsAnalytics.toVariabilitySeries(history)
    val variabilityValues = variabilityHistory.map { it.value }
    val variabilityAvg = if (variabilityValues.isNotEmpty()) variabilityValues.average().toFloat() else avg
    val variabilityVariance = if (variabilityValues.isNotEmpty()) {
        variabilityValues.fold(0.0) { acc, value -> val diff = value - variabilityAvg; acc + diff * diff } / variabilityValues.size.toDouble()
    } else variance
    val variabilityStdDev = sqrt(variabilityVariance).toFloat()
    val variabilityCv = if (variabilityAvg > 0f) variabilityStdDev / variabilityAvg * 100f else cv

    val chronological = StatsAnalytics.sortedByTimestampIfNeeded(history)
    line(dataset, "count", count)
    line(dataset, "average", avg)
    line(dataset, "median", median)
    line(dataset, "p25", p25)
    line(dataset, "p75", p75)
    line(dataset, "stdDev", stdDev)
    line(dataset, "cv", cv)
    line(dataset, "cadenceMs", StatsAnalytics.estimateCadenceMillis(chronological))
    line(dataset, "variabilityCount", variabilityHistory.size)
    line(dataset, "variabilitySum", variabilityValues.sumOf { it.toDouble() })
    line(dataset, "variabilityAvg", variabilityAvg)
    line(dataset, "variabilityStdDev", variabilityStdDev)
    line(dataset, "variabilityCv", variabilityCv)

    val gri = StatsAnalytics.glycemiaRiskIndex(values, targets)
    line(dataset, "gri", gri.value)
    line(dataset, "griZone", gri.zone.name)
    line(dataset, "griHypo", gri.hypoComponent)
    line(dataset, "griHyper", gri.hyperComponent)
    line(dataset, "griVeryLow", gri.veryLowPercent)
    line(dataset, "griLow", gri.lowPercent)
    line(dataset, "griHigh", gri.highPercent)
    line(dataset, "griVeryHigh", gri.veryHighPercent)

    val risk = StatsAnalytics.riskIndices(values)
    line(dataset, "lbgi", risk.lbgi)
    line(dataset, "hbgi", risk.hbgi)

    val gvi = StatsAnalytics.calculateGvi(variabilityHistory, variabilityAvg, variabilityStdDev)
    line(dataset, "gvi", gvi.value)
    line(dataset, "gviLabel", labelNames[gvi.labelResId]!!)
    line(dataset, "gviStability", gvi.stability)
    line(dataset, "gviRateOfChange", gvi.rateOfChange)

    val psg = StatsAnalytics.calculatePsg(variabilityHistory, avg, variabilityCv, targets)
    line(dataset, "psgBaseline", psg.baselineMgDl)
    line(dataset, "psgLabel", labelNames[psg.labelResId]!!)
    line(dataset, "psgTrend", psg.trend)
    line(dataset, "psgConfidence", psg.confidence)

    line(dataset, "mage", StatsAnalytics.mage(chronological))
    line(dataset, "modd", StatsAnalytics.modd(chronological))
    line(dataset, "dawn", StatsAnalytics.dawnRise(chronological))
    val days: List<DayBreakdown> = StatsAnalytics.dayBreakdowns(chronological, targets)
    line(dataset, "streak", StatsAnalytics.bestInRangeStreak(days))
    line(dataset, "dayCount", days.size)
    for (threshold in listOf(90f, 95f, 97f, 99f)) {
        line(dataset, "streak@$threshold", StatsAnalytics.bestInRangeStreak(days, threshold))
    }
    days.forEach { day ->
        line(dataset, "day.${day.date}", "${day.readingCount}/${day.tir.inRangePercent}/${day.averageMgDl}/${day.minMgDl}/${day.maxMgDl}")
    }
}

fun main(args: Array<String>) {
    val dir = File(args[0])
    val names = dir.listFiles { file -> file.extension == "csv" }!!.map { it.nameWithoutExtension }.sorted()
    for (name in names) {
        val history = load(File(dir, "$name.csv"))
        summarise(name, history)
    }

    // Period comparison: first seven days against the seven after them, as the view model builds it.
    val typical = load(File(dir, "typical14.csv"))
    val split = typical.first().timestamp + 7L * 86_400_000L
    val previous = typical.filter { it.timestamp < split }.map { it.value }
    val current = typical.filter { it.timestamp >= split }.map { it.value }
    val previousScalars = StatsAnalytics.periodScalars(previous, targets)
    val currentScalars = StatsAnalytics.periodScalars(current, targets)
    for ((tag, scalars) in listOf("previous" to previousScalars, "current" to currentScalars)) {
        line("compare", "$tag.count", scalars.readingCount)
        line("compare", "$tag.average", scalars.averageMgDl)
        line("compare", "$tag.inRange", scalars.inRangePercent)
        line("compare", "$tag.cv", scalars.cvPercent)
        line("compare", "$tag.gri", scalars.griValue)
    }
    val comparison = StatsAnalytics.compare(currentScalars, previousScalars)!!
    line("compare", "inRangeDelta", comparison.inRangeDelta)
    line("compare", "averageDelta", comparison.averageDelta)
    line("compare", "cvDelta", comparison.cvDelta)
    line("compare", "griDelta", comparison.griDelta)

    // JugglucoNG test cases pinned to published definitions.
    val published = buildList {
        repeat(10) { add(40f) }; repeat(10) { add(60f) }; repeat(60) { add(120f) }
        repeat(10) { add(200f) }; repeat(10) { add(300f) }
    }
    val publishedGri = StatsAnalytics.glycemiaRiskIndex(published, targets)
    line("published", "gri", publishedGri.value)
    line("published", "zone", publishedGri.zone.name)
    line("published", "hypo", publishedGri.hypoComponent)
    line("published", "hyper", publishedGri.hyperComponent)
    for (value in listOf(19.9f, 20f, 40f, 60f, 80f)) line("published", "zone@$value", tk.glucodata.ui.stats.GriZone.of(value).name)
    for (value in listOf(40f, 50f, 66f, 112.6f, 300f)) {
        val risk = StatsAnalytics.riskIndices(List(20) { value })
        line("published", "risk@$value", "${risk.lbgi}/${risk.hbgi}")
    }
    val deep = StatsAnalytics.riskIndices(listOf(40f) + List(9) { 110f })
    val shallow = StatsAnalytics.riskIndices(listOf(66f) + List(9) { 110f })
    line("published", "deepLbgi", deep.lbgi)
    line("published", "shallowLbgi", shallow.lbgi)
}
