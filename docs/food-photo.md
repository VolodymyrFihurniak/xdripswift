# Food photo (carb estimate from a picture)

Settings → **Experimental features** → **Treatments and devices** → **Meals** → **Food photo**.
Off by default. Turn on **Estimate carbs from a photo** and a carbs entry in the treatment editor gets
an **Estimate from a photo** button next to **Food library**.

**Nothing here has been compiled, run or tried on a phone.** The code was written without a Swift
compiler, a depth camera, Apple Intelligence or an API key; the first compile is the GitHub Actions
build. The unit tests pin the arithmetic (volume from synthetic depth scenes, the food matching, the
cloud request and response handling) with numbers computed by `tools/food_photo_reference.py`; they
say nothing about how a real LiDAR frame, the Foundation Models framework or the cloud service
behaves. Expect to find problems, and expect the estimate itself to be rough (see "Accuracy").

## How it works

1. **Photo and depth.** The camera screen asks for the photo and, when the phone has one, a depth
   map (LiDAR on Pro iPhones, otherwise a dual-camera phone's disparity depth). A photo chosen from
   the library has no depth data, so no volume is measured for it.
2. **Volume** (`FoodVolumeEstimator`, `FoodPhotoVolume.swift`). The depth map becomes a point cloud
   with the camera's own intrinsics. A plane is fitted to a ring of table around the dashed circle
   of the preview (4 rounds of robust trimming, 3 x 1.4826 x MAD), then every point inside the circle
   gets its height above that plane. The plate's own level is the most common height in a 2 mm
   histogram between -6 and 40 mm; food is what stands more than 5 mm above that level. The sum of
   those heights times the pixel footprint is the volume in mL.
   - The plate has to be inside the circle with a visible, flat table around it. A plate that
     covers the whole ring, a tilted phone or a mostly unmeasured frame is reported in words
     (`noTable`, `tooFewMeasurements`, `noFood`) and no volume is used.
   - The band shown with the volume is a fixed +-30 %. It is a rule of thumb, not a measured error.
3. **Composition.** A model names the foods and gives each a share of the volume (and, optionally,
   per-100 g nutrition values). Names are matched to the food library staples and your own foods
   (`FoodPhotoMealBuilder`). Grams = volume x share x density. The density comes from the matched
   food's household measure (cup, else tablespoon, else teaspoon: grams per mL), otherwise 1.0 g/mL
   and the result says so. With no volume the model's own grams, or the food's first typical
   portion, are used and the result says that too. A food with no nutrition values is listed as
   "not used" instead of being guessed.
4. **Review.** The result opens in the same meal editor as the Food library. Carbs (and protein and
   fat when logged) reach the treatment only after you tap **Use**, so every amount can be changed.

## The two models

Both sit behind the `FoodPhotoEngine` protocol in `FoodPhotoEngines.swift`, so another engine can be
added without touching the rest.

- **On this phone** (on by default once the feature is on). Two engines can sit here, chosen by the
  **Model on this phone** picker (`experimentalFoodPhotoLocalEngine`); nothing leaves the phone with either.
  - **Apple Intelligence** (default): Apple's Foundation Models framework (iOS 26) with guided
    generation. In the iOS 26 SDK that framework takes text only, so it does **not see the photo**: it is
    given the labels of Vision's image classifier, the measured volume and the text you typed. It is good
    at turning "pasta, tomato, cheese" into amounts and weak at recognising a dish by itself; type what
    the meal is when it guesses wrong.
  - **MLX vision model** (`FoodPhotoMLX.swift`): an open vision-language model that **does see the photo**,
    run by Apple's MLX on the phone's GPU. The weights are not part of the app: tap **Download** once
    (Wi-Fi advised, the files are large) and they are fetched from Hugging Face into the app's
    `Library/Caches/huggingface/hub` (not backed up, iOS may clear it when space is short; **Delete
    download** removes it). Analysing a photo then makes no network request at all (`useLatest: false`
    loads local files only), and a model that is not downloaded gives a clear message instead of a
    silent download. Presets: `HuggingFaceTB/SmolVLM2-500M-Video-Instruct-mlx` (small, default) and
    `mlx-community/Qwen2.5-VL-3B-Instruct-4bit` (larger, better, needs more memory: the app has no
    increased-memory entitlement, so iOS may end it on a phone with little RAM); any other
    MLX-converted vision model id can be typed. It is asked for the same JSON answer as the cloud model
    (`FoodPhotoCloudCodec.parseGuesses`, so a fenced or chatty answer still parses) and reports as a
    local engine.
- **Cloud** (off by default, optional fallback). Used only when the on-device model cannot answer.
  It sends the photo itself to the Anthropic Messages API with **your own API key**. Details:
  - The key is typed into the settings screen and kept in the Keychain of this phone
    (`WhenUnlockedThisDeviceOnly`; it is never written to UserDefaults, so the app's own backups do not carry it).
  - **Every photo is confirmed on a prompt** before it is sent. Allowing the feature once does not
    allow any later photo.
  - The picture is drawn again before sending (at most 1568 px on the long edge, JPEG), so location
    and date metadata are not included. What you typed in the hint field is sent with it.
  - The model name is editable; the default is `claude-opus-5-5`. For that default the request
    also asks the service for its server-side fallback; if the service rejects that parameter the
    request is repeated once without it.
  - Usage is billed to your Anthropic account.

If neither engine is usable the screen says what to turn on.

### How the MLX packages are linked (and why it looks unusual)

The app links four Swift packages (`xdrip.xcodeproj`, "Package Dependencies"): `mlx-swift-lm`
(`upToNextMinor 3.31.4`: products `MLXVLM`, `MLXLMCommon`), `mlx-swift` (`exact 0.31.4`: `MLX`),
`swift-huggingface` (`upToNextMajor 0.9.0`: `HuggingFace`) and `swift-transformers`
(`upToNextMajor 1.3.0`: `Tokenizers`). No `Package.resolved` is committed; CI resolves the pins.

- **iOS 17.0 is the new minimum** of the app and its tests (mlx-swift-lm needs iOS 17). The widget
  extension stays on 16.2 and the notification extension on 17.4. iPhone 8 and X can no longer install the app.
- **Versions are pinned low on purpose.** `mlx-swift` 0.31.5 and later declare swift-tools-version
  6.3, and `mlx-swift-lm` 3.32 and later require `mlx-swift` 0.33; the CI runs Xcode 26.2 (Swift 6.2) and
  cannot read a 6.3 manifest (`mlx-swift` 0.31.4 is tools 5.12, `mlx-swift-lm` 3.31 is tools 6.1).
  Raise the pins only together with the CI's Xcode (26.4 or later).
- **The package macros are not used.** mlx-swift-lm's `#hubDownloader()` and
  `#huggingFaceTokenizerLoader()` pull in swift-syntax and need macro trust on CI. `FoodPhotoMLX.swift`
  contains the same few lines by hand (`FoodPhotoHubDownloader`, `FoodPhotoTokenizerLoader`), and loads
  the model through `VLMModelFactory.shared.loadContainer` directly, so no registry lookup by class
  name (which the linker could strip) is involved.
- The whole file sits behind `#if canImport(MLXVLM) && ...`, so a build without the packages still
  compiles and the picker says the model is not built in (`FoodPhotoMLXSupport.isLinked`).
- **No increased-memory-limit entitlement was added**: it would need the fastlane `identifiers`
  capability list and the provisioning profiles regenerated, which is the owner's signing setup.

## What was not verified

- The cloud request: the `anthropic-version` value, the structured-output field, the fallback beta
  header and the response handling follow the API documentation as read while writing this and are covered
  only by tests against fixed example responses. No request has been sent.
- The LiDAR depth path: unit and orientation of `AVDepthData` after conversion to Float32 metres,
  the mapping from the depth map to the photo's intrinsics, and portrait rotation are untested.
  A wrong unit would show as an absurd volume, so look at the first numbers.
- The Foundation Models guided generation and its availability check.
- **The MLX engine** was written against the 3.31.4 sources of the packages read from a clone, never
  built: package resolution, the Cmlx (C++/Metal) compile and every API call (`VLMModelFactory.loadContainer`,
  `ChatSession`, `UserInput.Image.ciImage`, `HubClient.downloadSnapshot`) are first checked by the CI.
  Download sizes of the two presets were not looked up (Hugging Face was not reachable from the
  session that wrote this), so the screen does not state them. Memory use of the larger model, where
  the weights land on a real phone, and the quality of either model on food photos are unknown.
- The camera session (depth delivery, preview, capture) and the permission flow.
- Anything about accuracy: no photo has been compared with a weighed meal.

## Accuracy

Volume from a single top-down view cannot see under overhangs or inside a bowl's hidden volume, and a
food's density and carbohydrate content vary a lot. Expect errors of 20 to 30 % or more, often in
one direction for a given kind of meal. The feature is an aid for the "roughly how much" question;
never dose insulin from it without checking the amounts.

## Privacy

- With only an on-device model, nothing leaves the phone. The MLX model's one network use is the
  download you start yourself (Hugging Face; no photo or setting is sent).
- The cloud fallback sends the photo (re-encoded, without metadata) and the typed hint to
  `api.anthropic.com`, only after you confirm that photo. No other data (glucose, treatments, name)
  is included.
- Nothing is stored: the photo and depth map exist in memory while the screen is open.
  Settings keys are `experimentalFoodPhotoEnabled`, `experimentalFoodPhotoLocal`,
  `experimentalFoodPhotoLocalEngine`, `experimentalFoodPhotoMLXModel`, `experimentalFoodPhotoMLXReady`,
  `experimentalFoodPhotoCloud` and `experimentalFoodPhotoModel`; the API key is the only Keychain item.

## Files

- `xDrip/Managers/Therapy/FoodPhoto/FoodPhotoVolume.swift`: depth map, plane fit, volume.
- `xDrip/Managers/Therapy/FoodPhoto/FoodPhotoComposition.swift`: answer sanitising, food matching,
  density, prompts, the pipeline policy, the cloud request/response codec, settings keys.
- `xDrip/Managers/Therapy/FoodPhoto/FoodPhotoEngines.swift`: Keychain key store, the cloud and
  on-device engines, Vision labels, image preparation.
- `xDrip/Managers/Therapy/FoodPhoto/FoodPhotoMLX.swift`: the MLX vision model engine, its download and cache handling.
- `xDrip/Managers/Therapy/FoodPhoto/FoodPhotoViews.swift`: camera, flow screen, settings screen
  (including the MLX download model).
- `xDrip/SwiftUIViews/Treatments/FoodLibrary.swift`: `FoodPickerView` takes an initial meal and a
  notice, which is how the result is reviewed.
- `xDrip Tests/FoodPhotoTests.swift` and `tools/food_photo_reference.py`: tests and the Python
  reference that produced their numbers (`python3 tools/food_photo_reference.py` prints them again).
