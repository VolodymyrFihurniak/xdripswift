//
//  FoodPhotoTests.swift
//  xdripTests
//
//  The expected numbers come from `tools/food_photo_reference.py`, a Python port of the depth maths and of
//  the matching and grams arithmetic, run on the same synthetic scenes (a pinhole camera above a table, a
//  plate and a cylinder of food, Float32 depth with +-2 mm noise from a 32-bit LCG). The analytic cylinder
//  volumes in the comments show how close the estimate gets to the truth. Nothing here talks to a model.
//

import XCTest
import UIKit
@testable import xdrip

final class FoodPhotoTests: XCTestCase {
    // MARK: Synthetic scene (mirror of `scene` in the Python reference)

    private struct Lcg {
        var state: UInt32

        mutating func next() -> Double {
            state = state &* 1664525 &+ 1013904223
            return Double(state >> 8) / 16777216.0 * 2.0 - 1.0
        }
    }

    private func scene(width: Int = 160, height: Int = 120, focal: Double = 140.0, cameraHeight: Double = 0.40,
                       plate: (radius: Double, top: Double) = (0.10, 0.015), food: (radius: Double, top: Double) = (0.065, 0.045),
                       tilt: (x: Double, y: Double) = (0.0, 0.0), noise: Double = 0.002, seed: UInt32 = 12345,
                       withObjects: Bool = true) -> FoodDepthMap {
        let centreX = Double(width - 1) / 2
        let centreY = Double(height - 1) / 2
        var lcg = Lcg(state: seed)
        var depth = [Float](repeating: 0, count: width * height)
        for v in 0 ..< height {
            for u in 0 ..< width {
                let jitter = lcg.next() * noise
                var z = cameraHeight
                var hit = false
                if withObjects {
                    let surfaces: [(z: Double, radius: Double)] = [(cameraHeight - food.top, food.radius), (cameraHeight - plate.top, plate.radius)]
                    for surface in surfaces {
                        let x = (Double(u) - centreX) * surface.z / focal
                        let y = (Double(v) - centreY) * surface.z / focal
                        if (x * x + y * y).squareRoot() <= surface.radius {
                            z = surface.z
                            hit = true
                            break
                        }
                    }
                }
                if !hit {
                    let a = (Double(u) - centreX) / focal
                    let b = (Double(v) - centreY) / focal
                    z = cameraHeight / (1 - tilt.x * a - tilt.y * b)
                }
                depth[v * width + u] = Float(z + jitter)
            }
        }
        return FoodDepthMap(width: width, height: height, depth: depth, focalX: focal, focalY: focal, centerX: centreX, centerY: centreY)
    }

    // MARK: Volume

    func testVolumeOfFoodOnAPlate() throws {
        let measurement = try FoodVolumeEstimator.measure(scene()).get()
        // Analytic cylinder: pi * 0.065^2 * 0.030 m = 398.197 mL.
        XCTAssertEqual(measurement.volumeMl, 400.09528165432204, accuracy: 1e-6)
        XCTAssertEqual(measurement.footprintCm2, 133.2109816940816, accuracy: 1e-6)
        XCTAssertEqual(measurement.meanHeightMm, 30.03470709142727, accuracy: 1e-6)
        XCTAssertEqual(measurement.maxHeightMm, 32.03095393418895, accuracy: 1e-6)
        XCTAssertEqual(measurement.plateLevelMm, 15.000000000000002, accuracy: 1e-6)
        XCTAssertEqual(measurement.coverage, 1.0, accuracy: 1e-12)
        XCTAssertEqual(measurement.tableInlierRatio, 1.0, accuracy: 1e-12)
        XCTAssertEqual(measurement.volumeMl, 398.1968688425063, accuracy: 398.1968688425063 * 0.02)
        XCTAssertEqual(measurement.lowMl, measurement.volumeMl * 0.7, accuracy: 1e-9)
        XCTAssertEqual(measurement.highMl, measurement.volumeMl * 1.3, accuracy: 1e-9)
    }

    func testVolumeOfFoodStandingDirectlyOnTheTable() throws {
        let map = scene(plate: (0.10, 0.0), food: (0.065, 0.040), seed: 4242)
        let measurement = try FoodVolumeEstimator.measure(map).get()
        // Analytic cylinder: pi * 0.065^2 * 0.040 m = 530.929 mL (the 5 mm food threshold and the noise cost 3 %).
        XCTAssertEqual(measurement.volumeMl, 515.8020146942674, accuracy: 1e-6)
        XCTAssertEqual(measurement.footprintCm2, 132.24247373006688, accuracy: 1e-6)
        XCTAssertEqual(measurement.meanHeightMm, 39.004262408696434, accuracy: 1e-6)
        XCTAssertEqual(measurement.maxHeightMm, 41.01411424451539, accuracy: 1e-6)
        XCTAssertEqual(measurement.plateLevelMm, 1.0, accuracy: 1e-6)
    }

    func testAnEmptyTiltedTableHasNoFood() {
        let map = scene(tilt: (0.25, 0.10), seed: 777, withObjects: false)
        XCTAssertEqual(FoodVolumeEstimator.measure(map), .failure(.noFood))
    }

    func testNoDepthAtAllHasNoTable() {
        let map = FoodDepthMap(width: 160, height: 120, depth: [Float](repeating: 0, count: 160 * 120), focalX: 140, focalY: 140, centerX: 79.5, centerY: 59.5)
        XCTAssertEqual(FoodVolumeEstimator.measure(map), .failure(.noTable))
    }

    func testAPlateHalfUnmeasuredIsRefused() {
        // Python: coverage 0.5 with the left half of the plate circle zeroed.
        let source = scene(seed: 99)
        var depth = source.depth
        let centreX = Double(source.width - 1) / 2
        let centreY = Double(source.height - 1) / 2
        let radius = FoodVolumeEstimator.regionRadiusFraction * Double(min(source.width, source.height))
        for v in 0 ..< source.height {
            for u in 0 ..< 80 {
                let dx = Double(u) - centreX
                let dy = Double(v) - centreY
                if dx * dx + dy * dy <= radius * radius { depth[v * source.width + u] = 0 }
            }
        }
        let map = FoodDepthMap(width: source.width, height: source.height, depth: depth, focalX: source.focalX, focalY: source.focalY,
                               centerX: source.centerX, centerY: source.centerY)
        XCTAssertEqual(FoodVolumeEstimator.measure(map), .failure(.tooFewMeasurements))
    }

    func testAMismatchedMapIsRefused() {
        let map = FoodDepthMap(width: 10, height: 10, depth: [1, 2, 3], focalX: 100, focalY: 100, centerX: 5, centerY: 5)
        XCTAssertEqual(FoodVolumeEstimator.measure(map), .failure(.tooFewMeasurements))
    }

    // MARK: Sanitising a model's answer

