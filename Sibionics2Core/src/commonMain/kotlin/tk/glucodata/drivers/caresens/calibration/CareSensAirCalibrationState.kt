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

import kotlin.math.abs
import kotlin.math.sqrt

/** Everything [CareSensAirCalibration] carries from one record to the next. */
class CareSensAirCalibrationState {
    var count = 0
    var previousSequence = 0
    var previousTime = 0L
    var contactCheckStart = 0
    var rejectedSinceAccepted = false
    // Adjusted calibration sequence = raw transmitter sequence + inserted records.
    internal var fillSequenceOffset = 0
    internal var unresolvedFill = false
    internal val previousFillMeans = DoubleArray(3)
    internal var previousFillTemperature = Double.NaN

    // Spike limiter and minute averaging.
    val rawTail = DoubleArray(5)
    val cleanTail = DoubleArray(5)
    val flags = IntArray(6)
    val history60 = DoubleArray(60)
    val history60Time = LongArray(60)
    val previousMedians = DoubleArray(3)

    // Sensitivity-loss compensation.
    var initialSum = 0.0
    var initialCount = 0
    var highPassStarted = false
    var highPassInput = 0.0
    var highPass = 0.0
    var referenceSum = 0.0
    var referenceCount = 0

    // Day-7 glucose statistics (count, Welford mean and M2, above 180, below 70).
    var diabetesCount = 0
    var diabetesMean = 0.0
    var diabetesM2 = 0.0
    var diabetesHigh = 0
    var diabetesLow = 0
    var diabetesLevel = 6
    var diabetesLevelDone = false
    var lastGlucose = 0.0
    var hasLastGlucose = false

    val temperatures = DoubleArray(4) { Double.NaN }

    // Kalman filter.
    val kalman = DoubleArray(3)
    var warmup = 0
    val rates = DoubleArray(4) { Double.NaN }
    var fluctuating = false
    var fluctuationCount = 0
    var previousRescaled = 0.0

    val history = DoubleArray(10)
    val historyTime = LongArray(10)
    val historySequence = IntArray(10)
    val historyRaw = DoubleArray(10) { Double.NaN }

    // Error 4: raw maxima of the newest records with consecutive sequence numbers.
    val lowRawMax = DoubleArray(4)
    var lowRawCount = 0
    var lowError = false
    internal var lowRawTrigger = false
    internal val relativeCurrentLoss = CareSensAirRelativeCurrentLoss()

    // Accepted sequence and rounded glucose history shared by the delay and revision stages.
    val delaySequence = IntArray(24)
    val delayGlucose = DoubleArray(24) { Double.NaN }
    // The delay tests use the updated profile; revision and error 16 use the profile on entry.
    val delayPlasma = DoubleArray(12) { Double.NaN }
    val delayTrendFlags = BooleanArray(7)
    internal var delayConditions = 0
    var previousDelayFlag = false
    var delayPreviousRawMax = Double.NaN
    var delayProfile = 100
    var delayProfileCount = 0
    var delayProfileSum = 0.0
    var delayProfileAbove = 0.0
    var delayProfileInRange = 0.0

    internal val revisedCurrent = CareSensAirRevisedCurrent()
    internal val error16 = CareSensAirError16()
    internal val error1 = CareSensAirError1()
    internal val error2 = CareSensAirError2()

    // Interruption check.
    var timingStarted = false
    var timingSequence = 0
    var timingTime = 0L
    val gap23 = IntArray(4)
    var gap23Count = 0
    val gap60 = IntArray(2)
    var gap60Count = 0
    var timingError = false

    fun addDiabetesSample(v: Double) {
        diabetesCount++
        val d = v - diabetesMean
        diabetesMean += d / diabetesCount
        diabetesM2 += d * (v - diabetesMean)
        if (v > 180) diabetesHigh++
        if (v < 70) diabetesLow++
    }

    fun diabetesLevel(): Int {
        // Needs more than a day of samples.
        if (diabetesCount <= 288) return 6
        // Same operation order as the reference, so values on a threshold agree.
        val above = diabetesHigh.toDouble() / diabetesCount * 100
        val below = diabetesLow.toDouble() / diabetesCount * 100
        val cv = sqrt(diabetesM2 / (diabetesCount - 1)) / diabetesMean * 100
        return when {
            below > 5 || cv > 36 -> 6
            above > 60 -> 5
            above > 30 -> 4
            above >= 15 || cv > 30 -> 3
            above < 5 && cv <= 20 -> 1
            else -> 2
        }
    }

