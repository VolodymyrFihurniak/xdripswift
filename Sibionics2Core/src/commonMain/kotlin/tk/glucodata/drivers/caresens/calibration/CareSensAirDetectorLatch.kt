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

internal object CareSensAirDetectorLatch {
    /** Errors 1, 2 and 4 clear on rejection or on a sequence gap without a fresh trigger. */
    fun consecutive(previous: Boolean, triggered: Boolean, consecutive: Boolean, accepted: Boolean): Boolean =
        accepted && (triggered || (previous && consecutive))

    /** Errors 16 and 32 retain their state. Reporting on rejection is detector-specific. */
    fun permanent(previous: Boolean, triggered: Boolean): Boolean = previous || triggered
}