    func testSharesAreScaledToOne() {
        let list = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "rice", share: 3), FoodPhotoGuess(name: "chicken", share: 1)], note: nil)
        let clean = list.sanitised()
        XCTAssertEqual(clean.items.map(\.share), [0.75, 0.25])
    }

    func testBadItemsAreDropped() {
        let list = FoodPhotoGuessList(items: [
            FoodPhotoGuess(name: "  ", share: 0.5),
            FoodPhotoGuess(name: "nan share", share: Double.nan),
            FoodPhotoGuess(name: "zero share", share: 0),
            FoodPhotoGuess(name: "bread", share: 1)
        ], note: "  ok  ")
        let clean = list.sanitised()
        XCTAssertEqual(clean.items.map(\.name), ["bread"])
        XCTAssertEqual(clean.items.first?.share, 1.0)
        XCTAssertEqual(clean.note, "ok")
    }

    func testNumbersAreClamped() {
        let list = FoodPhotoGuessList(items: [
            FoodPhotoGuess(name: "a", share: 1, carbsPer100: -5, proteinPer100: 20, fatPer100: 5, grams: -3),
            FoodPhotoGuess(name: "b", share: 1, carbsPer100: 90, proteinPer100: 40, fatPer100: 30, grams: 5000),
            FoodPhotoGuess(name: "c", share: 0, carbsPer100: 10, proteinPer100: 1, fatPer100: 1, grams: 250)
        ], note: nil)
        let clean = list.sanitised()
        XCTAssertEqual(clean.items.count, 3)
        // A negative carbohydrate is dropped, the others stay.
        XCTAssertNil(clean.items[0].carbsPer100)
        XCTAssertEqual(clean.items[0].proteinPer100, 20)
        XCTAssertNil(clean.items[0].grams)
        // 90 + 40 + 30 g in 100 g is impossible: all three go.
        XCTAssertNil(clean.items[1].carbsPer100)
        XCTAssertNil(clean.items[1].proteinPer100)
        XCTAssertNil(clean.items[1].fatPer100)
        XCTAssertEqual(clean.items[1].grams, 2000)
        // No share but a weight: kept, with a share of 0.
        XCTAssertEqual(clean.items[2].share, 0)
        XCTAssertEqual(clean.items[2].grams, 250)
    }

    func testAtMostTwelveItems() {
        let items = (0 ..< 20).map { FoodPhotoGuess(name: "food \($0)", share: 1) }
        XCTAssertEqual(FoodPhotoGuessList(items: items, note: nil).sanitised().items.count, 12)
    }

    // MARK: Density and matching

    private var english: [FoodItem] { FoodLibrary.parseStaples(FoodLibrary.stapleTable, ukrainian: false) }

    func testDensityComesFromTheCup() throws {
        let rice = try XCTUnwrap(english.first { $0.key == "staple:rice_white_cooked" })
        let density = FoodPhotoMealBuilder.density(of: rice)
        XCTAssertTrue(density.known)
        // 158 g per cup of 236.5882365 mL.
        XCTAssertEqual(density.value, 0.6678269483613992, accuracy: 1e-12)
        let unknown = FoodItem(key: "x", name: "x", carbsPer100: 1, proteinPer100: 0, fatPer100: 0)
        XCTAssertFalse(FoodPhotoMealBuilder.density(of: unknown).known)
        XCTAssertEqual(FoodPhotoMealBuilder.density(of: unknown).value, 1.0)
    }

    func testNamesAreMatchedToTheLibrary() {
        let expected: [(String, String?)] = [
            ("rice", "staple:rice_white_cooked"),
            ("cooked white rice", "staple:rice_white_cooked"),
            ("white rice", "staple:rice_white_cooked"),
            ("brown rice", "staple:rice_brown_cooked"),
            ("rice, dry", "staple:rice_white_dry"),
            ("pasta", "staple:pasta_cooked"),
            ("corn", "staple:sweet_corn"),
            ("potatoes", "staple:potato_boiled"),
            ("mashed potatoes", "staple:mashed_potatoes"),
            ("chicken breast", "staple:chicken_breast"),
            ("broccoli", "staple:broccoli"),
            ("eggs", "staple:egg"),
            ("strawberries", "staple:strawberries"),
            ("oatmeal", "staple:oatmeal_cooked"),
            ("lentils", "staple:lentils_cooked"),
            ("xylophone", nil)
        ]
        let foods = english
        for (name, key) in expected {
            XCTAssertEqual(FoodPhotoMealBuilder.match(name, in: foods)?.key, key, name)
        }
    }

    func testAPersonsOwnFoodWinsAnExactName() {
        let own = FoodItem(key: "custom:rice", name: "Rice", carbsPer100: 30, proteinPer100: 3, fatPer100: 0, source: .custom)
        let library = [own] + english
        XCTAssertEqual(FoodPhotoMealBuilder.match("rice", in: library)?.key, "custom:rice")
    }

    // MARK: Grams

    func testGramsFromVolumeSharesAndDensity() {
        let list = FoodPhotoGuessList(items: [
            FoodPhotoGuess(name: "rice", share: 0.6),
            FoodPhotoGuess(name: "Mystery stew", share: 0.4, carbsPer100: 10, proteinPer100: 2, fatPer100: 3)
        ], note: nil)
        let meal = FoodPhotoMealBuilder.build(list, volumeMl: 300, library: english)
        XCTAssertEqual(meal.lines.count, 2)
        // 300 mL x 0.6 x (158 g / 236.5882365 mL) and 300 mL x 0.4 x the default density 1.0.
        XCTAssertEqual(meal.lines[0].grams, 120.20885070505186, accuracy: 1e-9)
        XCTAssertTrue(meal.lines[0].inLibrary)
        XCTAssertTrue(meal.lines[0].densityKnown)
        XCTAssertEqual(meal.lines[1].grams, 120.0, accuracy: 1e-9)
        XCTAssertEqual(meal.lines[1].food.key, "photo:mystery stew")
        XCTAssertFalse(meal.lines[1].inLibrary)
        XCTAssertFalse(meal.lines[1].densityKnown)
        XCTAssertFalse(meal.usedTypicalPortions)
        XCTAssertEqual(meal.ingredients.map(\.grams), [120, 120])
        // Rice 27.8 g and the stew 10 g of carbohydrate per 100 g, 120 g each.
        XCTAssertEqual(MealTotals(meal.ingredients).carbs, 45.36, accuracy: 1e-9)
    }

    func testWithoutAVolumeTheModelsWeightOrATypicalPortionIsUsed() {
        let list = FoodPhotoGuessList(items: [
            FoodPhotoGuess(name: "rice", share: 0.6),
            FoodPhotoGuess(name: "Mystery stew", share: 0.4, carbsPer100: 10, proteinPer100: nil, fatPer100: nil, grams: 200)
        ], note: nil)
        let meal = FoodPhotoMealBuilder.build(list, volumeMl: nil, library: english)
        // The rice's first household portion is one cup of 158 g.
        XCTAssertEqual(meal.lines[0].grams, 158)
        XCTAssertEqual(meal.lines[1].grams, 200)
        XCTAssertTrue(meal.usedTypicalPortions)
        XCTAssertEqual(meal.lines[1].food.proteinPer100, 0)
    }

    func testAFoodWithoutNumbersIsReportedNotInvented() {
        let list = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "xylophone", share: 1)], note: nil)
        let meal = FoodPhotoMealBuilder.build(list, volumeMl: 300, library: english)
        XCTAssertTrue(meal.lines.isEmpty)
        XCTAssertEqual(meal.unresolved, ["xylophone"])
    }

    func testTheStaplesAreShownInTheDeviceLanguage() throws {
        let rice = try XCTUnwrap(english.first { $0.key == "staple:rice_white_cooked" })
        let shown = FoodItem(key: rice.key, name: "Рис білий варений", carbsPer100: rice.carbsPer100, proteinPer100: rice.proteinPer100,
                             fatPer100: rice.fatPer100, portions: rice.portions, source: .staple)
        let list = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "rice", share: 1)], note: nil)
        let meal = FoodPhotoMealBuilder.build(list, volumeMl: 100, library: english, display: [rice.key: shown])
        XCTAssertEqual(meal.lines.first?.food.name, "Рис білий варений")
    }

    // MARK: Cloud request and answer

    private let sampleInput = FoodPhotoEngineInput(jpeg: Data([1, 2, 3]), labels: [], volumeMl: 400, hint: "pasta", languageCode: "uk")

    func testRequestBody() throws {
        let body = try XCTUnwrap(FoodPhotoCloudCodec.requestBody(model: "claude-opus-5-5", jpeg: Data([1, 2, 3]), input: sampleInput, withFallback: true))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "claude-opus-5-5")
        XCTAssertEqual(json["max_tokens"] as? Int, FoodPhotoCloudCodec.maximumTokens)
        XCTAssertEqual(json["fallbacks"] as? String, "default")
        XCTAssertFalse((json["system"] as? String ?? "").isEmpty)
        let config = try XCTUnwrap(json["output_config"] as? [String: Any])
        let format = try XCTUnwrap(config["format"] as? [String: Any])
        XCTAssertEqual(format["type"] as? String, "json_schema")
        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0]["role"] as? String, "user")
        let content = try XCTUnwrap(messages[0]["content"] as? [[String: Any]])
        XCTAssertEqual(content.count, 2)
        XCTAssertEqual(content[0]["type"] as? String, "image")
        let source = try XCTUnwrap(content[0]["source"] as? [String: Any])
        XCTAssertEqual(source["type"] as? String, "base64")
        XCTAssertEqual(source["media_type"] as? String, "image/jpeg")
        XCTAssertEqual(source["data"] as? String, "AQID")
        let text = try XCTUnwrap(content[1]["text"] as? String)
        XCTAssertTrue(text.contains("about 400 mL"))
        XCTAssertTrue(text.contains("pasta"))
        XCTAssertTrue(text.contains("Ukrainian"))
    }

    func testRequestBodyWithoutFallback() throws {
        let body = try XCTUnwrap(FoodPhotoCloudCodec.requestBody(model: "claude-haiku-5-5", jpeg: Data([1]), input: sampleInput, withFallback: false))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertNil(json["fallbacks"])
        XCTAssertEqual(json["model"] as? String, "claude-haiku-5-5")
    }

    func testRequestHeaders() throws {
        let request = try XCTUnwrap(FoodPhotoCloudCodec.request(apiKey: "sk-test", model: "claude-opus-5-5", jpeg: Data([1]), input: sampleInput, withFallback: true))
        XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "sk-test")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), FoodPhotoCloudCodec.apiVersion)
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-beta"), FoodPhotoCloudCodec.fallbackBeta)
        // The key is a header only: it is not in the body.
        XCTAssertFalse(String(data: request.httpBody ?? Data(), encoding: .utf8)?.contains("sk-test") ?? true)
        let plain = try XCTUnwrap(FoodPhotoCloudCodec.request(apiKey: "sk-test", model: "m", jpeg: Data([1]), input: sampleInput, withFallback: false))
        XCTAssertNil(plain.value(forHTTPHeaderField: "anthropic-beta"))
    }

    func testAFallbackRejectionIsRecognised() {
        let complaint = Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"fallbacks: Extra inputs are not permitted"}}"#.utf8)
        XCTAssertTrue(FoodPhotoCloudCodec.rejectsFallback(status: 400, data: complaint))
        XCTAssertFalse(FoodPhotoCloudCodec.rejectsFallback(status: 500, data: complaint))
        let other = Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"model: not found"}}"#.utf8)
        XCTAssertFalse(FoodPhotoCloudCodec.rejectsFallback(status: 400, data: other))
    }

    func testAnAnswerIsRead() throws {
        let answer = #"{"id":"msg_1","type":"message","role":"assistant","model":"claude-opus-5-5","content":[{"type":"text","text":"{\"items\":[{\"name\":\"rice, white, cooked\",\"share\":0.6,\"carbs_per_100g\":28,\"protein_per_100g\":2.7,\"fat_per_100g\":0.3,\"grams\":0},{\"name\":\"chicken\",\"share\":0.4,\"carbs_per_100g\":0,\"protein_per_100g\":27,\"fat_per_100g\":7,\"grams\":0}],\"note\":\"Chicken with rice.\"}"}],"stop_reason":"end_turn"}"#
        let list = try FoodPhotoCloudCodec.parseResponse(Data(answer.utf8), status: 200)
        XCTAssertEqual(list.items.count, 2)
        XCTAssertEqual(list.items[0].name, "rice, white, cooked")
        XCTAssertEqual(list.items[0].share, 0.6)
        XCTAssertEqual(list.items[0].carbsPer100, 28)
        XCTAssertEqual(list.items[1].carbsPer100, 0)
        XCTAssertEqual(list.items[1].proteinPer100, 27)
        XCTAssertEqual(list.note, "Chicken with rice.")
    }

    func testAnAnswerInACodeFenceIsRead() throws {
        let text = "Here you go:\n```json\n{\"items\": [{\"name\": \"egg\", \"share\": 1}], \"note\": \"\"}\n```"
        let list = try XCTUnwrap(FoodPhotoCloudCodec.parseGuesses(from: text))
        XCTAssertEqual(list.items.map(\.name), ["egg"])
        XCTAssertNil(list.items[0].carbsPer100)
        XCTAssertNil(FoodPhotoCloudCodec.parseGuesses(from: "no json here"))
    }

    func testErrorsAreNamed() {
        func parse(_ text: String, status: Int = 200) throws -> FoodPhotoGuessList {
            try FoodPhotoCloudCodec.parseResponse(Data(text.utf8), status: status)
        }
        XCTAssertThrowsError(try parse(#"{"content":[],"stop_reason":"refusal"}"#)) { XCTAssertEqual($0 as? FoodPhotoEngineError, .refused) }
        XCTAssertThrowsError(try parse(#"{"content":[],"stop_reason":"max_tokens"}"#)) { XCTAssertEqual($0 as? FoodPhotoEngineError, .truncated) }
        XCTAssertThrowsError(try parse(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#, status: 401)) {
            XCTAssertEqual($0 as? FoodPhotoEngineError, .http(status: 401, message: "invalid x-api-key"))
        }
        XCTAssertThrowsError(try parse("not json")) { XCTAssertEqual($0 as? FoodPhotoEngineError, .invalidResponse) }
        XCTAssertThrowsError(try parse(#"{"content":[{"type":"text","text":"sorry"}],"stop_reason":"end_turn"}"#)) {
            XCTAssertEqual($0 as? FoodPhotoEngineError, .invalidResponse)
        }
    }

    func testZeroGramsMeansNotGiven() {
        let list = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "rice", share: 0.5, carbsPer100: 28, proteinPer100: 2.7, fatPer100: 0.3, grams: 0)], note: nil)
        let clean = list.sanitised()
        XCTAssertEqual(clean.items.count, 1)
        XCTAssertNil(clean.items[0].grams)
    }

    // MARK: Prompts

    func testPrompts() {
        XCTAssertTrue(FoodPhotoPrompt.volumeSentence(400).contains("about 400 mL"))
        XCTAssertTrue(FoodPhotoPrompt.volumeSentence(nil).contains("not measured"))
        XCTAssertEqual(FoodPhotoPrompt.cleanedHint("  pasta\nwith  chicken "), "pasta with  chicken")
        XCTAssertEqual(FoodPhotoPrompt.cleanedHint(String(repeating: "a", count: 300)).count, 120)
        let input = FoodPhotoEngineInput(jpeg: nil, labels: [FoodPhotoLabel(identifier: "fried_rice", confidence: 0.62), FoodPhotoLabel(identifier: "plate", confidence: 0.3)],
                                         volumeMl: nil, hint: "", languageCode: "en")
        let prompt = FoodPhotoPrompt.localPrompt(input)
        XCTAssertTrue(prompt.contains("fried rice 0.62"))
        XCTAssertTrue(prompt.contains("plate 0.30"))
        XCTAssertTrue(prompt.contains("not measured"))
        // The on-device answer has a grams field too, so a photo without depth gets weights and not only typical portions.
        XCTAssertTrue(FoodPhotoPrompt.localInstructions.contains("grams, its weight on the plate"))
        XCTAssertEqual(FoodPhotoPrompt.languageName(code: "uk-UA"), "Ukrainian")
        XCTAssertEqual(FoodPhotoPrompt.languageName(code: "de"), "English")
    }

    // MARK: Which engines, in which order

    func testEngineOrder() {
        func order(_ local: Bool, _ available: Bool, _ cloud: Bool, _ key: Bool, _ photo: Bool) -> [FoodPhotoEngineKind] {
            FoodPhotoPipeline.order(localEnabled: local, localAvailable: available, cloudEnabled: cloud, hasKey: key, hasPhoto: photo)
        }
        XCTAssertEqual(order(true, true, true, true, true), [.local, .cloud])
        XCTAssertEqual(order(true, false, true, true, true), [.cloud])
        XCTAssertEqual(order(false, true, true, true, true), [.cloud])
        XCTAssertEqual(order(true, true, false, true, true), [.local])
        XCTAssertEqual(order(true, true, true, false, true), [.local])
        XCTAssertEqual(order(true, true, true, true, false), [.local])
        XCTAssertEqual(order(false, true, false, true, true), [])
    }

    private struct FakeEngine: FoodPhotoEngine {
        let kind: FoodPhotoEngineKind
        let result: Result<FoodPhotoGuessList, FoodPhotoEngineError>

        func identify(_ input: FoodPhotoEngineInput) async throws -> FoodPhotoGuessList { try result.get() }
    }

    private let oneEgg = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "egg", share: 1)], note: nil)

    func testTheLocalAnswerIsUsedAndTheCloudIsNotAsked() async {
        var asked = false
        let outcome = await FoodPhotoPipeline.run(engines: [FakeEngine(kind: .local, result: .success(oneEgg)), FakeEngine(kind: .cloud, result: .success(oneEgg))],
                                                  input: sampleInput) { asked = true; return true }
        XCTAssertFalse(asked)
        let analysis = try? outcome.get()
        XCTAssertEqual(analysis?.engine, .local)
        XCTAssertEqual(analysis?.problems.count, 0)
    }

    func testTheCloudIsTheFallbackAfterAskingThePerson() async {
        var asked = 0
        let outcome = await FoodPhotoPipeline.run(engines: [FakeEngine(kind: .local, result: .failure(.noAnswer)), FakeEngine(kind: .cloud, result: .success(oneEgg))],
                                                  input: sampleInput) { asked += 1; return true }
        XCTAssertEqual(asked, 1)
        let analysis = try? outcome.get()
        XCTAssertEqual(analysis?.engine, .cloud)
        XCTAssertEqual(analysis?.problems.count, 1)
    }

    func testDecliningTheCloudEndsInAFailure() async {
        let outcome = await FoodPhotoPipeline.run(engines: [FakeEngine(kind: .local, result: .failure(.noAnswer)), FakeEngine(kind: .cloud, result: .success(oneEgg))],
                                                  input: sampleInput) { false }
        switch outcome {
        case .success: XCTFail("the cloud was declined")
        case let .failure(failure): XCTAssertEqual(failure.problems.count, 2)
        }
    }

    func testAnEmptyLocalAnswerFallsThrough() async {
        let empty = FoodPhotoGuessList(items: [], note: nil)
        let outcome = await FoodPhotoPipeline.run(engines: [FakeEngine(kind: .local, result: .success(empty)), FakeEngine(kind: .cloud, result: .success(oneEgg))],
                                                  input: sampleInput) { true }
        XCTAssertEqual((try? outcome.get())?.engine, .cloud)
    }

    func testAnAnswerThatMakesNoMealFallsThroughToTheCloud() async {
        let useless = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "xylophone", share: 1)], note: nil)
        let rice = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "rice", share: 1)], note: nil)
        let library = english
        let outcome = await FoodPhotoPipeline.run(engines: [FakeEngine(kind: .local, result: .success(useless)), FakeEngine(kind: .cloud, result: .success(rice))],
                                                  input: sampleInput, confirmCloud: { true },
                                                  isUsable: { !FoodPhotoMealBuilder.build($0, volumeMl: nil, library: library).lines.isEmpty })
        XCTAssertEqual((try? outcome.get())?.engine, .cloud)
        XCTAssertEqual((try? outcome.get())?.problems.count, 1)
    }

    func testAnAnswerThatMakesNoMealIsAFailureWhenNothingElseCanAnswer() async {
        let useless = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "xylophone", share: 1)], note: nil)
        let library = english
        let outcome = await FoodPhotoPipeline.run(engines: [FakeEngine(kind: .local, result: .success(useless))],
                                                  input: sampleInput, confirmCloud: { true },
                                                  isUsable: { !FoodPhotoMealBuilder.build($0, volumeMl: nil, library: library).lines.isEmpty })
        switch outcome {
        case .success: XCTFail("no meal can be made from the answer")
        case let .failure(failure):
            XCTAssertEqual(failure.problems.count, 1)
            // The problem says what the model did name, so that a person (and a log) can see what went wrong.
            XCTAssertTrue(failure.problems[0].contains("\"xylophone\""), failure.problems[0])
        }
    }

    func testNoEnginesIsAFailureWithoutProblems() async {
        let outcome = await FoodPhotoPipeline.run(engines: [], input: sampleInput) { true }
        switch outcome {
        case .success: XCTFail("nothing to ask")
        case let .failure(failure): XCTAssertEqual(failure.problems.count, 0)
        }
    }

    // MARK: Settings, key and image

    func testSettingsDefaults() {
        let suite = "FoodPhotoTests.settings"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        XCTAssertFalse(defaults.experimentalFoodPhotoEnabled)
        XCTAssertTrue(defaults.experimentalFoodPhotoLocal)
        XCTAssertFalse(defaults.experimentalFoodPhotoCloud)
        XCTAssertEqual(defaults.experimentalFoodPhotoModel, "claude-opus-5-5")
        defaults.experimentalFoodPhotoModel = "  claude-haiku-5-5 "
        XCTAssertEqual(defaults.experimentalFoodPhotoModel, "claude-haiku-5-5")
        defaults.experimentalFoodPhotoModel = "   "
        XCTAssertEqual(defaults.experimentalFoodPhotoModel, "claude-opus-5-5")
        defaults.removePersistentDomain(forName: suite)
    }

    /// A phone that downloaded the previous default without choosing a card saved no id and must keep using that model.
    func testPreviousDefaultModelIsKeptWhenItIsTheOneDownloaded() {
        let suite = "FoodPhotoTests.mlxPrevious"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer {
            FoodPhotoMLXSupport.filesCheckForTests = nil
            defaults.removePersistentDomain(forName: suite)
        }
        let previous = FoodPhotoSettings.previousDefaultMLXModel
        let current = FoodPhotoSettings.defaultMLXModel
        XCTAssertEqual(previous, "mlx-community/Qwen2-VL-2B-Instruct-4bit")
        XCTAssertNotNil(FoodPhotoMLXCatalog.models.first { $0.id == previous })

        // Only the previous default is on the phone: it stays the model, and is usable.
        FoodPhotoMLXSupport.filesCheckForTests = { $0 == previous }
        XCTAssertEqual(defaults.experimentalFoodPhotoMLXModel, previous)
        XCTAssertEqual(FoodPhotoMLXSupport.availability(defaults: defaults).available, FoodPhotoMLXSupport.isLinked)
        // Both on the phone, or neither: the new default.
        FoodPhotoMLXSupport.filesCheckForTests = { $0 == previous || $0 == current }
        XCTAssertEqual(defaults.experimentalFoodPhotoMLXModel, current)
        FoodPhotoMLXSupport.filesCheckForTests = { _ in false }
        XCTAssertEqual(defaults.experimentalFoodPhotoMLXModel, current)
        // A card the person chose wins over everything.
        FoodPhotoMLXSupport.filesCheckForTests = { $0 == previous }
        defaults.experimentalFoodPhotoMLXModel = "mlx-community/Qwen2.5-VL-3B-Instruct-4bit"
        XCTAssertEqual(defaults.experimentalFoodPhotoMLXModel, "mlx-community/Qwen2.5-VL-3B-Instruct-4bit")
    }

    func testMLXSettingsAndAvailability() {
        let suite = "FoodPhotoTests.mlx"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        XCTAssertEqual(defaults.experimentalFoodPhotoLocalEngine, .apple)
        defaults.experimentalFoodPhotoLocalEngine = .mlx
        XCTAssertEqual(defaults.experimentalFoodPhotoLocalEngine, .mlx)
        defaults.set("something else", forKey: FoodPhotoSettings.localEngineKey)
        XCTAssertEqual(defaults.experimentalFoodPhotoLocalEngine, .apple)

        XCTAssertEqual(defaults.experimentalFoodPhotoMLXModel, FoodPhotoSettings.defaultMLXModel)
        defaults.experimentalFoodPhotoMLXModel = "  mlx-community/Qwen2.5-VL-3B-Instruct-4bit\n"
        XCTAssertEqual(defaults.experimentalFoodPhotoMLXModel, "mlx-community/Qwen2.5-VL-3B-Instruct-4bit")
        defaults.experimentalFoodPhotoMLXModel = ""
        XCTAssertEqual(defaults.experimentalFoodPhotoMLXModel, FoodPhotoSettings.defaultMLXModel)
        XCTAssertFalse(defaults.experimentalFoodPhotoMLXCellular)
        defaults.experimentalFoodPhotoMLXCellular = true
        XCTAssertTrue(defaults.experimentalFoodPhotoMLXCellular)

        // Usable only when every file of the chosen model is on the phone; without the packages never.
        defer { FoodPhotoMLXSupport.filesCheckForTests = nil }
        FoodPhotoMLXSupport.filesCheckForTests = { _ in false }
        XCTAssertFalse(FoodPhotoMLXSupport.availability(defaults: defaults).available)
        // The files of another model do not count.
        FoodPhotoMLXSupport.filesCheckForTests = { $0 == "mlx-community/Qwen2.5-VL-3B-Instruct-4bit" }
        XCTAssertFalse(FoodPhotoMLXSupport.availability(defaults: defaults).available)
        FoodPhotoMLXSupport.filesCheckForTests = { $0 == FoodPhotoSettings.defaultMLXModel }
        XCTAssertEqual(FoodPhotoMLXSupport.availability(defaults: defaults).available, FoodPhotoMLXSupport.isLinked)
        XCTAssertEqual(FoodPhotoMLXSupport.makeEngine(modelId: FoodPhotoSettings.defaultMLXModel) != nil, FoodPhotoMLXSupport.isLinked)

        // The engine list follows the choice: MLX chosen and its files present gives the local engine, absent gives none.
        defaults.experimentalFoodPhotoEnabled = true
        defaults.experimentalFoodPhotoLocalEngine = .mlx
        defaults.experimentalFoodPhotoCloud = false
        let engines = FoodPhotoEngines.make(defaults: defaults, hasPhoto: true, keys: FoodPhotoMemoryKeyStore())
        XCTAssertEqual(engines.map(\.kind), FoodPhotoMLXSupport.isLinked ? [.local] : [])
        FoodPhotoMLXSupport.filesCheckForTests = { _ in false }
        XCTAssertTrue(FoodPhotoEngines.make(defaults: defaults, hasPhoto: true, keys: FoodPhotoMemoryKeyStore()).isEmpty)
        defaults.removePersistentDomain(forName: suite)
    }

    func testAppleNotReadyNamesTheLanguageWhenItIsNotSupported() {
        let ready = FoodPhotoLocalModel.notReadyReason(languageSupported: true)
        let language = FoodPhotoLocalModel.notReadyReason(languageSupported: false)
        XCTAssertNotEqual(ready, language)
        // The language wording names the language the phone is set to, so that the person can see what to change.
        XCTAssertTrue(language.contains(FoodPhotoLocalModel.languageDescription()))
        XCTAssertFalse(ready.contains(FoodPhotoLocalModel.languageDescription()))
    }

    func testTheSystemsLanguageRefusalIsRecognised() {
        struct Refusal: Error, CustomStringConvertible { var description: String { "unsupportedLanguageOrLocale(Context(debugDescription: \"x\"))" } }
        struct Other: Error, CustomStringConvertible { var description: String { "exceededContextWindowSize" } }
        XCTAssertTrue(FoodPhotoLocalModel.isLanguageError(Refusal()))
        XCTAssertFalse(FoodPhotoLocalModel.isLanguageError(Other()))
    }

    func testAppleFallsBackToTheDownloadedVisionModel() {
        let suite = "FoodPhotoTests.appleFallback"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer {
            FoodPhotoMLXSupport.filesCheckForTests = nil
            FoodPhotoLocalModel.appleAvailabilityForTests = nil
            defaults.removePersistentDomain(forName: suite)
        }
        defaults.experimentalFoodPhotoEnabled = true
        defaults.experimentalFoodPhotoLocal = true
        defaults.experimentalFoodPhotoCloud = false
        XCTAssertEqual(defaults.experimentalFoodPhotoLocalEngine, .apple)

        // Apple cannot answer and no vision model is on the phone: still Apple, with Apple's reason and no engine.
        FoodPhotoLocalModel.appleAvailabilityForTests = { (false, "not ready") }
        FoodPhotoMLXSupport.filesCheckForTests = { _ in false }
        XCTAssertEqual(FoodPhotoLocalModel.effectiveEngine(defaults: defaults), .apple)
        XCTAssertFalse(FoodPhotoLocalModel.availability(defaults: defaults).available)
        XCTAssertEqual(FoodPhotoLocalModel.availability(defaults: defaults).reason, "not ready")
        XCTAssertTrue(FoodPhotoEngines.make(defaults: defaults, hasPhoto: true, keys: FoodPhotoMemoryKeyStore()).isEmpty)

        // The vision model is on the phone: it is used, and the engine list has the local engine.
        FoodPhotoMLXSupport.filesCheckForTests = { _ in true }
        XCTAssertEqual(FoodPhotoLocalModel.effectiveEngine(defaults: defaults), FoodPhotoMLXSupport.isLinked ? .mlx : .apple)
        XCTAssertEqual(FoodPhotoEngines.make(defaults: defaults, hasPhoto: true, keys: FoodPhotoMemoryKeyStore()).map(\.kind),
                       FoodPhotoMLXSupport.isLinked ? [.local] : [])

        // Apple can answer: Apple stays, even with the vision model on the phone.
        FoodPhotoLocalModel.appleAvailabilityForTests = { (true, nil) }
        XCTAssertEqual(FoodPhotoLocalModel.effectiveEngine(defaults: defaults), .apple)
        XCTAssertTrue(FoodPhotoLocalModel.availability(defaults: defaults).available)

        // A person who chose the vision model keeps it whatever Apple says.
        defaults.experimentalFoodPhotoLocalEngine = .mlx
        FoodPhotoLocalModel.appleAvailabilityForTests = { (false, "not ready") }
        XCTAssertEqual(FoodPhotoLocalModel.effectiveEngine(defaults: defaults), .mlx)
    }

    func testTheVisionModelFollowsAppleAsTheSecondLocalEngine() async {
        func choices(_ chosen: FoodPhotoLocalEngineChoice, apple: Bool, mlx: Bool) -> [FoodPhotoLocalEngineChoice] {
            FoodPhotoLocalModel.localChoices(chosen: chosen, appleAvailable: apple, mlxAvailable: mlx)
        }
        // Apple chosen and answering: Apple first, the vision model behind it when it is on the phone.
        XCTAssertEqual(choices(.apple, apple: true, mlx: true), [.apple, .mlx])
        XCTAssertEqual(choices(.apple, apple: true, mlx: false), [.apple])
        // Apple chosen but not answering: the vision model alone, or nothing.
        XCTAssertEqual(choices(.apple, apple: false, mlx: true), [.mlx])
        XCTAssertEqual(choices(.apple, apple: false, mlx: false), [])
        // The vision model chosen: only it, whatever Apple says.
        XCTAssertEqual(choices(.mlx, apple: true, mlx: true), [.mlx])
        XCTAssertEqual(choices(.mlx, apple: true, mlx: false), [])

        // The engine list carries the vision model last, so a refused Apple request reaches it.
        let suite = "FoodPhotoTests.secondLocalEngine"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer {
            FoodPhotoMLXSupport.filesCheckForTests = nil
            FoodPhotoLocalModel.appleAvailabilityForTests = nil
            defaults.removePersistentDomain(forName: suite)
        }
        defaults.experimentalFoodPhotoLocal = true
        defaults.experimentalFoodPhotoCloud = false
        FoodPhotoLocalModel.appleAvailabilityForTests = { (true, nil) }
        FoodPhotoMLXSupport.filesCheckForTests = { _ in true }
        let engines = FoodPhotoEngines.make(defaults: defaults, hasPhoto: true, keys: FoodPhotoMemoryKeyStore())
        XCTAssertTrue(engines.allSatisfy { $0.kind == .local })
        if FoodPhotoMLXSupport.isLinked {
            XCTAssertEqual(engines.last?.title, FoodPhotoMLXCatalog.name(for: FoodPhotoSettings.defaultMLXModel))
        }

        // A refusing first local engine does not stop the pipeline: the second local engine answers, no cloud question.
        var asked = false
        let outcome = await FoodPhotoPipeline.run(engines: [FakeEngine(kind: .local, result: .failure(.noAnswer)), FakeEngine(kind: .local, result: .success(oneEgg))],
                                                  input: sampleInput) { asked = true; return true }
        XCTAssertFalse(asked)
        let analysis = try? outcome.get()
        XCTAssertEqual(analysis?.engine, .local)
        XCTAssertEqual(analysis?.problems.count, 1)
    }

    func testTheCloudEngineIsNamedAfterTheChosenService() {
        let suite = "FoodPhotoTests.cloudEngine"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defaults.experimentalFoodPhotoLocal = false
        defaults.experimentalFoodPhotoCloud = true
        let keys = FoodPhotoMemoryKeyStore()
        XCTAssertTrue(FoodPhotoEngines.make(defaults: defaults, hasPhoto: true, keys: keys).isEmpty, "no key, no cloud engine")
        keys.save(apiKey: "sk-test")
        XCTAssertEqual(FoodPhotoEngines.make(defaults: defaults, hasPhoto: true, keys: keys).first?.title, "Anthropic")
        defaults.experimentalFoodPhotoProvider = .openRouter
        let engines = FoodPhotoEngines.make(defaults: defaults, hasPhoto: true, keys: keys)
        XCTAssertEqual(engines.map(\.kind), [.cloud])
        XCTAssertEqual(engines.first?.title, "OpenRouter")
        XCTAssertTrue(FoodPhotoEngines.make(defaults: defaults, hasPhoto: false, keys: keys).isEmpty, "nothing to send")
        defaults.removePersistentDomain(forName: suite)
    }

    func testTheCloudEngineRefusesWhatCannotBeSent() async {
        func problem(_ engine: FoodPhotoCloudEngine, photo: Bool = true) async -> FoodPhotoEngineError? {
            let input = FoodPhotoEngineInput(jpeg: photo ? Data([1]) : nil, labels: [], volumeMl: nil, hint: "", languageCode: "en")
            do {
                _ = try await engine.identify(input)
                return nil
            } catch {
                return error as? FoodPhotoEngineError
            }
        }
        let withKey = FoodPhotoMemoryKeyStore()
        withKey.save(apiKey: "k")
        let noPhoto = await problem(FoodPhotoCloudEngine(provider: .openAI, keys: withKey, model: "m", customBase: ""), photo: false)
        XCTAssertEqual(noPhoto, .noPhoto)
        let noKey = await problem(FoodPhotoCloudEngine(provider: .openAI, keys: FoodPhotoMemoryKeyStore(), model: "m", customBase: ""))
        XCTAssertEqual(noKey, .missingKey)
        let noModel = await problem(FoodPhotoCloudEngine(provider: .custom, keys: withKey, model: "", customBase: "https://example.com/v1"))
        XCTAssertEqual(noModel, .missingModel)
        // An address without https is refused before anything is sent.
        let plainHttp = await problem(FoodPhotoCloudEngine(provider: .custom, keys: withKey, model: "m", customBase: "http://example.com/v1"))
        XCTAssertEqual(plainHttp, .invalidEndpoint)
        let nothing = await problem(FoodPhotoCloudEngine(provider: .custom, keys: withKey, model: "m", customBase: ""))
        XCTAssertEqual(nothing, .invalidEndpoint)
    }

    func testProblemsNameTheEngineThatFailed() async {
        let local = FakeEngine(kind: .local, result: .failure(.noAnswer))
        let cloud = FakeEngine(kind: .cloud, result: .failure(.refused))
        let outcome = await FoodPhotoPipeline.run(engines: [local, cloud], input: sampleInput) { true }
        switch outcome {
        case .success: XCTFail("both engines failed")
        case let .failure(failure):
            XCTAssertEqual(failure.problems, [local.title + ": " + FoodPhotoEngineError.noAnswer.localizedDescription,
                                              cloud.title + ": " + FoodPhotoEngineError.refused.localizedDescription])
        }
    }

    func testMLXErrorsAndAnswers() {
        XCTAssertTrue(FoodPhotoEngineError.mlx("out of memory").localizedDescription.contains("out of memory"))
        XCTAssertFalse(FoodPhotoEngineError.mlxNotReady.localizedDescription.isEmpty)
        // A vision model often wraps its JSON in a code fence and a sentence; the object inside is still read.
        let answer = "Here is the meal:\n```json\n{\"items\": [{\"name\": \"rice, white, cooked\", \"share\": 0.6, \"carbs_per_100g\": 28, \"protein_per_100g\": 2.7, \"fat_per_100g\": 0.3, \"grams\": 0}], \"note\": \"Rice.\"}\n```"
        let list = FoodPhotoCloudCodec.parseGuesses(from: answer)
        XCTAssertEqual(list?.items.count, 1)
        XCTAssertEqual(list?.items.first?.name, "rice, white, cooked")
        XCTAssertNil(FoodPhotoCloudCodec.parseGuesses(from: "I cannot tell what this is."))
    }

    func testTheMemoryKeyStore() {
        let store = FoodPhotoMemoryKeyStore()
        XCTAssertNil(store.apiKey())
        XCTAssertFalse(store.save(apiKey: "   "))
        XCTAssertTrue(store.save(apiKey: "  sk-test\n"))
        XCTAssertEqual(store.apiKey(), "sk-test")
        store.deleteKey()
        XCTAssertNil(store.apiKey())
    }

    func testAPhotoIsScaledAndStripped() throws {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 2000), format: format).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 3000, height: 2000))
        }
        let png = try XCTUnwrap(image.pngData())
        let jpeg = try XCTUnwrap(FoodPhotoImage.prepared(from: png))
        XCTAssertEqual(Array(jpeg.prefix(2)), [0xFF, 0xD8])
        let result = try XCTUnwrap(UIImage(data: jpeg))
        XCTAssertEqual(result.size.width, 1568, accuracy: 1)
        XCTAssertEqual(result.size.height, 1045, accuracy: 1)
        XCTAssertNil(FoodPhotoImage.prepared(from: Data([1, 2, 3])))
    }

    func testTheNoticeNamesTheVolumeAndTheCaution() {
        let measurement = FoodVolumeMeasurement(volumeMl: 400.09, footprintCm2: 133, meanHeightMm: 30, maxHeightMm: 32, plateLevelMm: 15, coverage: 1, tableInlierRatio: 1)
        let list = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "Mystery stew", share: 1, carbsPer100: 10)], note: nil)
        let meal = FoodPhotoMealBuilder.build(list, volumeMl: 400.09, library: english)
        let text = FoodPhotoNotice.details(engine: .local, measurement: measurement, volumeFailure: nil, hadDepth: true, meal: meal, problems: ["first problem"])
        XCTAssertTrue(text.contains("400"))
        XCTAssertTrue(text.contains("280"))
        XCTAssertTrue(text.contains("520"))
        XCTAssertTrue(text.contains("first problem"))
        // The warning stands on its own card, not among the notes.
        XCTAssertFalse(text.contains(FoodPhotoNotice.check))
    }
}

