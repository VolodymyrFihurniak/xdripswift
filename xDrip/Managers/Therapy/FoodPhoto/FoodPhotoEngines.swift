//
//  FoodPhotoEngines.swift
//  xdrip
//
//  Food photo (fork extension): the engines that say what is on the plate.
//  - The on-device engine: Apple's on-device language model (FoundationModels, iOS 26, Apple Intelligence). In the
//    iOS 26 SDK that model takes text only, so it is not shown the photo: it reads the labels Vision's image
//    classifier finds in it, the measured volume and what the person typed. The classifier's labels are coarse;
//    when they do not name the food, the model returns less rather than more.
//  - The cloud engine: the photo itself goes to the service the person chose (Anthropic Messages, OpenAI Responses,
//    or a chat-completions service such as OpenRouter, Gemini's compatible address or an address the person types),
//    only as a fallback and only after the person has switched it on, saved a key for that service and agreed to
//    that photo. Raw HTTP (there is no Swift SDK).
//  Never compiled or tried against a real model.
//

import Foundation
import UIKit
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - The API key

protocol FoodPhotoKeyStoring: AnyObject {
    func apiKey() -> String?
    @discardableResult func save(apiKey: String) -> Bool
    func deleteKey()
}

/// One generic-password Keychain item, readable while the phone is unlocked and never leaving this device.
final class FoodPhotoKeychainKeyStore: FoodPhotoKeyStoring {
    private let service: String
    private let account: String

    /// One item per service of the photo flow; Anthropic's keeps the account the first version used.
    init(service: String = ConstantsHomeView.applicationName + ".foodphoto", account: String = FoodPhotoProvider.anthropic.keychainAccount) {
        self.service = service
        self.account = account
    }

    func apiKey() -> String? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    @discardableResult
    func save(apiKey: String) -> Bool {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return false }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let query = baseQuery()
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            attributes.forEach { item[$0.key] = $0.value }
            return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    func deleteKey() {
        SecItemDelete(baseQuery() as CFDictionary)
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
    }
}

/// Keeps the key in memory only, for tests.
final class FoodPhotoMemoryKeyStore: FoodPhotoKeyStoring {
    private var key: String?

    func apiKey() -> String? { key }

    @discardableResult
    func save(apiKey: String) -> Bool {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        key = trimmed
        return true
    }

    func deleteKey() { key = nil }
}

enum FoodPhotoServices {
    private static let lock = NSLock()
    private static var stores: [FoodPhotoProvider: FoodPhotoKeyStoring] = [:]

    /// The key of one service: a Keychain item of its own, unless a test put another store in its place.
    static func keyStore(for provider: FoodPhotoProvider) -> FoodPhotoKeyStoring {
        lock.withLock {
            if let store = stores[provider] { return store }
            let store = FoodPhotoKeychainKeyStore(account: provider.keychainAccount)
            stores[provider] = store
            return store
        }
    }

    static func setKeyStore(_ store: FoodPhotoKeyStoring?, for provider: FoodPhotoProvider) {
        lock.withLock { stores[provider] = store }
    }
}

// MARK: - Cloud engine

final class FoodPhotoCloudEngine: FoodPhotoEngine {
    let kind = FoodPhotoEngineKind.cloud
    let provider: FoodPhotoProvider
    private let keys: FoodPhotoKeyStoring
    private let model: String
    private let customBase: String
    private let session: URLSession

    var title: String { provider.displayName }

    init(provider: FoodPhotoProvider = .anthropic, keys: FoodPhotoKeyStoring? = nil, model: String? = nil,
         customBase: String = UserDefaults.standard.experimentalFoodPhotoCustomBase, session: URLSession = FoodPhotoCloudEngine.makeSession()) {
        self.provider = provider
        self.keys = keys ?? FoodPhotoServices.keyStore(for: provider)
        self.model = model ?? UserDefaults.standard.foodPhotoModel(for: provider)
        self.customBase = customBase
        self.session = session
    }

