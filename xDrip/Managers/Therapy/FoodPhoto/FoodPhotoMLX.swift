//
//  FoodPhotoMLX.swift
//  xdrip
//
//  Food photo (fork extension): an MLX vision-language model that runs on the phone and is shown the photo itself,
//  as the second choice next to Apple's text-only model.
//  - Packages (project.pbxproj): mlx-swift-lm 3.31.x (products MLXVLM, MLXLMCommon), mlx-swift 0.31.4,
//    swift-huggingface (HuggingFace) and swift-transformers (Tokenizers). Later mlx-swift releases need
//    swift-tools-version 6.3 (Xcode 26.4), so they are held back while the build uses Xcode 26.2. The minimum iOS
//    of the app is 17 because of mlx-swift-lm.
//  - The package's own `#hubDownloader()` / `#huggingFaceTokenizerLoader()` macros are written out below, so the
//    build needs neither swift-syntax nor trust in a macro plugin.
//  - The weights come from Hugging Face once, when the person taps Download (Library/Caches/huggingface/hub, which
//    iOS may empty and which is not backed up). A photo is analysed with local files only: no request is made.
//  Never compiled and never run on a phone.
//

import Foundation

#if canImport(MLXVLM) && canImport(MLXLMCommon) && canImport(HuggingFace) && canImport(Tokenizers)
import CoreImage
import HuggingFace
import MLXLMCommon
import MLXVLM
import Tokenizers
#endif

// MARK: - What the settings screen and the engine list use

enum FoodPhotoMLXSupport {
    /// The MLX packages are part of this build.
    static var isLinked: Bool {
        #if canImport(MLXVLM) && canImport(MLXLMCommon) && canImport(HuggingFace) && canImport(Tokenizers)
        return true
        #else
        return false
        #endif
    }

    /// Usable when the chosen model was downloaded and loaded once on this phone.
    static func availability(defaults: UserDefaults = .standard) -> (available: Bool, reason: String?) {
        guard isLinked else {
            return (false, ExperimentalTexts.text("foodPhoto.mlx.notBuilt", "This build has no MLX support"))
        }
        guard defaults.experimentalFoodPhotoMLXReady == defaults.experimentalFoodPhotoMLXModel,
              hasDownloadedFiles(modelId: defaults.experimentalFoodPhotoMLXModel) else {
            return (false, ExperimentalTexts.text("foodPhoto.mlx.notDownloaded", "Not downloaded"))
        }
        return (true, nil)
    }

    /// Replaces the look at the files in tests (the test host has no downloaded model); nil in the app.
    static var filesCheckForTests: ((String) -> Bool)?

    /// The model's snapshot folder still holds files. The ready marker lives in UserDefaults while the files are in
    /// Library/Caches, which iOS may empty when storage runs short, so the marker alone is not proof.
    static func hasDownloadedFiles(modelId: String) -> Bool {
        if let check = filesCheckForTests { return check(modelId) }
        #if canImport(MLXVLM) && canImport(MLXLMCommon) && canImport(HuggingFace) && canImport(Tokenizers)
        guard let repo = HuggingFace.Repo.ID(rawValue: modelId) else { return false }
        let snapshots = HuggingFace.HubCache.default.repoDirectory(repo: repo, kind: .model).appendingPathComponent("snapshots")
        let entries = try? FileManager.default.contentsOfDirectory(atPath: snapshots.path)
        return !(entries ?? []).isEmpty
        #else
        return false
        #endif
    }

    static func makeEngine(modelId: String) -> FoodPhotoEngine? {
        #if canImport(MLXVLM) && canImport(MLXLMCommon) && canImport(HuggingFace) && canImport(Tokenizers)
        return FoodPhotoMLXEngine(modelId: modelId)
        #else
        return nil
        #endif
    }

    /// Downloads the model from Hugging Face (the only network use) and loads it once to see that it works.
    /// `progress` is called with 0...1 while the files come in.
    static func download(modelId: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        #if canImport(MLXVLM) && canImport(MLXLMCommon) && canImport(HuggingFace) && canImport(Tokenizers)
        do {
            _ = try await FoodPhotoMLXLoader.container(modelId: modelId, useLatest: true, progress: progress)
        } catch {
            throw FoodPhotoEngineError.mlx(error.localizedDescription)
        }
        UserDefaults.standard.experimentalFoodPhotoMLXReady = modelId
        #else
        throw FoodPhotoEngineError.mlx(ExperimentalTexts.text("foodPhoto.mlx.notBuilt", "This build has no MLX support"))
        #endif
    }

    /// Deletes the downloaded files of a model.
    static func removeDownload(modelId: String) throws {
        #if canImport(MLXVLM) && canImport(MLXLMCommon) && canImport(HuggingFace) && canImport(Tokenizers)
        if let repo = HuggingFace.Repo.ID(rawValue: modelId) {
            let directory = HuggingFace.HubCache.default.repoDirectory(repo: repo, kind: .model)
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
        }
        #endif
        if UserDefaults.standard.experimentalFoodPhotoMLXReady == modelId {
            UserDefaults.standard.experimentalFoodPhotoMLXReady = nil
        }
    }
}