// MARK: - Models, downloads, depth view

/// The vision-model catalogue, the memory guard, the download plan, the plain-list answers and the depth overlay.
/// Expected values come from `tools/food_photo_models_reference.py` (run it to see them again).
final class FoodPhotoModelsTests: XCTestCase {
    private let qwen2 = "mlx-community/Qwen2-VL-2B-Instruct-4bit"

    // MARK: Catalogue and memory

    func testTheCatalogue() {
        let models = FoodPhotoMLXCatalog.models
        XCTAssertEqual(models.count, 11)
        XCTAssertTrue(models.allSatisfy { FoodPhotoModelListing.isValid(modelId: $0.id) })
        XCTAssertEqual(Set(models.map(\.id)).count, models.count)
        XCTAssertEqual(models.filter(\.isRecommended).map(\.id), [FoodPhotoSettings.defaultMLXModel])
        XCTAssertEqual(FoodPhotoSettings.defaultMLXModel, "mlx-community/Qwen3.5-2B-MLX-4bit")
        // Smallest first, so that the cards read from light to heavy.
        XCTAssertEqual(models.map(\.weightsBytes), models.map(\.weightsBytes).sorted())
        // The small models cannot fill a form with numbers and are asked for a list; the larger ones are asked for JSON.
        XCTAssertTrue(models.allSatisfy { ($0.weightsBytes < 2_000_000_000) == ($0.promptStyle == .list) })
        // Qwen's models end a turn with <|im_end|>, Gemma with <end_of_turn>; the others name their own stop token.
        XCTAssertEqual(FoodPhotoMLXCatalog.extraEOSTokens(for: "mlx-community/Qwen3.5-2B-MLX-4bit"), ["<|im_end|>"])
        XCTAssertEqual(FoodPhotoMLXCatalog.extraEOSTokens(for: "mlx-community/gemma-3-4b-it-qat-4bit"), ["<end_of_turn>"])
        XCTAssertEqual(FoodPhotoMLXCatalog.extraEOSTokens(for: "mlx-community/LFM2.5-VL-1.6B-4bit"), [])
        XCTAssertEqual(FoodPhotoMLXCatalog.name(for: "mlx-community/Qwen3.5-2B-MLX-4bit"), "Qwen3.5 2B")
        XCTAssertEqual(FoodPhotoMLXCatalog.name(for: qwen2), "Qwen2-VL 2B")
        XCTAssertEqual(FoodPhotoMLXCatalog.name(for: "someone/own-model-4bit"), "own-model-4bit")
        XCTAssertEqual(FoodPhotoMLXCatalog.promptStyle(for: "someone/own-model-4bit"), .list)
        XCTAssertEqual(FoodPhotoMLXCatalog.extraEOSTokens(for: qwen2), ["<|im_end|>"])
        XCTAssertEqual(FoodPhotoMLXCatalog.extraEOSTokens(for: "someone/own-model-4bit"), [])
    }

