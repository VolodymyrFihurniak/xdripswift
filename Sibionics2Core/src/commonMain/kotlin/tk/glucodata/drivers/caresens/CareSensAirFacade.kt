// Public primitive-only bridge to JugglucoNG's open CareSens Air calibration engine for xDripSwift.
package tk.glucodata.drivers.caresens

import tk.glucodata.drivers.caresens.calibration.CareSensAirCalibration
import tk.glucodata.drivers.caresens.calibration.CareSensAirCalibrationState
import tk.glucodata.drivers.caresens.calibration.CareSensAirFactoryParameters

/**
 * One CareSens Air sensor's calibration engine. Swift owns the connection, the raw record journal
 * and the delivery; it opens the engine with the sensor's 446-byte factory block, feeds every raw
 * record in sequence order ([process]) and reads the newest output through the `result...` getters.
 * Nothing but primitives and strings crosses the boundary, and no exception escapes: a record the
 * engine cannot take returns false and [lastFailure] says why.
 *
 * The usability gate is JugglucoNG's `CareSensAirOutput.usable` plus `CareSensAirSession.compute`:
 * an exact result, not a rejected record, no error bit, glucose strictly between 35 and 505 mg/dL, a
 * final sequence in 1..4608 and a measurement time between the legacy clock sentinel and 2^32 - 1.
 */
class CareSensAirFacade {
    private var engine: CareSensAirCalibration? = null
    private var result: CareSensAirCalibration.Result? = null
    private var failure: String = ""

    /** Starts a fresh engine from the packed factory block (892 hex characters). False if it is not one. */
    fun begin(factoryBlockHex: String): Boolean {
        engine = null
        result = null
        failure = ""
        val block = fromHex(factoryBlockHex)
        if (block == null || block.size != CareSensAirFactoryParameters.BLOCK_SIZE) {
            failure = "factory block is not ${CareSensAirFactoryParameters.BLOCK_SIZE} bytes"
            return false
        }
        return try {
            engine = CareSensAirCalibration(CareSensAirFactoryParameters.fromDeviceBlock(block), CareSensAirCalibrationState())
            true
        } catch (error: Exception) {
            failure = error.message ?: "open failed"
            false
        }
    }

    /** The factory block passed the engine's bounds (slope100, vref, eapp); false before [begin]. */
    fun parametersValid(): Boolean = engine?.parameters?.valid ?: false

    fun lastFailure(): String = failure

    /**
     * Runs one raw record through the engine. [samplesHex] is the 30 ADC samples as 120 hex characters
     * of 16-bit little-endian words, exactly as they sit in the 84-byte record. True when the engine ran;
     * the outcome is then in the `result...` getters.
     */
    fun process(sequence: Int, timestampSeconds: Long, samplesHex: String, temperatureCelsius: Double): Boolean {
        val running = engine
        if (running == null) {
            failure = "engine is not open"
            return false
        }
        val bytes = fromHex(samplesHex)
        if (bytes == null || bytes.size != CareSensAirCalibration.SAMPLES * 2) {
            failure = "samples are not ${CareSensAirCalibration.SAMPLES} 16-bit words"
            return false
        }
        return try {
            val adc = IntArray(CareSensAirCalibration.SAMPLES) {
                (bytes[2 * it].toInt() and 0xff) or ((bytes[2 * it + 1].toInt() and 0xff) shl 8)
            }
            result = running.process(CareSensAirCalibration.Record(sequence, timestampSeconds, adc, temperatureCelsius))
            true
        } catch (error: Exception) {
            result = null
            failure = error.message ?: "calculation failed"
            false
        }
    }

    fun hasResult(): Boolean = result != null

    /** The final sequence number (the raw one plus the records the engine filled in). */
    fun resultSequence(): Int = result?.sequenceFinal ?: 0

    fun resultTimestamp(): Long = result?.timeSeconds ?: 0L

    /** mg/dL; meaningful only when [resultUsable]. */
    fun resultGlucose(): Double = result?.glucose ?: Double.NaN

    /** mg/dL per minute; 100 when the engine has no trend (NO_TREND). */
    fun resultTrend(): Double = result?.trend ?: Double.NaN

    fun resultErrorCode(): Int = result?.errorCode ?: 0

    /** 0 normal, 2 rejected record (sensor contact), 4 trend-withholding delay. */
    fun resultDataType(): Int = result?.dataType ?: 0

    fun resultExact(): Boolean = result?.exact ?: false

    /** The glucose may be shown: see the class comment. */
    fun resultUsable(): Boolean {
        val r = result ?: return false
        return r.exact && r.dataType != 2 && r.errorCode == 0 && r.glucose.isFinite() &&
            r.glucose > 35.0 && r.glucose < 505.0 &&
            r.sequenceFinal.toLong() in 1..MAX_SEQUENCE &&
            r.timeSeconds in LEGACY_CLOCK_SENTINEL..0xFFFFFFFFL
    }

    /** The six newest smoothed history values the engine produced (JugglucoNG rewrites them in its history). */
    fun resultHistoryCount(): Int = result?.history?.size ?: 0

    fun resultHistorySequence(index: Int): Int = result?.historySequence?.getOrNull(index) ?: 0

    fun resultHistoryGlucose(index: Int): Double = result?.history?.getOrNull(index) ?: Double.NaN

