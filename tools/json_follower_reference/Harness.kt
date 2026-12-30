// Harness for tools/json_follower_reference/run.py, which puts the extracted Glucy code at the marker
// lines below (functions of ApiGlucoseSourceManager, its Reading class, normalizeUrl).

package ref

import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject

private const val TAG = "ref"

private object Log {
    fun w(tag: String, message: String) {}
    fun i(tag: String, message: String) {}
}

object VirtualGlucoseSensorBridge {
//@@READING@@
}

object Registry {
//@@NORMALIZE_URL@@
}

class Parser(private val nowMillis: Long) {
    private val MGDL_PER_MMOLL = 18.0182f
    private val MIN_REASONABLE_TIMESTAMP_MS = 946_684_800_000L
    private val MAX_FUTURE_TIMESTAMP_DRIFT_MS = 10L * 60L * 1000L

    var pendingIobSnapshot: ApiIobSnapshot.RemoteIob? = null

    private fun importJournalPayload(raw: String): Int = 0

//@@FUNCTIONS@@

    fun poll(body: String, format: String): List<VirtualGlucoseSensorBridge.Reading> {
        pendingIobSnapshot = null
        val readings = if (format == "gluco_watch_text") parseGlucoWatchText(body) else parseOutboundJson(body)
        return readings.distinctBy { it.timestampMs }.sortedBy { it.timestampMs }
    }
}

private fun number(value: Float): String = if (value.isNaN()) "nil" else value.toString()

fun main(args: Array<String>) {
    val input = JSONObject(java.io.File(args[0]).readText(Charsets.UTF_8))
    val now = input.getLong("now")
    val cases = input.getJSONArray("cases")
    for (index in 0 until cases.length()) {
        val case = cases.getJSONObject(index)
        val name = case.getString("name")
        val parser = Parser(now)
        try {
            val readings = parser.poll(case.getString("body"), case.getString("format"))
            val values = readings.joinToString(";") { "${it.timestampMs}:${it.primaryGlucoseMgdl}" }
            val iob = parser.pendingIobSnapshot?.let {
                "${number(it.iobUnits)},${number(it.eiobUnits)},${number(it.cobGrams)},${it.timestampMillis}"
            } ?: "nil"
            println("VEC|$name|ok|$values|$iob")
        } catch (t: Throwable) {
            println("VEC|$name|error||nil")
        }
    }
    val urls = input.getJSONArray("urls")
    for (index in 0 until urls.length()) {
        println("URL|$index|${Registry.normalizeUrl(urls.getString(index))}")
    }
}
