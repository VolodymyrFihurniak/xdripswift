package tk.glucodata.drivers.caresens

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import tk.glucodata.drivers.caresens.calibration.CareSensAirCalibration
import tk.glucodata.drivers.caresens.calibration.CareSensAirScenarios

/** The facade must give exactly what the engine gives; the engine itself is checked by the reference fixtures. */
class CareSensAirFacadeTest {
    // Spec of the "life-normal" fixture (JugglucoNG), shortened to two days.
    private val spec = CareSensAirScenarios.Spec(
        mapOf(
            "clock_jump" to 0, "clock_jump_at" to -1, "decay" to 1.0, "dropout_max" to 40, "dropout_min" to 3,
            "dropout_permille" to 0, "eapp" to 0.10067, "gap_max" to 1, "gap_permille" to 0, "hi" to 180,
            "jitter" to 0, "knot_max" to 300, "knot_min" to 60, "lo" to 70, "noise" to 12, "readings" to 576,
            "seed" to 101, "slope100" to 3.5226, "spike_permille" to 0, "start" to 1, "temp_hi" to 3650,
            "temp_knot_max" to 200, "temp_knot_min" to 30, "temp_lo" to 3350, "temp_mode" to "vary", "vref" to 1.49594,
        ),
    )

    private fun factoryBlockHex(): String {
        val block = ByteBuffer.allocate(446).order(ByteOrder.LITTLE_ENDIAN)
            .putFloat(5, spec.slope100).putFloat(434, spec.vref).putFloat(438, spec.eapp).array()
        return block.joinToString("") { "%02x".format(it.toInt() and 0xff) }
    }

    private fun samplesHex(adc: IntArray): String =
        adc.joinToString("") { "%02x%02x".format(it and 0xff, (it shr 8) and 0xff) }

    @Test
    fun matchesTheEngineRecordForRecord() {
        val records = CareSensAirScenarios.generate(spec)
        val engine = CareSensAirCalibration(spec.parameters)
        val facade = CareSensAirFacade()
        assertTrue(facade.begin(factoryBlockHex()))
        assertTrue(facade.parametersValid())
        var usable = 0
        for (record in records) {
            val want = engine.process(record)
            assertTrue(facade.process(record.sequence, record.timeSeconds, samplesHex(record.adc), record.temperatureC))
            assertEquals(want.sequenceFinal, facade.resultSequence())
            assertEquals(want.timeSeconds, facade.resultTimestamp())
            assertEquals(want.glucose, facade.resultGlucose(), 0.0)
            assertEquals(want.trend, facade.resultTrend(), 0.0)
            assertEquals(want.errorCode, facade.resultErrorCode())
            assertEquals(want.dataType, facade.resultDataType())
            assertEquals(want.exact, facade.resultExact())
            assertEquals(6, facade.resultHistoryCount())
            assertEquals(want.history[0], facade.resultHistoryGlucose(0), 0.0)
            assertEquals(want.historySequence[5], facade.resultHistorySequence(5))
            if (facade.resultUsable()) usable++
        }
        // Once the contact check and the filters have settled, nearly every record of a clean wear is usable.
        assertTrue(usable > 500, "usable readings: $usable")
        println("CARESENS_FACADE usable=$usable last=${facade.resultGlucose()} seq=${facade.resultSequence()}")
    }

    @Test
    fun gateRefusesWhatJugglucoNGDoesNotPublish() {
        val facade = CareSensAirFacade()
        assertFalse(facade.resultUsable())
        assertFalse(facade.begin("00"))
        assertFalse(facade.process(1, 1_800_000_000L, "00".repeat(60), 34.0))
        // a factory block outside the engine's bounds (slope100 0) gives error 64 and nothing usable
        assertTrue(facade.begin("00".repeat(446)))
        assertFalse(facade.parametersValid())
        assertTrue(facade.process(1, 1_800_000_000L, "00".repeat(60), 34.0))
        assertEquals(CareSensAirCalibration.ERROR_PARAMETERS, facade.resultErrorCode())
        assertFalse(facade.resultUsable())
        // malformed sample text
        assertTrue(facade.begin(factoryBlockHex()))
        assertFalse(facade.process(1, 1_800_000_000L, "zz".repeat(60), 34.0))
        assertFalse(facade.process(1, 1_800_000_000L, "00".repeat(59), 34.0))
    }
}
