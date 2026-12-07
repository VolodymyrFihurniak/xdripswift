//
//  CareSensAirEngineBridgeTests.swift
//  xdripTests
//
//  The calibration engine is JugglucoNG's open Kotlin engine, compiled by the XCFramework for iOS. These tests
//  feed it the same records the JVM test `CareSensAirSwiftWiringVectors` feeds (integer arithmetic only, so the
//  records are identical on both sides) and compare the answers with what the JVM run printed: the integers
//  exactly, the glucose to 1e-9 (Kotlin/Native's math library may differ from the JVM's in the last bit).
//  The factory block vector comes from the Python port in tools/caresens_factory_reference.py. Never compared
//  with a real sensor.
//

import XCTest
@testable import xdrip

final class CareSensAirEngineBridgeTests: XCTestCase {

    private typealias Support = CareSensAirTestSupport
    private static let start: Int64 = 1_700_000_000

    /// 72-byte header (library 3, slope100 3.5226 = 0x40617247, ycept 1.0) + 157 + 205 filler bytes.
    private func wire() -> [UInt8] {
        var header = [UInt8](repeating: 0, count: 72)
        header[0] = 1
        header[3] = 0x80
        header[4] = 0x3F
        header[5] = 0x47
        header[6] = 0x72
        header[7] = 0x61
        header[8] = 0x40
        header[71] = 3
        return header + (0..<362).map { UInt8(($0 * 7 + 3) & 0xFF) }
    }

    private func glucoseTenths(_ sequence: Int) -> Int {
        let phase = sequence % 96
        let triangle = phase < 48 ? phase : 96 - phase
        return 900 + triangle * 15
    }

    private func samples(_ sequence: Int) -> [Int] {
        return (0..<30).map { 2800 + glucoseTenths(sequence) + (($0 * 7 + sequence * 3) % 9) - 4 }
    }

    private func temperature(_ sequence: Int) -> Double {
        return 36.0 + Double(sequence % 5) * 0.25
    }

    /// sequence|final sequence|time|usable|glucose bits|trend bits|error|data type|exact|history count (JVM run).
    private let golden: [String] = [
        "1|1|1700000300|true|4057685509e24dd1|4059000000000000|0|0|true|6",
        "2|2|1700000600|true|4057a9d71f0b1ca1|4059000000000000|0|0|true|6",
        "12|12|1700003600|true|405aea92880168dd|3fd137caabc50c66|0|0|true|6",
        "50|50|1700015000|true|4062feae4968a258|bfb0dc7204d60111|0|0|true|6",
        "100|100|1700030000|true|4058644f44d9f947|3fcce329bbbccc44|0|0|true|6",
        "144|144|1700043200|true|4063a491d20b2b93|3fcd062b97d02022|0|0|true|6",
        "200|200|1700060000|true|4059aa8bfceb92e1|3fd1b89e1e81af11|0|0|true|6",
        "288|288|1700086400|true|405612d8d62c54fd|bfcc81c442947344|0|0|true|6",
        "289|289|1700086700|true|40566c3a88d75dfb|bfc0e05125155fcd|0|0|true|6",
        "400|400|1700120000|true|405a55c2a4dee232|3fd0cab166009555|0|0|true|6",
    ]