    func testTheMemoryEveryModelNeeds() {
        XCTAssertEqual(FoodPhotoMLXCatalog.models.map(\.requiredMemoryBytes),
                       [1_162_100_399, 1_551_894_905, 1_782_739_819, 2_028_446_750, 2_296_362_380, 2_376_054_561, 3_344_935_582,
                        3_660_281_245, 3_993_802_418, 4_045_734_260, 4_125_023_358])
        // A small model gets the half gigabyte floor, a large one a third of its weights.
        XCTAssertEqual(FoodPhotoMemory.requiredBytes(weights: 300 * FoodPhotoMemory.megabyte), 851_443_712)
    }

    func testMemoryVerdicts() throws {
        let gibibyte: Int64 = 1024 * FoodPhotoMemory.megabyte
        let small = try XCTUnwrap(FoodPhotoMLXCatalog.info(for: qwen2)).weightsBytes
        let large = try XCTUnwrap(FoodPhotoMLXCatalog.info(for: "mlx-community/Qwen3.5-4B-MLX-4bit")).weightsBytes
        XCTAssertEqual(FoodPhotoMemory.verdict(weights: small, availableBytes: 4 * gibibyte), FoodPhotoMemory.Verdict(fits: true, requiredMB: 1701, availableMB: 4096))
        XCTAssertEqual(FoodPhotoMemory.verdict(weights: small, availableBytes: gibibyte + gibibyte / 2), FoodPhotoMemory.Verdict(fits: false, requiredMB: 1701, availableMB: 1536))
        // The system could not say how much is left (the simulator): nothing is refused.
        XCTAssertEqual(FoodPhotoMemory.verdict(weights: small, availableBytes: 0), FoodPhotoMemory.Verdict(fits: true, requiredMB: 1701, availableMB: 0))
        XCTAssertEqual(FoodPhotoMemory.verdict(weights: small, availableBytes: -1), FoodPhotoMemory.Verdict(fits: true, requiredMB: 1701, availableMB: 0))
        XCTAssertEqual(FoodPhotoMemory.verdict(weights: large, availableBytes: 2 * gibibyte + gibibyte / 2), FoodPhotoMemory.Verdict(fits: false, requiredMB: 3859, availableMB: 2560))
        XCTAssertEqual(FoodPhotoMemory.verdict(weights: large, availableBytes: 6 * gibibyte), FoodPhotoMemory.Verdict(fits: true, requiredMB: 3859, availableMB: 6144))
        XCTAssertTrue(FoodPhotoEngineError.mlxMemory(requiredMB: 3909, availableMB: 2560).localizedDescription.contains("3909"))
    }