    fun pushGap23(seq: Int) {
        if (gap23Count == 4) gap23.copyInto(gap23, 0, 1, 1 + 3) else gap23Count++
        gap23[gap23Count - 1] = seq
    }

    fun pushGap60(seq: Int) {
        if (gap60Count == 2) gap60[0] = gap60[1] else gap60Count++
        gap60[gap60Count - 1] = seq
    }

    fun toBytes(): ByteArray {
        val o = CareSensAirDataOutput()
        run {
            o.writeInt(VERSION)
            o.writeInt(count); o.writeInt(previousSequence); o.writeLong(previousTime); o.writeInt(contactCheckStart); o.writeBoolean(rejectedSinceAccepted)
            rawTail.forEach(o::writeDouble); cleanTail.forEach(o::writeDouble); flags.forEach(o::writeInt)
            history60.forEach(o::writeDouble); history60Time.forEach(o::writeLong); previousMedians.forEach(o::writeDouble)
            o.writeDouble(initialSum); o.writeInt(initialCount); o.writeBoolean(highPassStarted)
            o.writeDouble(highPassInput); o.writeDouble(highPass); o.writeDouble(referenceSum); o.writeInt(referenceCount)
            o.writeInt(diabetesCount); o.writeDouble(diabetesMean); o.writeDouble(diabetesM2)
            o.writeInt(diabetesHigh); o.writeInt(diabetesLow); o.writeInt(diabetesLevel); o.writeBoolean(diabetesLevelDone)
            o.writeDouble(lastGlucose); o.writeBoolean(hasLastGlucose)
            temperatures.forEach(o::writeDouble)
            kalman.forEach(o::writeDouble); o.writeInt(warmup); rates.forEach(o::writeDouble)
            o.writeBoolean(fluctuating); o.writeInt(fluctuationCount); o.writeDouble(previousRescaled)
            history.forEach(o::writeDouble); historyTime.forEach(o::writeLong); historySequence.forEach(o::writeInt); historyRaw.forEach(o::writeDouble)
            o.writeBoolean(timingStarted); o.writeInt(timingSequence); o.writeLong(timingTime)
            gap23.forEach(o::writeInt); o.writeInt(gap23Count); gap60.forEach(o::writeInt); o.writeInt(gap60Count)
            o.writeBoolean(timingError)
            lowRawMax.forEach(o::writeDouble); o.writeInt(lowRawCount); o.writeBoolean(lowError)
            delaySequence.forEach(o::writeInt); delayGlucose.forEach(o::writeDouble)
            delayPlasma.forEach(o::writeDouble); delayTrendFlags.forEach(o::writeBoolean)
            o.writeBoolean(previousDelayFlag); o.writeDouble(delayPreviousRawMax)
            o.writeInt(delayProfile); o.writeInt(delayProfileCount)
            o.writeDouble(delayProfileSum); o.writeDouble(delayProfileAbove); o.writeDouble(delayProfileInRange)
            revisedCurrent.write(o)
            error16.write(o)
            relativeCurrentLoss.write(o)
            o.writeInt(fillSequenceOffset)
            o.writeBoolean(unresolvedFill)
            previousFillMeans.forEach(o::writeDouble)
            o.writeDouble(previousFillTemperature)
            error1.write(o)
            relativeCurrentLoss.writeExtended(o)
            error2.write(o)
            error16.writeMode(o)
        }
        return o.toByteArray()
    }