    /// No cookies, no cache and no stored credentials: the request carries the photo and the key, nothing else.
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 120
        return URLSession(configuration: configuration)
    }

    func identify(_ input: FoodPhotoEngineInput) async throws -> FoodPhotoGuessList {
        guard let jpeg = input.jpeg else { throw FoodPhotoEngineError.noPhoto }
        guard let key = keys.apiKey(), !key.isEmpty else { throw FoodPhotoEngineError.missingKey }
        guard !model.isEmpty else { throw FoodPhotoEngineError.missingModel }
        switch provider.wire {
        case .anthropicMessages:
            return try await identifyWithAnthropic(key: key, jpeg: jpeg, input: input)
        case .openAIResponses, .chatCompletions:
            return try await identifyWithOpenAIStyle(key: key, jpeg: jpeg, input: input)
        }
    }

    private func identifyWithAnthropic(key: String, jpeg: Data, input: FoodPhotoEngineInput) async throws -> FoodPhotoGuessList {
        // The server-side refusal fallback is asked for with the default model only; a 400 that complains about it
        // repeats the request without it.
        let useFallback = model == FoodPhotoSettings.defaultModel
        var (data, status) = try await sendToAnthropic(key: key, jpeg: jpeg, input: input, withFallback: useFallback)
        if useFallback, FoodPhotoCloudCodec.rejectsFallback(status: status, data: data) {
            (data, status) = try await sendToAnthropic(key: key, jpeg: jpeg, input: input, withFallback: false)
        }
        return try FoodPhotoCloudCodec.parseResponse(data, status: status)
    }

    private func sendToAnthropic(key: String, jpeg: Data, input: FoodPhotoEngineInput, withFallback: Bool) async throws -> (Data, Int) {
        guard let request = FoodPhotoCloudCodec.request(apiKey: key, model: model, jpeg: jpeg, input: input, withFallback: withFallback) else {
            throw FoodPhotoEngineError.invalidResponse
        }
        return try await send(request)
    }

    /// OpenAI (Responses API) and the chat-completions services. The Responses request asks for the JSON schema and is
    /// repeated without it when the model does not take one.
    private func identifyWithOpenAIStyle(key: String, jpeg: Data, input: FoodPhotoEngineInput) async throws -> FoodPhotoGuessList {
        guard let url = FoodPhotoEndpoint.requestURL(for: provider, customBase: customBase) else { throw FoodPhotoEngineError.invalidEndpoint }
        var structured = provider.wire == .openAIResponses
        var (data, status) = try await sendToOpenAIStyle(url: url, key: key, jpeg: jpeg, input: input, structured: structured)
        if structured, FoodPhotoOpenAICodec.rejectsStructuredOutput(status: status, data: data) {
            structured = false
            (data, status) = try await sendToOpenAIStyle(url: url, key: key, jpeg: jpeg, input: input, structured: structured)
        }
        return try FoodPhotoOpenAICodec.parseResponse(data, status: status, wire: provider.wire)
    }

    private func sendToOpenAIStyle(url: URL, key: String, jpeg: Data, input: FoodPhotoEngineInput, structured: Bool) async throws -> (Data, Int) {
        guard let body = FoodPhotoOpenAICodec.requestBody(wire: provider.wire, model: model, jpeg: jpeg, input: input, structured: structured) else {
            throw FoodPhotoEngineError.invalidResponse
        }
        return try await send(FoodPhotoOpenAICodec.request(url: url, apiKey: key, body: body))
    }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw FoodPhotoEngineError.network(error.localizedDescription)
        }
    }

    /// The model names a service offers ("Load models" in Settings), or what went wrong.
    static func loadModels(provider: FoodPhotoProvider, apiKey: String, customBase: String, session: URLSession = makeSession()) async throws -> [String] {
        guard let request = FoodPhotoCloudModelList.request(provider: provider, apiKey: apiKey, customBase: customBase) else { throw FoodPhotoEngineError.invalidEndpoint }
        let data: Data
        let status: Int
        do {
            let (body, response) = try await session.data(for: request)
            data = body
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
        } catch {
            throw FoodPhotoEngineError.network(error.localizedDescription)
        }
        guard status == 200 else {
            throw FoodPhotoEngineError.http(status: status, message: FoodPhotoOpenAICodec.errorMessage(FoodPhotoOpenAICodec.object(from: data)))
        }
        return FoodPhotoCloudModelList.parse(data, provider: provider)
    }
}