    // MARK: Hub listing, plan and folder

    func testTheModelNamesAndAddresses() {
        for valid in ["a/b", "mlx-community/Qwen2-VL-2B-Instruct-4bit", "mlx-community/SmolVLM2-500M-Video-Instruct-mlx", "o_w.n/n_a.m-e"] {
            XCTAssertTrue(FoodPhotoModelListing.isValid(modelId: valid), valid)
        }
        for invalid in ["", "a", "a/b/c", "../b", "a/..", "a/.", "a//b", "/b", "a/", "a/b c", "a/b?x=1", "a/b#x", "a/b\\c", "a/ü"] {
            XCTAssertFalse(FoodPhotoModelListing.isValid(modelId: invalid), invalid)
        }
        XCTAssertEqual(FoodPhotoModelListing.listingURL(modelId: "a/b")?.absoluteString, "https://huggingface.co/api/models/a/b?blobs=true")
        XCTAssertEqual(FoodPhotoModelListing.fileURL(modelId: "a/b", path: "config.json")?.absoluteString, "https://huggingface.co/a/b/resolve/main/config.json")
        XCTAssertNil(FoodPhotoModelListing.listingURL(modelId: "a/b/c"))
        XCTAssertNil(FoodPhotoModelListing.fileURL(modelId: "a/b", path: "../x"))
        XCTAssertNil(FoodPhotoModelListing.fileURL(modelId: "a/b", path: "dir/x.json"))
        XCTAssertNil(FoodPhotoModelListing.fileURL(modelId: "../b", path: "config.json"))
    }

    func testWhichFilesAreWanted() {
        for wanted in ["model.safetensors", "model-00001-of-00002.safetensors", "config.json", "tokenizer.json", "chat_template.jinja", "model.safetensors.index.json"] {
            XCTAssertTrue(FoodPhotoModelListing.wantsFile(wanted), wanted)
        }
        for skipped in ["README.md", ".gitattributes", "trainer_state.json", "model.bin", "sub/config.json", "", "x y.json"] {
            XCTAssertFalse(FoodPhotoModelListing.wantsFile(skipped), skipped)
        }
    }