#if canImport(MLXVLM) && canImport(MLXLMCommon) && canImport(HuggingFace) && canImport(Tokenizers)

// MARK: - Download and tokenizer bridges (the package's macros, written out)

/// MLXLMCommon asks a `Downloader` for the files; this one fetches them from the Hugging Face Hub. With
/// `useLatest` false it reads the local copy only, so analysing a photo never touches the network.
private struct FoodPhotoHubDownloader: MLXLMCommon.Downloader {
    func download(
        id: String,
        revision: String?,
        matching patterns: [String],
        useLatest: Bool,
        progressHandler: @Sendable @escaping (Foundation.Progress) -> Void
    ) async throws -> URL {
        guard let repo = HuggingFace.Repo.ID(rawValue: id) else {
            throw FoodPhotoEngineError.mlx("\(id) is not a Hugging Face model name (owner/name).")
        }
        return try await HuggingFace.HubClient().downloadSnapshot(
            of: repo,
            revision: revision ?? "main",
            matching: patterns,
            localFilesOnly: !useLatest,
            progressHandler: { @MainActor progress in
                progressHandler(progress)
            }
        )
    }
}

/// swift-transformers' tokenizer seen as MLXLMCommon's.
private struct FoodPhotoTokenizerBridge: MLXLMCommon.Tokenizer {
    private let upstream: any Tokenizers.Tokenizer

    init(_ upstream: any Tokenizers.Tokenizer) {
        self.upstream = upstream
    }

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        upstream.encode(text: text, addSpecialTokens: addSpecialTokens)
    }

    // swift-transformers calls it `decode(tokens:)`.
    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }

    func convertTokenToId(_ token: String) -> Int? {
        upstream.convertTokenToId(token)
    }

    func convertIdToToken(_ id: Int) -> String? {
        upstream.convertIdToToken(id)
    }

    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }

    func applyChatTemplate(
        messages: [[String: any Sendable]],
        tools: [[String: any Sendable]]?,
        additionalContext: [String: any Sendable]?
    ) throws -> [Int] {
        do {
            return try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}

private struct FoodPhotoTokenizerLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        let upstream = try await Tokenizers.AutoTokenizer.from(modelFolder: directory)
        return FoodPhotoTokenizerBridge(upstream)
    }
}

// MARK: - Loading and asking

enum FoodPhotoMLXLoader {
    /// The model as a container. `useLatest` true downloads (or updates) the files, false uses what is on the phone.
    static func container(modelId: String, useLatest: Bool, progress: @escaping @Sendable (Double) -> Void) async throws -> ModelContainer {
        try await VLMModelFactory.shared.loadContainer(
            from: FoodPhotoHubDownloader(),
            using: FoodPhotoTokenizerLoader(),
            configuration: ModelConfiguration(id: modelId),
            useLatest: useLatest,
            progressHandler: { progress($0.fractionCompleted) }
        )
    }
}

/// Sees the photo. Asked with the same instructions as the cloud model, because it gets the same input (the photo,
/// the measured volume and the person's words) and has to answer with the same JSON.
struct FoodPhotoMLXEngine: FoodPhotoEngine {
    let modelId: String

    var kind: FoodPhotoEngineKind { .local }

    func identify(_ input: FoodPhotoEngineInput) async throws -> FoodPhotoGuessList {
        guard let jpeg = input.jpeg, let image = CIImage(data: jpeg) else { throw FoodPhotoEngineError.noPhoto }
        let container: ModelContainer
        do {
            container = try await FoodPhotoMLXLoader.container(modelId: modelId, useLatest: false, progress: { _ in })
        } catch {
            // iOS may have emptied Library/Caches: forget the ready marker so Settings asks for a new download.
            if !FoodPhotoMLXSupport.hasDownloadedFiles(modelId: modelId) {
                UserDefaults.standard.experimentalFoodPhotoMLXReady = nil
                throw FoodPhotoEngineError.mlxNotReady
            }
            throw FoodPhotoEngineError.mlx(error.localizedDescription)
        }
        let session = ChatSession(container, instructions: FoodPhotoPrompt.cloudSystem,
                                  generateParameters: GenerateParameters(maxTokens: 900, temperature: 0.2))
        let answer: String
        do {
            answer = try await session.respond(to: FoodPhotoPrompt.cloudUser(input), image: UserInput.Image.ciImage(image))
        } catch {
            throw FoodPhotoEngineError.mlx(error.localizedDescription)
        }
        guard let list = FoodPhotoCloudCodec.parseGuesses(from: answer) else { throw FoodPhotoEngineError.noAnswer }
        return list
    }
}

#endif
