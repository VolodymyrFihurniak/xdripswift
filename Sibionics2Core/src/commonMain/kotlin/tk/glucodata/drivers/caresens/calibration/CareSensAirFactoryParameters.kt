/*
 * This file is part of JugglucoNG.
 *
 * JugglucoNG is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free
 * Software Foundation, either version 3 of the License, or (at your option)
 * any later version.
 */

// xDripSwift: vendored from JugglucoNG (GPL-3.0, commit 8b18dc76c). Modified only for portability to Kotlin common code (java.io data streams, System.arraycopy,
// Math.ulp/rint, java.util.Arrays.sort, ByteBuffer replaced; the vendor-checkpoint importer and the oracle statistics dump were removed). See THIRD_PARTY_NOTICES.md.
package tk.glucodata.drivers.caresens.calibration


/**
 * The factory values the engine reads from the 446-byte transmitter block.
 * The detector-parameter survey in docs/caresens-air-handoff records which
 * error bits were exercised and how they responded to changes in that block.
 */
data class CareSensAirFactoryParameters(val slope100: Float, val vref: Float, val eapp: Float) {
    /** Outside these the reference rejects the record with error 64. NaN passes, as there. */
    val valid: Boolean
        get() = !(slope100 < 2.5 || slope100 > 8.1 || vref < 1.4 || vref > 1.6 || eapp < 0.0385 || eapp > 0.11295)

    /** Lot type: 2 for low applied potential, otherwise 1. */
    val lotType: Int get() = if (eapp < 0.075) 2 else 1

    companion object {
        const val BLOCK_SIZE = 446

        /** Reads the packed `air1_opcal4_device_info_t` block (little endian). */
        fun fromDeviceBlock(block: ByteArray): CareSensAirFactoryParameters {
            require(block.size >= BLOCK_SIZE) { "device block is $BLOCK_SIZE bytes" }
            fun float(offset: Int): Float {
                var bits = 0
                for (k in 3 downTo 0) bits = (bits shl 8) or (block[offset + k].toInt() and 0xff)
                return Float.fromBits(bits)
            }
            return CareSensAirFactoryParameters(float(5), float(434), float(438))
        }
    }
}