    func testTheHubListingBecomesAPlan() throws {
        let listing = """
        {"siblings":[{"rfilename":".gitattributes","size":1519},{"rfilename":"README.md","size":4000},{"rfilename":"config.json","size":1200},
        {"rfilename":"model.safetensors","size":1245000000},{"rfilename":"model.safetensors.index.json","size":90000},
        {"rfilename":"tokenizer.json","size":7000000},{"rfilename":"chat_template.jinja","size":800},
        {"rfilename":"trainer_state.json","size":55000},{"rfilename":"sub/folder.json","size":10}]}
        """
        let plan = try XCTUnwrap(FoodPhotoModelListing.plan(modelId: qwen2, from: Data(listing.utf8)))
        XCTAssertEqual(plan.modelId, qwen2)
        XCTAssertEqual(plan.files.map(\.path), ["chat_template.jinja", "config.json", "model.safetensors", "model.safetensors.index.json", "tokenizer.json"])
        XCTAssertEqual(plan.files.map(\.size), [800, 1200, 1_245_000_000, 90_000, 7_000_000])
        XCTAssertEqual(plan.totalBytes, 1_252_092_000)
        XCTAssertEqual(plan.weightsBytes, 1_245_000_000)
        // A repository without a config or without weights is not an MLX model, and a listing that is no JSON is nothing.
        XCTAssertNil(FoodPhotoModelListing.plan(modelId: qwen2, from: Data(#"{"siblings":[{"rfilename":"model.safetensors","size":5}]}"#.utf8)))
        XCTAssertNil(FoodPhotoModelListing.plan(modelId: qwen2, from: Data(#"{"siblings":[{"rfilename":"config.json","size":5}]}"#.utf8)))
        XCTAssertNil(FoodPhotoModelListing.plan(modelId: qwen2, from: Data("not json".utf8)))
        XCTAssertNil(FoodPhotoModelListing.plan(modelId: qwen2, from: Data(#"{"error":"Repository not found"}"#.utf8)))
    }

    func testTheModelStoreKnowsWhatIsOnThePhone() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FoodPhotoTests-" + UUID().uuidString, isDirectory: true)
        FoodPhotoModelStore.rootForTests = root
        defer {
            FoodPhotoModelStore.rootForTests = nil
            try? FileManager.default.removeItem(at: root)
        }
        XCTAssertEqual(FoodPhotoModelStore.folderName(qwen2), "mlx-community--Qwen2-VL-2B-Instruct-4bit")
        XCTAssertFalse(FoodPhotoModelStore.isComplete(modelId: qwen2))
        XCTAssertNil(FoodPhotoModelStore.loadPlan(modelId: qwen2))
        XCTAssertEqual(FoodPhotoModelStore.incompleteModelIds(), [])

        let plan = FoodPhotoModelPlan(modelId: qwen2, files: [FoodPhotoModelFile(path: "config.json", size: 4), FoodPhotoModelFile(path: "model.safetensors", size: 6)])
        try FoodPhotoModelStore.save(plan: plan)
        XCTAssertEqual(FoodPhotoModelStore.loadPlan(modelId: qwen2), plan)
        XCTAssertFalse(FoodPhotoModelStore.isComplete(modelId: qwen2))
        XCTAssertEqual(FoodPhotoModelStore.incompleteModelIds(), [qwen2])
        XCTAssertEqual(FoodPhotoMLXCatalog.weightsBytes(for: qwen2), 6)

        try Data(count: 4).write(to: FoodPhotoModelStore.fileURL(modelId: qwen2, path: "config.json"))
        XCTAssertEqual(FoodPhotoModelStore.presentBytes(of: plan), 4)
        XCTAssertEqual(FoodPhotoModelStore.missingFiles(of: plan).map(\.path), ["model.safetensors"])
        // A file that is shorter than the plan says is not there yet.
        try Data(count: 5).write(to: FoodPhotoModelStore.fileURL(modelId: qwen2, path: "model.safetensors"))
        XCTAssertFalse(FoodPhotoModelStore.isComplete(modelId: qwen2))
        try Data(count: 6).write(to: FoodPhotoModelStore.fileURL(modelId: qwen2, path: "model.safetensors"))
        XCTAssertTrue(FoodPhotoModelStore.isComplete(modelId: qwen2))
        XCTAssertTrue(FoodPhotoMLXSupport.hasDownloadedFiles(modelId: qwen2))
        XCTAssertEqual(FoodPhotoModelStore.incompleteModelIds(), [])

        try FoodPhotoModelStore.remove(modelId: qwen2)
        XCTAssertFalse(FoodPhotoModelStore.isComplete(modelId: qwen2))
        XCTAssertNil(FoodPhotoModelStore.loadPlan(modelId: qwen2))
    }

    func testTheDownloadFraction() {
        XCTAssertEqual(FoodPhotoModelDownloadStatus(phase: .downloading, receivedBytes: 250, totalBytes: 1000).fraction, 0.25)
        XCTAssertEqual(FoodPhotoModelDownloadStatus(phase: .downloading, receivedBytes: 5, totalBytes: 0).fraction, 0)
        XCTAssertEqual(FoodPhotoModelDownloadStatus(phase: .downloading, receivedBytes: 2000, totalBytes: 1000).fraction, 1)
        XCTAssertEqual(FoodPhotoModelDownloadStatus().phase, .idle)
    }

    // MARK: A plain list as the answer

    private func read(_ text: String) -> [String: Double]? {
        guard let list = FoodPhotoPlainListCodec.parse(text) else { return nil }
        var result: [String: Double] = [:]
        for item in list.items { result[item.name] = item.share }
        return result
    }

    private func names(_ text: String) -> [String]? {
        FoodPhotoPlainListCodec.parse(text)?.items.map(\.name)
    }

    func testPlainListLines() {
        XCTAssertEqual(read("rice | 50\nchicken | 30\nsalad | 20"), ["rice": 50, "chicken": 30, "salad": 20])
        XCTAssertEqual(read("- Rice: 50%\n- Chicken: 30%\n- Salad 20%"), ["Rice": 50, "Chicken": 30, "Salad": 20])
        XCTAssertEqual(read("1. rice (about 50 %)\n2. chicken (approx 30)\n3) salad ~ 20"), ["rice": 50, "chicken": 30, "salad": 20])
        XCTAssertEqual(read("50% rice\n30 % chicken\n20% - salad"), ["rice": 50, "chicken": 30, "salad": 20])
        XCTAssertEqual(read("**Rice**: 70\n`Beans`: 30"), ["Rice": 70, "Beans": 30])
        XCTAssertEqual(read("1. Ham and cheese sandwich, 60\n2. Orange juice, 40"), ["Ham and cheese sandwich": 60, "Orange juice": 40])
        XCTAssertEqual(names("1. Ham and cheese sandwich, 60\n2. Orange juice, 40"), ["Ham and cheese sandwich", "Orange juice"])
    }

    func testPlainListNamesCopiedFromTheFoodList() {
        // The names in the food list have commas, digits, an en dash and parentheses; the line still splits at the bar.
        XCTAssertEqual(read("Rice, white, cooked | 60\nChicken breast, grilled | 30\nMilk, 2% | 10"),
                       ["Rice, white, cooked": 60, "Chicken breast, grilled": 30, "Milk, 2%": 10])
        XCTAssertEqual(read("Dark chocolate, 70\u{2013}85% | 20\nCorn porridge (polenta) | 80"),
                       ["Dark chocolate, 70\u{2013}85%": 20, "Corn porridge (polenta": 80])
        XCTAssertEqual(read("Rice, white, cooked | 60%\nBread, whole wheat | 40%"), ["Rice, white, cooked": 60, "Bread, whole wheat": 40])
        // The form of a line, echoed back, is not a food.
        XCTAssertNil(FoodPhotoPlainListCodec.parse("food name | percent"))
        XCTAssertEqual(read("food name | percent\nrice | 100"), ["rice": 100])
    }

    func testPlainListLinesWithoutNumbers() {
        // No numbers at all: equal shares. Some numbers: the missing ones get the mean of the others.
        XCTAssertEqual(read("rice\nchicken"), ["rice": 1, "chicken": 1])
        XCTAssertEqual(read("rice | 60\nchicken"), ["rice": 60, "chicken": 60])
        // A percentage over 100 is not a share.
        XCTAssertEqual(read("rice | 150\nbeans | 0\nsoup | 40"), ["rice": 40, "beans": 40, "soup": 40])
    }

    func testPlainListThingsThatAreNotAList() {
        XCTAssertNil(FoodPhotoPlainListCodec.parse("none"))
        XCTAssertNil(FoodPhotoPlainListCodec.parse(""))
        XCTAssertNil(FoodPhotoPlainListCodec.parse("The image shows a plate of rice."))
        XCTAssertNil(FoodPhotoPlainListCodec.parse("Sorry, I cannot tell."))
        // JSON that did not parse is not read as lines.
        XCTAssertNil(FoodPhotoPlainListCodec.parse(#"{"items": []}"#))
        // Too long for a food name.
        XCTAssertNil(FoodPhotoPlainListCodec.parse("pasta carbonara with bacon and cheese on top of a plate | 100"))
        // A heading is skipped, the line under it is read.
        XCTAssertEqual(read("Here is the list:\nrice | 100"), ["rice": 100])
        // The same food twice (any case) is one line.
        XCTAssertEqual(names("rice | 50\nRICE | 30\nbeans | 20"), ["rice", "beans"])
        XCTAssertEqual(read("rice | 50\nRICE | 30\nbeans | 20"), ["rice": 50, "beans": 20])
    }

    func testAtMostTwelveLinesAreRead() {
        let text = (1 ... 20).map { "food\($0) | 5" }.joined(separator: "\n")
        XCTAssertEqual(FoodPhotoPlainListCodec.parse(text)?.items.count, FoodPhotoGuessList.maximumItems)
    }

    func testALocalAnswerIsReadAsJSONFirstThenAsAList() {
        let json = #"{"items":[{"name":"egg","share":1,"carbs_per_100g":1}],"note":"An egg."}"#
        XCTAssertEqual(FoodPhotoLocalAnswerReader.read(json)?.items.first?.carbsPer100, 1)
        XCTAssertEqual(FoodPhotoLocalAnswerReader.read("egg | 100")?.items.map(\.name), ["egg"])
        XCTAssertNil(FoodPhotoLocalAnswerReader.read("I do not know."))
        // The prompt for a list tells the model the form of a line, how to say there is no food and which names to copy.
        XCTAssertTrue(FoodPhotoPrompt.listSystem.contains("carbohydrates"))
        let input = FoodPhotoEngineInput(jpeg: nil, labels: [], volumeMl: nil, hint: "  soup\n", languageCode: "en")
        let names = ["Rice, white, cooked", "Apple"]
        let prompt = FoodPhotoPrompt.listUser(input, foodNames: names)
        XCTAssertTrue(prompt.contains("food name | percent"))
        XCTAssertTrue(prompt.contains("write: none"))
        XCTAssertTrue(prompt.contains("The person says the meal is: soup"))
        XCTAssertTrue(prompt.contains("The food list: Rice, white, cooked; Apple"))
        XCTAssertTrue(prompt.hasSuffix("Now write the lines for this photo."))
        let plain = FoodPhotoPrompt.listUser(FoodPhotoEngineInput(jpeg: nil, labels: [], volumeMl: nil, hint: "", languageCode: "en"), foodNames: [])
        XCTAssertFalse(plain.contains("person says"))
        XCTAssertFalse(plain.contains("The food list"))
    }

    func testTheFoodListTheModelIsOffered() {
        let staples = FoodLibrary.parseStaples(FoodLibrary.stapleTable, ukrainian: false)
        let own = FoodItem(key: "custom:soup", name: "My soup", carbsPer100: 5, proteinPer100: 2, fatPer100: 1)
        let sameAsStaple = FoodItem(key: "custom:apple", name: "  APPLE ", carbsPer100: 10, proteinPer100: 0, fatPer100: 0)
        let long = FoodItem(key: "custom:long", name: String(repeating: "x", count: 61), carbsPer100: 1, proteinPer100: 0, fatPer100: 0)
        let names = FoodPhotoPrompt.vocabulary(custom: [own, sameAsStaple, long], staples: staples)
        // The person's own foods come first, a repeat of a staple (any case) and a name too long to copy are left out.
        XCTAssertEqual(Array(names.prefix(3)), ["My soup", "APPLE", "Banana"])
        XCTAssertEqual(names.count, staples.count + 1)
        XCTAssertFalse(names.contains { $0.count > 60 })
        XCTAssertEqual(FoodPhotoPrompt.vocabulary(custom: [], staples: staples).first, "Apple")
        XCTAssertEqual(FoodPhotoPrompt.vocabulary(custom: [], staples: staples).last, "Mackerel, cooked")
        XCTAssertTrue(FoodPhotoPrompt.vocabulary(custom: [], staples: staples).contains("Rice, white, cooked"))
        // Only the first forty of the person's own foods are offered.
        let many = (0 ..< 60).map { FoodItem(key: "custom:\($0)", name: "Own food \($0)", carbsPer100: 1, proteinPer100: 0, fatPer100: 0) }
        XCTAssertEqual(FoodPhotoPrompt.vocabulary(custom: many, staples: []).count, FoodPhotoPrompt.maximumCustomNames)
        // A name copied from the list is found again as the same food (checked for every staple with a port of the matching).
        for name in FoodPhotoPrompt.vocabulary(custom: [], staples: staples) {
            XCTAssertEqual(FoodPhotoMealBuilder.match(name, in: staples)?.name, name, name)
        }
        // A fresh store has no foods of its own: the list is the staples.
        let suite = "FoodPhotoTests.foodNames"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(FoodPhotoPrompt.foodNames(defaults: defaults).count, staples.count)
    }

    func testThinkingIsCutOutOfAnAnswer() {
        let cut = FoodPhotoLocalAnswerReader.withoutThinking
        XCTAssertEqual(cut("<think>hmm</think>\nrice | 100"), "rice | 100")
        XCTAssertEqual(cut("</think>\nrice | 100"), "rice | 100")
        XCTAssertEqual(cut("<think>never ends"), "")
        XCTAssertEqual(cut("rice | 100"), "rice | 100")
        XCTAssertEqual(cut("<think>a</think>x<think>b</think>y"), "xy")
        XCTAssertEqual(cut("<think>a</think>\n<think>b</think>\nbeans | 100"), "beans | 100")
        XCTAssertEqual(cut("text</think>\nrice | 100<think>"), "rice | 100")
        XCTAssertEqual(FoodPhotoLocalAnswerReader.read("<think>The plate has rice.</think>\nrice | 100")?.items.map(\.name), ["rice"])
        XCTAssertNil(FoodPhotoLocalAnswerReader.read("<think>The plate has rice, maybe 60 percent and"))
    }

    // MARK: The depth overlay

    private func colour(_ distance: Float) -> [UInt8] {
        let pixel = FoodDepthVisual.rgba(distance: distance)
        return [pixel.r, pixel.g, pixel.b, pixel.a]
    }

    func testDepthColours() {
        XCTAssertEqual(colour(0.2), [140, 21, 21, 140])
        XCTAssertEqual(colour(0.25), [140, 58, 21, 140])
        XCTAssertEqual(colour(0.5), [38, 140, 21, 140])
        XCTAssertEqual(colour(0.75), [21, 91, 140, 140])
        // Closer than the near end and farther than the far end keep the colour of the end.
        XCTAssertEqual(colour(0.1), [140, 21, 21, 140])
        XCTAssertEqual(colour(0.8), [21, 54, 140, 140])
        XCTAssertEqual(colour(1.5), [21, 54, 140, 140])
        // Nothing measured: clear.
        XCTAssertEqual(colour(0), [0, 0, 0, 0])
        XCTAssertEqual(colour(.nan), [0, 0, 0, 0])
        XCTAssertEqual(colour(.infinity), [0, 0, 0, 0])
        XCTAssertEqual(colour(7), [0, 0, 0, 0])
    }

    /// A map `width` x `height` of `far`, with a square of `near` whose top left pixel is (left, top).
    private func depthBlock(width: Int, height: Int, left: Int, top: Int, size: Int, near: Float = 0.3, far: Float = 0.4) -> [Float] {
        var depth = [Float](repeating: far, count: width * height)
        for y in top ..< top + size {
            for x in left ..< left + size { depth[y * width + x] = near }
        }
        return depth
    }

    private func edgeIndices(_ depth: [Float], _ width: Int, _ height: Int) -> [Int] {
        FoodDepthVisual.edges(depth: depth, width: width, height: height).enumerated().filter { $0.element }.map { $0.offset }
    }

    func testTheEdgesOfAnObject() {
        // A 3 x 3 block that is 10 cm nearer than the table: its ring of eight pixels is the outline, the middle is not.
        XCTAssertEqual(edgeIndices(depthBlock(width: 5, height: 5, left: 1, top: 1, size: 3), 5, 5), [6, 7, 8, 11, 13, 16, 17, 18])
        // One pixel alone is noise.
        var lone = [Float](repeating: 0.4, count: 25)
        lone[12] = 0.2
        XCTAssertEqual(edgeIndices(lone, 5, 5), [])
        // A wall: the nearer side is the edge, and the two ends of a short line are dropped as too lonely.
        let wall: [Float] = (0 ..< 4).flatMap { _ in (0 ..< 6).map { $0 < 3 ? Float(0.4) : Float(0.5) } }
        XCTAssertEqual(edgeIndices(wall, 6, 4), [8, 14])
        // A tilted table is a slope, not an edge.
        let ramp: [Float] = (0 ..< 6).flatMap { _ in (0 ..< 20).map { Float(0.30 + 0.20 * Double($0) / 19) } }
        XCTAssertEqual(edgeIndices(ramp, 20, 6), [])
        // Holes in the measurement are not edges.
        let holes: [Float] = (0 ..< 4).flatMap { _ in [0.4, 0.4, 0, 0, 0.4, 0.4] }
        XCTAssertEqual(edgeIndices(holes, 6, 4), [])
        // The step has to be more than 4 % of the nearer distance.
        let low: [Float] = (0 ..< 4).flatMap { _ in [0.40, 0.412, 0.412] }
        let high: [Float] = (0 ..< 4).flatMap { _ in [0.40, 0.42, 0.42] }
        XCTAssertEqual(edgeIndices(low, 3, 4), [])
        XCTAssertEqual(edgeIndices(high, 3, 4), [3, 6])
        // A map that does not hold width x height values has no edges.
        XCTAssertEqual(FoodDepthVisual.edges(depth: [0.5], width: 3, height: 2), [])
    }

    func testTheOutlinePictureIsTurnedAQuarterClockwise() {
        // 6 wide and 5 high, row by row; the result is 5 wide and 6 high. Each outline pixel also paints its right
        // and lower neighbour, so the ring of the block at (1, 1) becomes the fifteen pixels below, all one colour
        // (0.3 m at 235 of 255).
        let picture = FoodDepthVisual.pixels(depth: depthBlock(width: 6, height: 5, left: 1, top: 1, size: 3), width: 6, height: 5)
        XCTAssertEqual(picture.width, 5)
        XCTAssertEqual(picture.height, 6)
        XCTAssertEqual(picture.rgba.count, 5 * 6 * 4)
        var painted: [Int] = []
        for index in 0 ..< picture.width * picture.height {
            let pixel = Array(picture.rgba[index * 4 ..< index * 4 + 4])
            if pixel == [0, 0, 0, 0] { continue }
            XCTAssertEqual(pixel, [235, 159, 35, 235])
            painted.append(index)
        }
        XCTAssertEqual(painted, [5, 6, 7, 8, 10, 11, 12, 13, 15, 16, 17, 18, 21, 22, 23])
        // A flat map has no outline at all: the picture is clear.
        let flat = FoodDepthVisual.pixels(depth: [Float](repeating: 0.4, count: 12), width: 4, height: 3)
        XCTAssertEqual(flat.rgba.filter { $0 != 0 }.count, 0)
        // A map that does not hold width x height values makes no picture.
        XCTAssertEqual(FoodDepthVisual.pixels(depth: [0.5], width: 3, height: 2).rgba.count, 0)
        XCTAssertEqual(FoodDepthVisual.pixels(depth: [], width: 0, height: 0).width, 0)
    }

    func testTheEdgeColourIsTheScaleAtEdgeOpacity() {
        let pixel = FoodDepthVisual.rgba(distance: 0.3, alpha: FoodDepthVisual.edgeOpacity)
        XCTAssertEqual([pixel.r, pixel.g, pixel.b, pixel.a], [235, 159, 35, 235])
    }

    func testTheDistanceAtTheMiddle() {
        XCTAssertEqual(FoodDepthVisual.centerDistance(depth: [Float](repeating: 0.4, count: 400), width: 20, height: 20), Double(Float(0.4)))
        // Fewer than ten measured pixels in the middle block: no answer.
        var holes = [Float](repeating: 0, count: 400)
        for y in 9 ... 11 {
            for x in 9 ... 11 { holes[y * 20 + x] = 0.5 }
        }
        XCTAssertNil(FoodDepthVisual.centerDistance(depth: holes, width: 20, height: 20))
        holes[10 * 20 + 12] = 0.75
        XCTAssertEqual(FoodDepthVisual.centerDistance(depth: holes, width: 20, height: 20), 0.5)
        // The median, not the mean: 41 pixels of 0.25 and 40 of 0.5 give 0.25.
        var checker = [Float](repeating: 0, count: 21 * 21)
        for y in 0 ..< 21 {
            for x in 0 ..< 21 { checker[y * 21 + x] = (x + y) % 2 == 0 ? 0.25 : 0.5 }
        }
        XCTAssertEqual(FoodDepthVisual.centerDistance(depth: checker, width: 21, height: 21), 0.25)
        XCTAssertNil(FoodDepthVisual.centerDistance(depth: [Float](repeating: 0.5, count: 9), width: 3, height: 3))
        XCTAssertNil(FoodDepthVisual.centerDistance(depth: [], width: 0, height: 0))
    }

    func testTheDistanceAdvice() {
        XCTAssertEqual(FoodDepthVisual.guidance(distance: nil), .unknown)
        XCTAssertEqual(FoodDepthVisual.guidance(distance: 0), .unknown)
        XCTAssertEqual(FoodDepthVisual.guidance(distance: .nan), .unknown)
        XCTAssertEqual(FoodDepthVisual.guidance(distance: 0.2), .tooClose)
        XCTAssertEqual(FoodDepthVisual.guidance(distance: 0.3), .good)
        XCTAssertEqual(FoodDepthVisual.guidance(distance: 0.4), .good)
        XCTAssertEqual(FoodDepthVisual.guidance(distance: 0.55), .good)
        XCTAssertEqual(FoodDepthVisual.guidance(distance: 0.56), .tooFar)
    }
}

// MARK: - Cloud services

/// The services the photo can go to: settings, addresses, requests, answers and the lists of models.
final class FoodPhotoProviderTests: XCTestCase {
    private let input = FoodPhotoEngineInput(jpeg: Data([1, 2, 3]), labels: [], volumeMl: 400, hint: "pasta", languageCode: "en")

    private func json(_ data: Data?) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(data)) as? [String: Any])
    }

    // MARK: Settings

    func testTheServices() {
        XCTAssertEqual(FoodPhotoProvider.allCases.map(\.rawValue), ["anthropic", "openAI", "chatGPT", "openRouter", "gemini", "custom"])
        XCTAssertEqual(FoodPhotoProvider.allCases.map(\.wire), [.anthropicMessages, .openAIResponses, .openAIResponses, .chatCompletions, .chatCompletions, .chatCompletions])
        XCTAssertEqual(FoodPhotoProvider.allCases.map(\.keychainAccount),
                       ["anthropic-api-key", "api-key.openAI", "chatgpt-session", "api-key.openRouter", "api-key.gemini", "api-key.custom"])
        XCTAssertEqual(Array(FoodPhotoProvider.allCases.prefix(5)).map(\.displayName), ["Anthropic", "OpenAI", "ChatGPT", "OpenRouter", "Google Gemini"])
        XCTAssertEqual(FoodPhotoProvider.allCases.filter(\.usesSignIn), [.chatGPT])
        XCTAssertEqual(FoodPhotoProvider.anthropic.defaultModel, FoodPhotoSettings.defaultModel)
        XCTAssertEqual(FoodPhotoProvider.custom.defaultModel, "")
        for provider in FoodPhotoProvider.allCases where provider != .custom {
            XCTAssertFalse(provider.defaultModel.isEmpty)
            XCTAssertTrue(provider.suggestedModels.contains(provider.defaultModel), provider.rawValue)
        }
    }

    func testEveryServiceKeepsItsOwnModelAndKey() {
        let suite = "FoodPhotoTests.providers"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        XCTAssertEqual(defaults.experimentalFoodPhotoProvider, .anthropic)
        defaults.experimentalFoodPhotoProvider = .openAI
        XCTAssertEqual(defaults.experimentalFoodPhotoProvider, .openAI)
        defaults.set("nonsense", forKey: FoodPhotoSettings.providerKey)
        XCTAssertEqual(defaults.experimentalFoodPhotoProvider, .anthropic)

        XCTAssertEqual(FoodPhotoSettings.modelKey(for: .anthropic), "experimentalFoodPhotoModel")
        XCTAssertEqual(FoodPhotoSettings.modelKey(for: .openAI), "experimentalFoodPhotoModel.openAI")
        XCTAssertEqual(defaults.foodPhotoModel(for: .openAI), FoodPhotoProvider.openAI.defaultModel)
        defaults.setFoodPhotoModel("  gpt-test \n", for: .openAI)
        XCTAssertEqual(defaults.foodPhotoModel(for: .openAI), "gpt-test")
        XCTAssertEqual(defaults.foodPhotoModel(for: .openRouter), FoodPhotoProvider.openRouter.defaultModel)
        XCTAssertEqual(defaults.experimentalFoodPhotoModel, "claude-opus-5-5")
        defaults.setFoodPhotoModel("   ", for: .openAI)
        XCTAssertEqual(defaults.foodPhotoModel(for: .openAI), FoodPhotoProvider.openAI.defaultModel)
        XCTAssertEqual(defaults.foodPhotoModel(for: .custom), "")

        XCTAssertEqual(defaults.experimentalFoodPhotoCustomBase, "")
        defaults.experimentalFoodPhotoCustomBase = "  https://example.com/v1 \n"
        XCTAssertEqual(defaults.experimentalFoodPhotoCustomBase, "https://example.com/v1")
        defaults.removePersistentDomain(forName: suite)

        // A test can put its own key store in the place of a service's Keychain item.
        let memory = FoodPhotoMemoryKeyStore()
        FoodPhotoServices.setKeyStore(memory, for: .gemini)
        defer { FoodPhotoServices.setKeyStore(nil, for: .gemini) }
        XCTAssertTrue(FoodPhotoServices.keyStore(for: .gemini) === memory)
        XCTAssertFalse(FoodPhotoServices.keyStore(for: .openAI) === memory)
    }

    // MARK: Addresses

    func testTypedAddresses() {
        XCTAssertEqual(FoodPhotoEndpoint.baseURL(from: " https://example.com/v1/ ")?.absoluteString, "https://example.com/v1")
        XCTAssertEqual(FoodPhotoEndpoint.baseURL(from: "https://example.com")?.absoluteString, "https://example.com")
        for refused in ["", "https://", "http://example.com/v1", "example.com/v1", "ftp://example.com", "https://user:secret@example.com/v1",
                        "https://user@example.com/v1", "https://example.com/v1?key=1", "https://example.com/v1#top"] {
            XCTAssertNil(FoodPhotoEndpoint.baseURL(from: refused), refused)
        }
        XCTAssertEqual(FoodPhotoEndpoint.chatCompletionsURL(base: "https://example.com/v1")?.absoluteString, "https://example.com/v1/chat/completions")
        XCTAssertEqual(FoodPhotoEndpoint.chatCompletionsURL(base: "https://example.com/v1/chat/completions/")?.absoluteString, "https://example.com/v1/chat/completions")
        XCTAssertEqual(FoodPhotoEndpoint.modelsURL(base: "https://example.com/v1")?.absoluteString, "https://example.com/v1/models")
        XCTAssertEqual(FoodPhotoEndpoint.modelsURL(base: "https://example.com/v1/chat/completions")?.absoluteString, "https://example.com/v1/models")
        XCTAssertNil(FoodPhotoEndpoint.chatCompletionsURL(base: "http://example.com/v1"))
        XCTAssertNil(FoodPhotoEndpoint.modelsURL(base: "http://example.com/v1"))
    }

    func testTheAddressOfEveryService() {
        XCTAssertEqual(FoodPhotoEndpoint.requestURL(for: .anthropic, customBase: "")?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(FoodPhotoEndpoint.requestURL(for: .openAI, customBase: "")?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(FoodPhotoEndpoint.requestURL(for: .openRouter, customBase: "")?.absoluteString, "https://openrouter.ai/api/v1/chat/completions")
        XCTAssertEqual(FoodPhotoEndpoint.requestURL(for: .gemini, customBase: "")?.absoluteString,
                       "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")
        XCTAssertEqual(FoodPhotoEndpoint.requestURL(for: .custom, customBase: "https://llm.example.com/v1")?.absoluteString, "https://llm.example.com/v1/chat/completions")
        XCTAssertNil(FoodPhotoEndpoint.requestURL(for: .custom, customBase: ""))
        XCTAssertEqual(FoodPhotoEndpoint.modelsURL(for: .anthropic, customBase: "")?.absoluteString, "https://api.anthropic.com/v1/models?limit=100")
        XCTAssertEqual(FoodPhotoEndpoint.modelsURL(for: .openAI, customBase: "")?.absoluteString, "https://api.openai.com/v1/models")
        XCTAssertEqual(FoodPhotoEndpoint.modelsURL(for: .openRouter, customBase: "")?.absoluteString, "https://openrouter.ai/api/v1/models")
        XCTAssertEqual(FoodPhotoEndpoint.modelsURL(for: .gemini, customBase: "")?.absoluteString, "https://generativelanguage.googleapis.com/v1beta/openai/models")
        XCTAssertEqual(FoodPhotoEndpoint.modelsURL(for: .custom, customBase: "https://llm.example.com/v1")?.absoluteString, "https://llm.example.com/v1/models")
        // The question before a photo is sent names the host.
        XCTAssertEqual(FoodPhotoEndpoint.hostName(for: .openAI, customBase: ""), "api.openai.com")
        XCTAssertEqual(FoodPhotoEndpoint.hostName(for: .custom, customBase: "https://llm.example.com/v1"), "llm.example.com")
        XCTAssertEqual(FoodPhotoEndpoint.hostName(for: .custom, customBase: "http://llm.example.com"), FoodPhotoProvider.custom.displayName)
    }

    // MARK: Requests

    func testAResponsesRequest() throws {
        let object = try json(FoodPhotoOpenAICodec.requestBody(wire: .openAIResponses, model: "gpt-5.4-mini", jpeg: Data([1, 2, 3]), input: input, structured: true))
        XCTAssertEqual(object["model"] as? String, "gpt-5.4-mini")
        XCTAssertEqual(object["store"] as? Bool, false)
        XCTAssertEqual(object["max_output_tokens"] as? Int, FoodPhotoOpenAICodec.maximumTokens)
        XCTAssertFalse((object["instructions"] as? String ?? "").isEmpty)
        let messages = try XCTUnwrap(object["input"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0]["role"] as? String, "user")
        let content = try XCTUnwrap(messages[0]["content"] as? [[String: Any]])
        XCTAssertEqual(content.map { $0["type"] as? String }, ["input_text", "input_image"])
        XCTAssertTrue((content[0]["text"] as? String ?? "").contains("about 400 mL"))
        XCTAssertEqual(content[1]["image_url"] as? String, "data:image/jpeg;base64,AQID")
        let format = try XCTUnwrap((object["text"] as? [String: Any])?["format"] as? [String: Any])
        XCTAssertEqual(format["type"] as? String, "json_schema")
        XCTAssertEqual(format["name"] as? String, "food_photo")
        XCTAssertEqual(format["strict"] as? Bool, true)
        XCTAssertNotNil(format["schema"])
        let plain = try json(FoodPhotoOpenAICodec.requestBody(wire: .openAIResponses, model: "m", jpeg: Data([1]), input: input, structured: false))
        XCTAssertNil(plain["text"])
    }

    func testAChatRequest() throws {
        let object = try json(FoodPhotoOpenAICodec.requestBody(wire: .chatCompletions, model: "openai/gpt-5.4-mini", jpeg: Data([1, 2, 3]), input: input, structured: true))
        XCTAssertEqual(object["model"] as? String, "openai/gpt-5.4-mini")
        XCTAssertEqual(object["max_tokens"] as? Int, FoodPhotoOpenAICodec.maximumTokens)
        // Not every service takes a schema: the answer is read from the text.
        XCTAssertNil(object["response_format"])
        let messages = try XCTUnwrap(object["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.map { $0["role"] as? String }, ["system", "user"])
        let content = try XCTUnwrap(messages[1]["content"] as? [[String: Any]])
        XCTAssertEqual(content.map { $0["type"] as? String }, ["text", "image_url"])
        XCTAssertTrue((content[0]["text"] as? String ?? "").contains("pasta"))
        XCTAssertEqual((content[1]["image_url"] as? [String: Any])?["url"] as? String, "data:image/jpeg;base64,AQID")
        // Anthropic has its own codec.
        XCTAssertNil(FoodPhotoOpenAICodec.requestBody(wire: .anthropicMessages, model: "m", jpeg: Data([1]), input: input, structured: false))
    }

    func testTheKeyIsABearerHeaderAndNotInTheBody() throws {
        let body = try XCTUnwrap(FoodPhotoOpenAICodec.requestBody(wire: .chatCompletions, model: "m", jpeg: Data([1]), input: input, structured: false))
        let url = try XCTUnwrap(URL(string: "https://example.com/v1/chat/completions"))
        let request = FoodPhotoOpenAICodec.request(url: url, apiKey: "sk-test", body: body)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url, url)
        XCTAssertEqual(request.value(forHTTPHeaderField: "authorization"), "Bearer sk-test")
        XCTAssertEqual(request.value(forHTTPHeaderField: "content-type"), "application/json")
        XCTAssertFalse(String(data: request.httpBody ?? Data(), encoding: .utf8)?.contains("sk-test") ?? true)
    }

    func testAStructuredOutputRejectionIsRecognised() {
        let complaint = Data(#"{"error":{"message":"Invalid parameter: 'text.format' of type json_schema is not supported with this model."}}"#.utf8)
        XCTAssertTrue(FoodPhotoOpenAICodec.rejectsStructuredOutput(status: 400, data: complaint))
        XCTAssertFalse(FoodPhotoOpenAICodec.rejectsStructuredOutput(status: 500, data: complaint))
        XCTAssertFalse(FoodPhotoOpenAICodec.rejectsStructuredOutput(status: 400, data: Data(#"{"error":{"message":"The model `x` does not exist."}}"#.utf8)))
    }

    // MARK: Answers

    private func read(_ text: String, status: Int = 200, wire: FoodPhotoProvider.Wire) throws -> FoodPhotoGuessList {
        try FoodPhotoOpenAICodec.parseResponse(Data(text.utf8), status: status, wire: wire)
    }

    func testAResponsesAnswerIsRead() throws {
        let answer = #"{"id":"resp_1","object":"response","status":"completed","output":[{"type":"reasoning","summary":[]},{"type":"message","role":"assistant","content":[{"type":"output_text","text":"{\"items\":[{\"name\":\"rice\",\"share\":0.7,\"carbs_per_100g\":28},{\"name\":\"egg\",\"share\":0.3}],\"note\":\"Rice and egg.\"}"}]}]}"#
        let list = try read(answer, wire: .openAIResponses)
        XCTAssertEqual(list.items.map(\.name), ["rice", "egg"])
        XCTAssertEqual(list.items[0].share, 0.7)
        XCTAssertEqual(list.items[0].carbsPer100, 28)
        XCTAssertNil(list.items[1].carbsPer100)
        XCTAssertEqual(list.note, "Rice and egg.")
    }

    func testResponsesAnswersThatSayNo() {
        func fails(_ text: String) -> FoodPhotoEngineError? {
            do {
                _ = try read(text, wire: .openAIResponses)
                return nil
            } catch {
                return error as? FoodPhotoEngineError
            }
        }
        XCTAssertEqual(fails(#"{"status":"completed","output":[{"type":"message","content":[{"type":"refusal","refusal":"No."}]}]}"#), .refused)
        XCTAssertEqual(fails(#"{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"output":[]}"#), .truncated)
        XCTAssertEqual(fails(#"{"status":"incomplete","incomplete_details":{"reason":"content_filter"},"output":[]}"#), .refused)
        XCTAssertEqual(fails(#"{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"sorry"}]}]}"#), .invalidResponse)
        XCTAssertEqual(fails("not json"), .invalidResponse)
    }

    func testAChatAnswerIsRead() throws {
        let fenced = #"{"choices":[{"index":0,"message":{"role":"assistant","content":"```json\n{\"items\":[{\"name\":\"egg\",\"share\":1}]}\n```"},"finish_reason":"stop"}]}"#
        XCTAssertEqual(try read(fenced, wire: .chatCompletions).items.map(\.name), ["egg"])
        let parts = #"{"choices":[{"message":{"content":[{"type":"text","text":"{\"items\":[{\"name\":\"soup\",\"share\":1}]}"}]},"finish_reason":"stop"}]}"#
        XCTAssertEqual(try read(parts, wire: .chatCompletions).items.map(\.name), ["soup"])
    }

    func testChatAnswersThatSayNo() {
        func fails(_ text: String) -> FoodPhotoEngineError? {
            do {
                _ = try read(text, wire: .chatCompletions)
                return nil
            } catch {
                return error as? FoodPhotoEngineError
            }
        }
        XCTAssertEqual(fails(#"{"choices":[{"message":{"content":"{\"items\":[{\"name\":\"eg"},"finish_reason":"length"}]}"#), .truncated)
        XCTAssertEqual(fails(#"{"choices":[{"message":{"content":null,"refusal":"I cannot help with that."},"finish_reason":"stop"}]}"#), .refused)
        XCTAssertEqual(fails(#"{"choices":[{"message":{"content":""},"finish_reason":"content_filter"}]}"#), .refused)
        XCTAssertEqual(fails(#"{"choices":[{"message":{"content":"I see rice."},"finish_reason":"stop"}]}"#), .invalidResponse)
        XCTAssertEqual(fails(#"{"choices":[]}"#), .invalidResponse)
    }

    func testServiceErrorsAreNamed() {
        func fails(_ text: String, status: Int, wire: FoodPhotoProvider.Wire = .chatCompletions) -> FoodPhotoEngineError? {
            do {
                _ = try read(text, status: status, wire: wire)
                return nil
            } catch {
                return error as? FoodPhotoEngineError
            }
        }
        XCTAssertEqual(fails(#"{"error":{"message":"Incorrect API key provided","type":"invalid_request_error"}}"#, status: 401, wire: .openAIResponses),
                       .http(status: 401, message: "Incorrect API key provided"))
        XCTAssertEqual(fails(#"{"error":"Unauthorized"}"#, status: 401), .http(status: 401, message: "Unauthorized"))
        // Gemini wraps its error in an array.
        XCTAssertEqual(fails(#"[{"error":{"code":400,"message":"API key not valid."}}]"#, status: 400), .http(status: 400, message: "API key not valid."))
        XCTAssertEqual(fails("<html>bad gateway</html>", status: 502), .http(status: 502, message: nil))
        // OpenRouter reports a failure of the model behind it with status 200.
        XCTAssertEqual(fails(#"{"error":{"message":"Provider returned error","code":502}}"#, status: 200), .http(status: 502, message: "Provider returned error"))
        XCTAssertEqual(FoodPhotoEngineError.http(status: 401, message: "x").localizedDescription, FoodPhotoEngineError.http(status: 403, message: nil).localizedDescription)
    }

    // MARK: The lists of models

    private func models(_ text: String, _ provider: FoodPhotoProvider) -> [String] {
        FoodPhotoCloudModelList.parse(Data(text.utf8), provider: provider)
    }

    func testTheModelsOfOpenAI() {
        let ids = ["gpt-5.4-mini", "gpt-6.2-sol", "text-embedding-3-large", "whisper-1", "dall-e-3", "o3", "omni-moderation-latest", "gpt-image-1",
                   "gpt-5.4-mini", "tts-1", "gpt-4o-realtime-preview", "chatgpt-4o-latest", "o1-pro"]
        let text = "{\"data\":[" + ids.map { "{\"id\":\"\($0)\"}" }.joined(separator: ",") + "]}"
        XCTAssertEqual(models(text, .openAI), ["gpt-5.4-mini", "gpt-6.2-sol", "o1-pro", "o3"])
    }

    func testTheModelsOfGemini() {
        let text = #"{"data":[{"id":"models/gemini-3.8-flash"},{"id":"models/gemini-3.8-pro"},{"id":"models/text-embedding-004"},{"id":"models/imagen-4"},{"id":"models/gemini-3.8-flash-image"},{"id":"models/gemini-live-3.8"}]}"#
        XCTAssertEqual(models(text, .gemini), ["gemini-3.8-flash", "gemini-3.8-pro"])
    }

    func testTheModelsOfOpenRouterThatReadPhotos() {
        let text = """
        {"data":[{"id":"openai/gpt-5.4-mini","architecture":{"input_modalities":["text","image"],"output_modalities":["text"]}},
        {"id":"x/text-only","architecture":{"input_modalities":["text"],"output_modalities":["text"]}},
        {"id":"x/image-maker","architecture":{"input_modalities":["text","image"],"output_modalities":["image"]}},
        {"id":"y/no-architecture"}]}
        """
        XCTAssertEqual(models(text, .openRouter), ["openai/gpt-5.4-mini", "y/no-architecture"])
    }

    func testTheFreeModelsOfOpenRouterComeFirst() {
        let text = """
        {"data":[
        {"id":"openai/gpt-5.4-mini","name":"OpenAI: GPT-5.4 Mini","pricing":{"prompt":"0.00000075","completion":"0.0000045"},"architecture":{"input_modalities":["text","image"],"output_modalities":["text"]}},
        {"id":"google/gemma-4-27b-it:free","name":"Google: Gemma 4 27B (free)","pricing":{"prompt":"0","completion":"0"},"architecture":{"input_modalities":["text","image"],"output_modalities":["text"]}},
        {"id":"zeta/free-by-price","pricing":{"prompt":"0","completion":"0","image":"0"},"architecture":{"input_modalities":["text","image"],"output_modalities":["text"]}},
        {"id":"alpha/text-only-free:free","pricing":{"prompt":"0","completion":"0"},"architecture":{"input_modalities":["text"],"output_modalities":["text"]}},
        {"id":"openrouter/auto","pricing":{"prompt":"-1","completion":"-1"},"architecture":{"input_modalities":["text","image"],"output_modalities":["text"]}},
        {"id":"x/image-maker","architecture":{"input_modalities":["text","image"],"output_modalities":["image"]}},
        {"id":"b/numeric-prices","pricing":{"prompt":0,"completion":0}}]}
        """
        let entries = FoodPhotoCloudModelList.entries(Data(text.utf8), provider: .openRouter)
        // Free first, each group by id; a model that makes pictures is not in the list; "-1" is a variable price, not free.
        XCTAssertEqual(entries.map(\.id), ["alpha/text-only-free:free", "b/numeric-prices", "google/gemma-4-27b-it:free", "zeta/free-by-price",
                                           "openai/gpt-5.4-mini", "openrouter/auto"])
        XCTAssertEqual(entries.map(\.isFree), [true, true, true, true, false, false])
        // The list says whether a model reads photos; no architecture means it does not say.
        XCTAssertEqual(entries.map(\.seesPhotos), [false, nil, true, true, true, true])
        XCTAssertEqual(entries[2].name, "Google: Gemma 4 27B (free)")
        XCTAssertEqual(entries[3].name, "zeta/free-by-price")
        // The ids that can answer about a photo leave out the model the list says cannot.
        XCTAssertEqual(models(text, .openRouter), ["b/numeric-prices", "google/gemma-4-27b-it:free", "zeta/free-by-price", "openai/gpt-5.4-mini", "openrouter/auto"])
        // Only OpenRouter has prices: the same entry from another service is not marked free.
        XCTAssertEqual(FoodPhotoCloudModelList.entries(Data(#"{"data":[{"id":"gpt-5.4-mini","pricing":{"prompt":"0","completion":"0"}}]}"#.utf8), provider: .openAI).map(\.isFree), [false])
    }

    func testTheNamesOfTheListedModels() {
        let anthropic = FoodPhotoCloudModelList.entries(Data(#"{"data":[{"id":"claude-opus-5-5","display_name":"Claude Opus 5.5"},{"id":"claude-x"}]}"#.utf8), provider: .anthropic)
        XCTAssertEqual(anthropic.map(\.name), ["Claude Opus 5.5", "claude-x"])
        XCTAssertEqual(anthropic.map(\.seesPhotos), [nil, nil])
        // The list is not cut at three hundred models.
        let many = "{\"data\":[" + (0 ..< 450).map { "{\"id\":\"vendor/model-\(String(format: "%03d", $0))\"}" }.joined(separator: ",") + "]}"
        XCTAssertEqual(FoodPhotoCloudModelList.entries(Data(many.utf8), provider: .openRouter).count, 450)
    }

    func testOpenRouterListNeedsNoKey() throws {
        XCTAssertFalse(FoodPhotoProvider.openRouter.listNeedsKey)
        for provider in [FoodPhotoProvider.anthropic, .openAI, .chatGPT, .gemini, .custom] { XCTAssertTrue(provider.listNeedsKey, provider.rawValue) }
        let open = try XCTUnwrap(FoodPhotoCloudModelList.request(provider: .openRouter, apiKey: nil, customBase: ""))
        XCTAssertEqual(open.url?.absoluteString, "https://openrouter.ai/api/v1/models")
        XCTAssertNil(open.value(forHTTPHeaderField: "authorization"))
        let withKey = try XCTUnwrap(FoodPhotoCloudModelList.request(provider: .openRouter, apiKey: "k", customBase: ""))
        XCTAssertEqual(withKey.value(forHTTPHeaderField: "authorization"), "Bearer k")
        XCTAssertNil(FoodPhotoCloudModelList.request(provider: .openAI, apiKey: nil, customBase: ""))
        XCTAssertNil(FoodPhotoCloudModelList.request(provider: .anthropic, apiKey: nil, customBase: ""))
    }

    func testTheModelsOfTheOthersAreKept() {
        let text = #"{"data":[{"id":"claude-sonnet-5-5"},{"id":"claude-haiku-5-5"},{"id":"claude-opus-5-5"},{"id":""},{"name":"no id"}]}"#
        XCTAssertEqual(models(text, .anthropic), ["claude-haiku-5-5", "claude-opus-5-5", "claude-sonnet-5-5"])
        XCTAssertEqual(models(#"{"data":[{"id":"Local-7B"},{"id":"embedding-x"}]}"#, .custom), ["embedding-x", "Local-7B"])
        XCTAssertEqual(models("not json", .openAI), [])
        XCTAssertEqual(models(#"{"object":"list"}"#, .openAI), [])
    }

    func testTheRequestForAListOfModels() throws {
        let anthropic = try XCTUnwrap(FoodPhotoCloudModelList.request(provider: .anthropic, apiKey: "k", customBase: ""))
        XCTAssertEqual(anthropic.httpMethod, "GET")
        XCTAssertEqual(anthropic.value(forHTTPHeaderField: "x-api-key"), "k")
        XCTAssertEqual(anthropic.value(forHTTPHeaderField: "anthropic-version"), FoodPhotoCloudCodec.apiVersion)
        XCTAssertNil(anthropic.value(forHTTPHeaderField: "authorization"))
        let openAI = try XCTUnwrap(FoodPhotoCloudModelList.request(provider: .openAI, apiKey: "k", customBase: ""))
        XCTAssertEqual(openAI.value(forHTTPHeaderField: "authorization"), "Bearer k")
        XCTAssertNil(openAI.value(forHTTPHeaderField: "x-api-key"))
        XCTAssertEqual(FoodPhotoCloudModelList.request(provider: .custom, apiKey: "k", customBase: "https://llm.example.com/v1")?.url?.absoluteString, "https://llm.example.com/v1/models")
        XCTAssertNil(FoodPhotoCloudModelList.request(provider: .custom, apiKey: "k", customBase: "http://llm.example.com/v1"))
    }
}