// MARK: - On-device engine

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
struct FoodPhotoLocalItem {
    @Guide(description: "Generic English food-table name, for example rice, white, cooked")
    var name: String
    @Guide(description: "Fraction of the food volume, from 0 to 1")
    var share: Double
    @Guide(description: "Grams of carbohydrate in 100 g of the food as served")
    var carbsPer100: Double
    @Guide(description: "Grams of protein in 100 g of the food as served")
    var proteinPer100: Double
    @Guide(description: "Grams of fat in 100 g of the food as served")
    var fatPer100: Double
    @Guide(description: "Weight of this food on the plate in grams when the volume was not measured, otherwise 0")
    var grams: Double
}

@available(iOS 26.0, *)
@Generable
struct FoodPhotoLocalAnswer {
    @Guide(description: "The foods on the plate, at most eight")
    var items: [FoodPhotoLocalItem]
}

@available(iOS 26.0, *)
struct FoodPhotoLocalModelEngine: FoodPhotoEngine {
    var kind: FoodPhotoEngineKind { .local }
    var title: String { "Apple Intelligence" }

    func identify(_ input: FoodPhotoEngineInput) async throws -> FoodPhotoGuessList {
        // The model answers only in the languages of Apple Intelligence, which follow the language set on the phone.
        guard SystemLanguageModel.default.supportsLocale(Locale.current) else {
            throw FoodPhotoEngineError.appleLanguage(FoodPhotoLocalModel.languageDescription())
        }
        // Without a label and without words from the person the model would have nothing to go on.
        let hasLabel = input.labels.contains { $0.confidence >= 0.05 }
        guard hasLabel || !FoodPhotoPrompt.cleanedHint(input.hint).isEmpty else { throw FoodPhotoEngineError.appleNeedsWords }
        let answer: FoodPhotoLocalAnswer
        do {
            let session = LanguageModelSession(instructions: FoodPhotoPrompt.localInstructions)
            answer = try await session.respond(to: FoodPhotoPrompt.localPrompt(input), generating: FoodPhotoLocalAnswer.self).content
        } catch {
            throw FoodPhotoEngineError.apple(FoodPhotoLocalModel.describe(error))
        }
        let items = answer.items.map { item in
            FoodPhotoGuess(name: item.name, share: item.share, carbsPer100: item.carbsPer100, proteinPer100: item.proteinPer100,
                           fatPer100: item.fatPer100, grams: item.grams)
        }
        return FoodPhotoGuessList(items: items, note: nil)
    }
}
#endif

enum FoodPhotoLocalModel {
    /// Whether the chosen on-device model can be used on this phone right now, and if not, why.
    static func availability(defaults: UserDefaults = .standard) -> (available: Bool, reason: String?) {
        switch defaults.experimentalFoodPhotoLocalEngine {
        case .apple: return appleAvailability()
        case .mlx: return FoodPhotoMLXSupport.availability(defaults: defaults)
        }
    }

    static func makeEngine(defaults: UserDefaults = .standard) -> FoodPhotoEngine? {
        switch defaults.experimentalFoodPhotoLocalEngine {
        case .apple: return makeAppleEngine()
        case .mlx: return FoodPhotoMLXSupport.makeEngine(modelId: defaults.experimentalFoodPhotoMLXModel)
        }
    }

