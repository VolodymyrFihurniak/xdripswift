//
//  CareSensAirKotlinEngine.swift
//  xdrip
//
//  The CareSens Air calibration engine: JugglucoNG's open Kotlin engine (`drivers/caresens/calibration`, GPL-3.0,
//  see THIRD_PARTY_NOTICES.md) compiled into the `Sibionics2Core` XCFramework behind `CareSensAirFacade`, which
//  passes only primitives and strings. This file is the only CareSens Air file that imports the framework, so
//  the rest of the driver and its tests stay pure Swift.
//
//  It turns the 30 raw current samples of a record, the record's time and the skin temperature into a glucose in
//  mg/dL for the sensor's own factory-calibrated curve (slope, `eapp`, `vref` from the factory block). The
//  engine keeps its filters between records, so records must be fed in sequence order and an engine is rebuilt
//  from the journal after a restart (`CareSensAirSession.recover`).
//
//  Never compiled here and never tried on a real sensor; the JVM run of the same Kotlin is what the tests check.
//

import Foundation
import Sibionics2Core

enum CareSensAirEngineError: Error, Equatable {
    case badSamples
    case engine(String)
}

final class CareSensAirKotlinEngine: CareSensAirEngine {

    private let facade = CareSensAirFacade()

    /// Opens an engine from the 446-byte factory block; nil when the block is not valid.
    init?(factoryBlock: [UInt8]) {
        guard factoryBlock.count == CareSensAirFactoryConfig.packedBytes else { return nil }
        guard facade.begin(factoryBlockHex: Self.hex(factoryBlock)), facade.parametersValid() else { return nil }
    }

    /// Builds the factory block from a verified factory transfer (see `CareSensAirFacade.buildFactoryBlock`) and
    /// opens an engine on it.
    static func make(startSeconds: Int64, eapp: Float, vref: Float, wire: [UInt8], chunkSizes: [Int]) -> CareSensAirKotlinEngine? {
        guard let block = buildFactoryBlock(startSeconds: startSeconds, eapp: eapp, vref: vref, wire: wire, chunkSizes: chunkSizes) else { return nil }
        return CareSensAirKotlinEngine(factoryBlock: block)
    }

    /// The 446-byte block JugglucoNG's native builder makes; nil where it refuses.
    static func buildFactoryBlock(startSeconds: Int64, eapp: Float, vref: Float, wire: [UInt8], chunkSizes: [Int]) -> [UInt8]? {
        let text = CareSensAirFacade().buildFactoryBlock(startSeconds: startSeconds, eapp: eapp, vref: vref, wireHex: hex(wire),
                                                         chunkSizes: chunkSizes.map(String.init).joined(separator: ","))
        guard text.count == CareSensAirFactoryConfig.packedBytes * 2 else { return nil }
        return bytes(fromHex: text)
    }

    func process(sequence: Int, timestampSeconds: Int64, samples: [Int], temperatureCelsius: Double) throws -> CareSensAirOutput {
        guard samples.count == 30, samples.allSatisfy({ $0 >= 0 && $0 <= 0xFFFF }) else { throw CareSensAirEngineError.badSamples }
        var words = [UInt8]()
        words.reserveCapacity(60)
        for sample in samples {
            words.append(UInt8(sample & 0xFF))
            words.append(UInt8((sample >> 8) & 0xFF))
        }
        guard facade.process(sequence: Int32(sequence), timestampSeconds: timestampSeconds, samplesHex: Self.hex(words),
                             temperatureCelsius: temperatureCelsius) else {
            throw CareSensAirEngineError.engine(facade.lastFailure())
        }
        let historyCount = Int(facade.resultHistoryCount())
        return CareSensAirOutput(
            sequence: Int(facade.resultSequence()),
            timestampSeconds: facade.resultTimestamp(),
            glucoseMgdl: facade.resultGlucose(),
            rate: facade.resultTrend(),
            error: Int(facade.resultErrorCode()),
            stage: Int(facade.resultDataType()),
            historySequences: (0..<historyCount).map { Int(facade.resultHistorySequence(index: Int32($0))) },
            historyMgdl: (0..<historyCount).map { facade.resultHistoryGlucose(index: Int32($0)) },
            exact: facade.resultExact(),
            usable: facade.resultUsable())
    }

    // MARK: hex

    private static let digits = Array("0123456789abcdef".utf8)

    private static func hex(_ bytes: [UInt8]) -> String {
        var out = [UInt8]()
        out.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func bytes(fromHex text: String) -> [UInt8]? {
        let characters = Array(text.utf8)
        guard characters.count % 2 == 0 else { return nil }
        var result = [UInt8]()
        result.reserveCapacity(characters.count / 2)
        func nibble(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: return c - 48
            case 97...102: return c - 87
            case 65...70: return c - 55
            default: return nil
            }
        }
        var index = 0
        while index < characters.count {
            guard let high = nibble(characters[index]), let low = nibble(characters[index + 1]) else { return nil }
            result.append((high << 4) | low)
            index += 2
        }
        return result
    }
}