    func testTheNativeEngineGivesWhatTheJvmRunGave() throws {
        let engine = try XCTUnwrap(CareSensAirKotlinEngine.make(startSeconds: Self.start, eapp: 0.10067, vref: 1.49594,
                                                                 wire: wire(), chunkSizes: [72, 157, 205]))
        var expected = [Int: [String]]()
        for line in golden {
            let parts = line.components(separatedBy: "|")
            expected[Int(parts[0])!] = parts
        }
        var usable = 0
        for sequence in 1...400 {
            let output = try engine.process(sequence: sequence, timestampSeconds: Self.start + 300 * Int64(sequence),
                                            samples: samples(sequence), temperatureCelsius: temperature(sequence))
            if output.usable { usable += 1 }
            guard let parts = expected[sequence] else { continue }
            XCTAssertEqual(output.sequence, Int(parts[1])!, "sequence \(sequence)")
            XCTAssertEqual(output.timestampSeconds, Int64(parts[2])!, "time \(sequence)")
            XCTAssertEqual(output.usable, parts[3] == "true", "usable \(sequence)")
            let glucose = Double(bitPattern: UInt64(parts[4], radix: 16)!)
            let trend = Double(bitPattern: UInt64(parts[5], radix: 16)!)
            XCTAssertEqual(output.glucoseMgdl, glucose, accuracy: 1e-9, "glucose \(sequence)")
            XCTAssertEqual(output.rate, trend, accuracy: 1e-9, "trend \(sequence)")
            XCTAssertEqual(output.error, Int(parts[6])!, "error \(sequence)")
            XCTAssertEqual(output.stage, Int(parts[7])!, "data type \(sequence)")
            XCTAssertEqual(output.exact, parts[8] == "true", "exact \(sequence)")
            XCTAssertEqual(output.historySequences.count, Int(parts[9])!, "history \(sequence)")
        }
        XCTAssertEqual(usable, 400)
    }

    func testTheNativeFactoryBlockBuilderGivesWhatThePythonPortGave() throws {
        // vector "v3_short_chunks": library 3, chunks 72 + 40 + 30
        let wireBytes = Support.bytes(
            """
            010000a03f00002040000000000000000000000000000000004c4f5430303030303031534e30303030303030
            303031323931323331201c00000000000000000000000000000000030910171e252c333a41484f565d646b72
            7980878e959ca3aab1b8bfc6cdd4dbe2e9f0f7fe050c131a4d545b626970777e858c939aa1a8afb6bdc4cbd2
            d9e0e7eef5fc030a1118
            """.replacingOccurrences(of: "\n", with: ""))
        let expectedBlock =
            """
            010000a03f00002040000000000000000000000000000000004c4f5430303030303031534e30303030303030
            303031323931323331080700000000000000000000000000000000030910171e252c333a41484f565d646b72
            7980878e959ca3aab1b8bfc6cdd4dbe2e9f0f7fe050c131a4d545b626970777e858c939aa1a8afb6bdc4cbd2
            d9e0e7eef5fc030a11180000000a058dff000000000000a0050000000000000a00c8000000803f00140aec14
            14050846644c0028009a99193f6c007803000100000000000000000000803f000000001100d0076f0050825a
            506e5a50030000404002172f0b0000003f00000040cdcc4c3dcdcccc3d0000003f2b28252202060408060000
            40406f12833a0c20010a0a7d1d90262101140b060000484400002041cdcc4c3d00002041020a000000400000
            004003004002050500600318000b0017000c00200118000b0024002001cdcccc3d0000003fcdcc4c3e333333
            3fcdcc4c3e0000803f0000003f9a99993e000080bf02000000000600039a99993ea0050000f0410000000000
            000040cdcc0c3fcdcc4cbe180ad7a33e189a99993e1e324601030c0060003333333f173c03020000c03f0000
            003e03f15365
            """.replacingOccurrences(of: "\n", with: "")
        let block = try XCTUnwrap(CareSensAirKotlinEngine.buildFactoryBlock(startSeconds: 1_700_000_003, eapp: 0.125, vref: 1.5,
                                                                             wire: wireBytes, chunkSizes: [72, 40, 30]))
        XCTAssertEqual(Support.hex(block), expectedBlock)
        XCTAssertNil(CareSensAirKotlinEngine.buildFactoryBlock(startSeconds: 0, eapp: 0.125, vref: 1.5, wire: wireBytes, chunkSizes: [72, 40, 30]))
        XCTAssertNil(CareSensAirKotlinEngine.buildFactoryBlock(startSeconds: 1, eapp: 0.125, vref: 1.5, wire: wireBytes, chunkSizes: [71]))
    }

    func testABlockOfTheWrongSizeDoesNotOpenAnEngine() {
        XCTAssertNil(CareSensAirKotlinEngine(factoryBlock: [UInt8](repeating: 0, count: 445)))
    }
}