    /**
     * Builds the 446-byte factory block the engine opens from, the way JugglucoNG's native
     * `buildManagedAirFactory` does: the default `DeviceInfo2Obj` values, then the sensor start, `eapp` and
     * `vref` (from the start-info reply), then the verified factory transfer ([wireHex], 72 to 726 bytes)
     * cut at [chunkSizes] (comma separated wire chunk sizes: the first is the 72-byte header). The header
     * is copied only when its library version byte (offset 71) is 2 or more, with the stabilisation
     * interval forced to 1800 s; each continuation chunk is copied at a running offset under the library
     * version's limits, so a late chunk can overwrite the three tail fields exactly as the native code
     * does. Returns the block as hex, or an empty string where the native entry point returns nothing.
     */
    fun buildFactoryBlock(startSeconds: Long, eapp: Float, vref: Float, wireHex: String, chunkSizes: String): String {
        if (startSeconds <= 0L || startSeconds > 0xFFFFFFFFL) return ""
        val wire = fromHex(wireHex) ?: return ""
        if (wire.size < HEADER_BYTES || wire.size > MAX_TRANSFER_BYTES) return ""
        val chunks = chunkSizes.split(',').map { it.trim().toIntOrNull() ?: return "" }
        if (chunks.isEmpty() || chunks.size > MAX_CHUNKS || chunks[0] < HEADER_BYTES || chunks[0] > wire.size) return ""

        val block = fromHex(DEFAULT_BLOCK_HEX)!!
        putInt(block, START_OFFSET, startSeconds.toInt())
        putInt(block, EAPP_OFFSET, eapp.toRawBits())
        putInt(block, VREF_OFFSET, vref.toRawBits())

        var offset = 0
        if ((wire[LIBRARY_VERSION_OFFSET].toInt() and 0xff) >= 2) {
            wire.copyInto(block, 0, 0, HEADER_BYTES)
            block[STABILISATION_OFFSET] = (1800 and 0xff).toByte()
            block[STABILISATION_OFFSET + 1] = ((1800 shr 8) and 0xff).toByte()
            offset = HEADER_BYTES
        }
        var position = chunks[0]
        for (index in 1 until chunks.size) {
            val length = chunks[index]
            if (length < 0 || length > wire.size - position) return ""
            // The library version is a signed byte in the native struct.
            val limit = if (block[LIBRARY_VERSION_OFFSET].toInt() >= 2) {
                if (offset == HEADER_BYTES) 157 else 205
            } else {
                if (offset != 0) 125 else 202
            }
            val count = minOf(limit, length, BLOCK_BYTES - offset)
            if (count > 0) {
                wire.copyInto(block, offset, position, position + count)
                offset += count
            }
            position += length
        }
        return toHex(block)
    }

    companion object {
        private const val HEADER_BYTES = 72
        private const val MAX_TRANSFER_BYTES = 726
        private const val MAX_CHUNKS = 655
        private const val BLOCK_BYTES = 446
        private const val LIBRARY_VERSION_OFFSET = 71
        private const val STABILISATION_OFFSET = 53
        private const val VREF_OFFSET = 434
        private const val EAPP_OFFSET = 438
        private const val START_OFFSET = 442

        private const val HEX_DIGITS = "0123456789abcdef"

        private fun toHex(bytes: ByteArray): String {
            val out = StringBuilder(bytes.size * 2)
            for (byte in bytes) {
                val value = byte.toInt() and 0xff
                out.append(HEX_DIGITS[value shr 4]).append(HEX_DIGITS[value and 0x0f])
            }
            return out.toString()
        }

        private fun putInt(block: ByteArray, offset: Int, value: Int) {
            for (k in 0 until 4) block[offset + k] = ((value shr (8 * k)) and 0xff).toByte()
        }

        /** The native `DeviceInfo3Obj` default member values (air.hpp), sensor start 0; 446 bytes. */
        private const val DEFAULT_BLOCK_HEX =
        "010000803f477261400000803f00000000000000000000803f00000000000000" +
        "000000000000000000000000000000000000000000201c2c012c010a12010000" +
        "00fa4300002042030318000000001e050102010000000000000000000000803f" +
        "00000000000000000000803f00000000000000000000803f640001000100015a" +
        "0100000000000000000000803f000000000a058dff000000000000a005000000" +
        "0000000a00c8000000803f00140aec1414050846644c0028009a99193f6c0078" +
        "03000100000000000000000000803f000000001100d0076f0050825a506e5a50" +
        "030000404002172f0b0000003f00000040cdcc4c3dcdcccc3d0000003f2b2825" +
        "220206040806000040406f12833a0c20010a0a7d1d90262101140b0600004844" +
        "00002041cdcc4c3d00002041020a000000400000004003004002050500600318" +
        "000b0017000c00200118000b0024002001cdcccc3d0000003fcdcc4c3e333333" +
        "3fcdcc4c3e0000803f0000003f9a99993e000080bf02000000000600039a9999" +
        "3ea0050000f0410000000000000040cdcc0c3fcdcc4cbe180ad7a33e189a9999" +
        "3e1e324601030c0060003333333f173c0302f67abf3f132cce3d00000000"
        /** JugglucoNG `CARESENS_LEGACY_CLOCK_SENTINEL`: transmitter times below it are not real clock readings. */
        const val LEGACY_CLOCK_SENTINEL = 31_532_400L

        /** JugglucoNG `CareSensAirFactoryConfig.MAX_SEQUENCE`: 16 days of five-minute readings. */
        const val MAX_SEQUENCE = 4608L

        private fun fromHex(text: String): ByteArray? {
            if (text.length % 2 != 0) return null
            val out = ByteArray(text.length / 2)
            for (index in out.indices) {
                val high = text[2 * index].digitToIntOrNull(16) ?: return null
                val low = text[2 * index + 1].digitToIntOrNull(16) ?: return null
                out[index] = ((high shl 4) or low).toByte()
            }
            return out
        }
    }
}
