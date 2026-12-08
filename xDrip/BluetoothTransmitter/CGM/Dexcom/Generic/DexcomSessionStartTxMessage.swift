//
//  DexcomG6SessionStartTxMessage.swift
//  xDrip
//
//  Created by Dmitry on 08.01.2021.
//  Copyright © 2021 Faifly. All rights reserved.
//

import Foundation

struct DexcomSessionStartTxMessage: TransmitterTxMessage {
    
    let data: Data
    
    init(startDate: Date, transmitterStartDate: Date, dexcomCalibrationParameters: DexcomCalibrationParameters) {
        
        var array = [Int8]()
        
        array.append(Int8(DexcomTransmitterOpCode.sessionStartTx.rawValue))
        
        withUnsafeBytes(of: Int(startDate.timeIntervalSince1970 - transmitterStartDate.timeIntervalSince1970)) {
            array.append(contentsOf: Array($0.prefix(4 * MemoryLayout<Int8>.size)).map { Int8(bitPattern: $0) })
        }
        
        withUnsafeBytes(of: Int(startDate.timeIntervalSince1970)) {
            array.append(contentsOf: Array($0.prefix(4 * MemoryLayout<Int8>.size)).map { Int8(bitPattern: $0) })
        }
        
        if dexcomCalibrationParameters.parameter1 != 0 {
            
            withUnsafeBytes(of: dexcomCalibrationParameters.parameter1) {
                array.append(contentsOf: Array($0.prefix(2 * MemoryLayout<Int8>.size)).map { Int8(bitPattern: $0) })
            }

            withUnsafeBytes(of: dexcomCalibrationParameters.parameter2) {
                array.append(contentsOf: Array($0.prefix(2 * MemoryLayout<Int8>.size)).map { Int8(bitPattern: $0) })
            }
            
        }
        
        let data = array.withUnsafeBufferPointer { Data(buffer: $0) }

        self.data = data.appendingCRC()

    }

    /// - the start command of the preemptive session restart ("time travel"), xDrip+ `SessionStartTxMessage(startTime, dexTime)` without a sensor code
    /// - opcode, transmitter clock value of the start, start time (unix seconds), CRC = 11 bytes, the same layout as the no-code start above
    /// - unlike the initializer above, the transmitter clock value is given and not derived from the start time: xDrip+ sends the clock value of one second after the requested start time
    /// - parameters:
    ///     - startDate : the requested session start, normally in the past
    ///     - transmitterTime : seconds on the transmitter's own clock that go with the start
    init(startDate: Date, transmitterTime: Int) {

        var bytes = [DexcomTransmitterOpCode.sessionStartTx.rawValue]

        bytes.append(contentsOf: DexcomSessionStartTxMessage.littleEndianBytes(of: transmitterTime))

        bytes.append(contentsOf: DexcomSessionStartTxMessage.littleEndianBytes(of: Int(startDate.timeIntervalSince1970)))

        self.data = Data(bytes).appendingCRC()

    }

    /// the low 32 bits of value, least significant byte first
    private static func littleEndianBytes(of value: Int) -> [UInt8] {

        let low = UInt32(truncatingIfNeeded: value)

        return [UInt8(low & 0xFF), UInt8((low >> 8) & 0xFF), UInt8((low >> 16) & 0xFF), UInt8((low >> 24) & 0xFF)]

    }

}