    /// Apple's Foundation Models: iOS 26 with Apple Intelligence, switched on, in a language it supports.
    static func appleAvailability() -> (available: Bool, reason: String?) {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                if !SystemLanguageModel.default.supportsLocale(Locale.current) {
                    return (false, FoodPhotoEngineError.appleLanguage(languageDescription()).localizedDescription)
                }
                return (true, nil)
            case let .unavailable(reason):
                switch reason {
                case .deviceNotEligible:
                    return (false, ExperimentalTexts.text("foodPhoto.apple.notEligible", "This iPhone does not support Apple Intelligence"))
                case .appleIntelligenceNotEnabled:
                    return (false, ExperimentalTexts.text("foodPhoto.apple.notEnabled", "Apple Intelligence is switched off in the iPhone's Settings"))
                case .modelNotReady:
                    return (false, ExperimentalTexts.text("foodPhoto.apple.notReady", "Apple's model is still being downloaded. Try again later."))
                @unknown default:
                    return (false, String(describing: reason))
                }
            @unknown default:
                return (false, nil)
            }
        }
        #endif
        return (false, ExperimentalTexts.text("foodPhoto.localNeedsIOS26", "Needs iOS 26 and Apple Intelligence"))
    }

    /// The language the phone is set to, as the person knows it ("Ukrainian (uk-UA)").
    static func languageDescription() -> String {
        let identifier = Locale.preferredLanguages.first ?? Locale.current.identifier
        let name = Locale.current.localizedString(forIdentifier: identifier) ?? identifier
        return name == identifier ? identifier : name + " (" + identifier + ")"
    }

    /// What the system said when Apple's model failed, and its kind, so that a report says more than "failed".
    static func describe(_ error: Error) -> String {
        let text = error.localizedDescription
        let detail = String(describing: error)
        let combined = detail == text || text.contains(detail) ? text : text + " [" + String(detail.prefix(160)) + "]"
        return combined
    }

    private static func makeAppleEngine() -> FoodPhotoEngine? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return FoodPhotoLocalModelEngine() }
        #endif
        return nil
    }
}

// MARK: - Engines for the current settings

enum FoodPhotoEngines {
    /// `keys` replaces the Keychain store of the chosen service (tests).
    static func make(defaults: UserDefaults = .standard, hasPhoto: Bool, keys: FoodPhotoKeyStoring? = nil) -> [FoodPhotoEngine] {
        let provider = defaults.experimentalFoodPhotoProvider
        let store = keys ?? FoodPhotoServices.keyStore(for: provider)
        let order = FoodPhotoPipeline.order(localEnabled: defaults.experimentalFoodPhotoLocal, localAvailable: FoodPhotoLocalModel.availability(defaults: defaults).available,
                                            cloudEnabled: defaults.experimentalFoodPhotoCloud, hasKey: store.apiKey() != nil, hasPhoto: hasPhoto)
        return order.compactMap { kind -> FoodPhotoEngine? in
            switch kind {
            case .local:
                return FoodPhotoLocalModel.makeEngine(defaults: defaults)
            case .cloud:
                return FoodPhotoCloudEngine(provider: provider, keys: store, model: defaults.foodPhotoModel(for: provider),
                                            customBase: defaults.experimentalFoodPhotoCustomBase)
            }
        }
    }
}

// MARK: - Image helpers

enum FoodPhotoVisionLabels {
    /// What Vision's image classifier sees, most likely first. Runs on the phone; the photo goes nowhere.
    static func classify(jpeg: Data, limit: Int = 12) -> [FoodPhotoLabel] {
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(data: jpeg, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        let observations: [VNClassificationObservation] = request.results ?? []
        return observations
            .filter { $0.confidence >= 0.05 }
            .sorted { $0.confidence > $1.confidence }
            .prefix(limit)
            .map { FoodPhotoLabel(identifier: $0.identifier, confidence: Double($0.confidence)) }
    }
}

enum FoodPhotoImage {
    /// The size Anthropic recommends for the long edge of an image.
    static let maximumEdge: CGFloat = 1568

    /// An upright JPEG of at most 1568 px on the long edge. The picture is drawn again, so no location, date or
    /// camera data of the original stays in it.
    static func prepared(from data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > 0 else { return nil }
        let factor = min(1, maximumEdge / longest)
        let target = CGSize(width: (size.width * factor).rounded(), height: (size.height * factor).rounded())
        guard target.width > 0, target.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let rendered = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return rendered.jpegData(compressionQuality: 0.8)
    }
}