    companion object {
        const val VERSION = 11

        /** Restores [toBytes]; null for another format version or a damaged copy. */
        fun fromBytes(data: ByteArray): CareSensAirCalibrationState? = runCatching {
            val s = CareSensAirCalibrationState()
            val i = CareSensAirDataInput(data)
            run {
                val version = i.readInt()
                if (version !in 2..VERSION) return null
                s.count = i.readInt(); s.previousSequence = i.readInt(); s.previousTime = i.readLong(); s.contactCheckStart = i.readInt(); s.rejectedSinceAccepted = i.readBoolean()
                fill(s.rawTail, i); fill(s.cleanTail, i); for (k in s.flags.indices) s.flags[k] = i.readInt()
                fill(s.history60, i); for (k in s.history60Time.indices) s.history60Time[k] = i.readLong(); fill(s.previousMedians, i)
                s.initialSum = i.readDouble(); s.initialCount = i.readInt(); s.highPassStarted = i.readBoolean()
                s.highPassInput = i.readDouble(); s.highPass = i.readDouble(); s.referenceSum = i.readDouble(); s.referenceCount = i.readInt()
                s.diabetesCount = i.readInt(); s.diabetesMean = i.readDouble(); s.diabetesM2 = i.readDouble()
                s.diabetesHigh = i.readInt(); s.diabetesLow = i.readInt(); s.diabetesLevel = i.readInt(); s.diabetesLevelDone = i.readBoolean()
                s.lastGlucose = i.readDouble(); s.hasLastGlucose = i.readBoolean()
                fill(s.temperatures, i)
                fill(s.kalman, i); s.warmup = i.readInt(); fill(s.rates, i)
                s.fluctuating = i.readBoolean(); s.fluctuationCount = i.readInt(); s.previousRescaled = i.readDouble()
                fill(s.history, i); for (k in s.historyTime.indices) s.historyTime[k] = i.readLong()
                for (k in s.historySequence.indices) s.historySequence[k] = i.readInt()
                fill(s.historyRaw, i)
                s.timingStarted = i.readBoolean(); s.timingSequence = i.readInt(); s.timingTime = i.readLong()
                for (k in s.gap23.indices) s.gap23[k] = i.readInt(); s.gap23Count = i.readInt()
                for (k in s.gap60.indices) s.gap60[k] = i.readInt(); s.gap60Count = i.readInt()
                s.timingError = i.readBoolean()
                fill(s.lowRawMax, i); s.lowRawCount = i.readInt(); s.lowError = i.readBoolean()
                if (version == 2) {
                    val maybeFlagged = BooleanArray(10) { i.readBoolean() }
                    i.readBoolean() // legacy referenceMaybeFlagged
                    for (k in 0 until 7) s.delayTrendFlags[k] = maybeFlagged[3 + k]
                    for (k in 0 until 10) {
                        s.delaySequence[14 + k] = s.historySequence[k]
                        val raw = s.historyRaw[k]
                        s.delayGlucose[14 + k] = if (raw.isNaN()) Double.NaN else CareSensAirDelayFlag.roundAwayFromZero(raw)
                    }
                    s.previousDelayFlag = maybeFlagged[9]
                    s.delayPreviousRawMax = if (s.lowRawCount > 0) s.lowRawMax[3] else Double.NaN
                    s.delayProfile = when {
                        s.diabetesLevelDone && s.diabetesCount > 288 -> s.diabetesLevel
                        s.previousSequence >= 864 -> 0
                        else -> 100
                    }
                } else {
                    for (k in s.delaySequence.indices) s.delaySequence[k] = i.readInt()
                    fill(s.delayGlucose, i)
                    fill(s.delayPlasma, i)
                    for (k in s.delayTrendFlags.indices) s.delayTrendFlags[k] = i.readBoolean()
                    s.previousDelayFlag = i.readBoolean()
                    s.delayPreviousRawMax = i.readDouble()
                    s.delayProfile = i.readInt()
                    s.delayProfileCount = i.readInt()
                    s.delayProfileSum = i.readDouble()
                    s.delayProfileAbove = i.readDouble()
                    s.delayProfileInRange = i.readDouble()
                }
                if (version >= 4) {
                    s.revisedCurrent.read(i)
                    s.error16.read(i)
                }
                if (version >= 5) s.relativeCurrentLoss.read(i)
                if (version >= 6) {
                    s.fillSequenceOffset = i.readInt()
                    if (s.fillSequenceOffset !in 0..0xffff) return null
                    s.unresolvedFill = i.readBoolean()
                }
                if (version >= 7) {
                    fill(s.previousFillMeans, i)
                    s.previousFillTemperature = i.readDouble()
                }
                if (version >= 8) {
                    s.error1.read(i)
                }
                // Format 9 is the PR's error-4 extension. The experimental
                // Task 03 branch used the same tag for a different payload.
                if (version == 9 && i.available() != CareSensAirRelativeCurrentLoss.EXTENDED_BYTES) return null
                if (version >= 9) {
                    s.relativeCurrentLoss.readExtended(i)
                }
                if (version >= 10) {
                    s.error2.read(i)
                }
                if (version >= 11) {
                    s.error16.readMode(i)
                }
                if (i.read() != -1) return null
            }
            s
        }.getOrNull()

        private fun fill(target: DoubleArray, i: CareSensAirDataInput) {
            for (k in target.indices) target[k] = i.readDouble()
        }
    }
}
