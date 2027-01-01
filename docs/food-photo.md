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
4. **Review.** The result opens on the same Meal screen as the Food library, with the photo, what was measured and
   **Take again** at the top and a warning that stays. A tap on a name changes a food that was recognised wrongly. Carbs (and
   protein and fat when logged) reach the treatment only after you tap **To the entry**, so every amount can be changed. A photo
   taken from the Meal screen adds its foods to that meal.

## The two models

Both sit behind the `FoodPhotoEngine` protocol in `FoodPhotoEngines.swift`, so another engine can be
added without touching the rest. A failed engine is named in the problem list ("Apple Intelligence: ...",
"OpenAI: ..."), so it is clear which one gave up.

- **On this phone** (on by default once the feature is on). Two engines can sit here, chosen by the
  **Model on this phone** picker (`experimentalFoodPhotoLocalEngine`); nothing leaves the phone with either.
  - **Apple Intelligence** (default): Apple's Foundation Models framework (iOS 26) with guided
    generation. In the iOS 26 SDK that framework takes text only, so it does **not see the photo**: it is
    given the labels of Vision's image classifier, the measured volume and the text you typed. It is good
    at turning "pasta, tomato, cheese" into amounts and weak at recognising a dish by itself; type what
    the meal is when it guesses wrong. The prompt is in English, which the framework accepts on any phone that has
    Apple Intelligence, so the language of the app is **not** checked before asking (Apple's `supportsLocale` is for
    apps that prompt in the person's language); words you typed in another language may still be refused by the system
    (`unsupportedLanguageOrLocale`), which is named as a language problem. The settings status says why Apple's model
    is unavailable (phone not eligible, switched off, **not ready**). "Not ready" is the one the system explains
    least: the model is fetched by iOS only when Apple Intelligence is on, with Wi-Fi, power and free space, and
    Apple's languages (16 as of iOS 26.1) do not include Ukrainian; developer reports say a phone set to an unsupported
    language can stay "not ready" for good. So the message names the phone's language when `supportsLocale` is false
    and points to Settings > Apple Intelligence & Siri, the card has **Check again** (also read again when the app comes
    back to the front) and **Use the vision model instead**, and when Apple cannot answer while the chosen vision
    model is on the phone, that model is used (`FoodPhotoLocalModel.effectiveEngine`, the status says so). When Apple says
    "available" but its request is then refused, the downloaded vision model is the second local engine of the list
    (`FoodPhotoLocalModel.localChoices`) and answers instead, without a cloud question. A photo
    with no label and no typed words is refused with a hint to type the meal (`appleNeedsWords`). The system's own
    error text is shown, with its kind.
  - **Vision model** (`FoodPhotoMLX.swift`): an open vision-language model that **does see the photo**,
    run by Apple's MLX on the phone's GPU. Settings lists eleven models as cards, smallest first, with the download size
    (read from the Hub on 2026-12-06) and the memory each needs; one is recommended
    (`mlx-community/Qwen3.5-2B-MLX-4bit`, about 1.7 GB of weights) and any other MLX vision model id can be
    typed. The catalogue after the owner's test of build 36 (Qwen2-VL 2B answered at random): Qwen3.5 0.8B / 2B /
    4B (3-bit and 4-bit), Qwen3-VL 2B / 4B, LFM2.5-VL 1.6B, Ministral 3 3B, Gemma 3 4B, SmolVLM2 500M and the old
    Qwen2-VL 2B. Each is a conversion made with mlx-vlm that carries the vision tower's weights (checked in the
    repository's `model.safetensors.index.json`; a text-only conversion such as `mlx-community/Qwen3.5-9B-4bit` crashes
    mlx-swift-lm's VLM loader) for an architecture mlx-swift-lm registers (`qwen3_5`, `qwen3_vl`, `lfm2_vl`,
    `mistral3`, `gemma3`, `smolvlm`, `qwen2_vl`). Gemma 4 E2B is registered too but needs 3.5 GB of weights, more
    than Gemma 3 4B, so it is not listed; there is no lighter Gemma with a vision tower. The models of about 2.5 GB and
    more are listed but refused on a phone that cannot hold them.
    - **Download** (`FoodPhotoModelDownloader`): the Hub's listing (`/api/models/<id>?blobs=true`) becomes a plan
      (`FoodPhotoModelListing.plan`: `*.safetensors`, `*.json`, `*.jinja`; needs `config.json` and weights), the free
      space is checked, and every file is fetched by a **background `URLSession`**, so the download goes on with the
      screen locked, after a lost connection (6 retries, resuming where the connection broke) and after the app was
      closed (`handleEventsForBackgroundURLSession`). Wi-Fi only unless **Download over mobile data too** is on.
      The screen is kept awake while the download screen is open. **Stop** keeps the files that came in; **Download**
      continues from there.
    - **Where the files live**: Application Support/`FoodPhotoModels/<owner>--<name>` (not backed up, not emptied by
      iOS the way Library/Caches is). Models downloaded by the first version (Library/Caches/huggingface) are not
      reused: download again; iOS clears the old copy when it needs the space.
    - **Memory guard** (`FoodPhotoMemory`): before loading, `os_proc_available_memory()` is compared with the weights
      plus a third of them (at least 512 MB). A model that would not fit is refused with a message naming both numbers
      instead of being loaded, because iOS ends an app that goes over its limit without a word. MLX's buffer cache is
      limited to 32 MB and cleared after each photo. The GPU refuses work in the background, so analysing needs the app
      on screen (the screen is kept awake while a photo is analysed).
    - **Prompt**: the small models cannot fill a form with numbers, so they are asked for lines `food name | percent`
      and the nutrition comes from the food library. A small model's own names rarely match the library (the build 36
      test: "model named no food that could be used"), so the instructions are written in the user's turn after the photo
      (`FoodPhotoPrompt.listUser`; the system turn only gives the role) and end with the **food list**: the person's own
      foods and the English names of the 232 staples (`FoodPhotoPrompt.vocabulary`, about 900 tokens), to be copied letter
      for letter; a name from the list is always found again (`FoodPhotoMealBuilder.match`, tested for every staple).
      The session is told `enable_thinking: false`, samples at temperature 0.2 / top-p 0.8 and fits the photo into 672 px
      (the package default is 512); a `<think>` block left in an answer is cut out (`FoodPhotoLocalAnswerReader.withoutThinking`).
      The pipeline's problem line now says what the model did name, and the trace file (category `FoodPhoto`) holds each
      engine's answer, never the photo. `FoodPhotoPlainListCodec` also reads
      what such a model writes instead (`- Rice: 50%`, `1. rice (about 50 %)`, `50% rice`, a bare name per line) and skips
      prose and headings. Large models and typed ids of the JSON kind are asked for the cloud JSON; either answer is read
      by `FoodPhotoLocalAnswerReader`. Stop tokens the model's configuration lacks (`<|im_end|>`, `<end_of_turn>`) are
      named by the catalogue.
- **Cloud** (off by default, optional fallback). Used only when the on-device model cannot answer.
  It sends the photo itself to the service you pick, with **your own API key**:
  **Anthropic** (Messages API), **OpenAI** (Responses API, structured output, repeated once without the schema if the
  model rejects it), **OpenRouter** and **Google Gemini** (their OpenAI-compatible chat-completions endpoints) or **another
  OpenAI-compatible service** at an https address you type (up to `/v1`; the address must start with https, carry no
  login, query or fragment). Details:
  - The key is typed into the settings screen and kept in the Keychain of this phone, one item per service
    (`WhenUnlockedThisDeviceOnly`; it is never written to UserDefaults, so the app's own backups do not carry it).
    Anthropic keeps the item of the first version.
  - **Every photo is confirmed on a prompt** before it is sent, and the prompt names the service (or the host of your
    own address). Allowing the feature once does not allow any later photo.
  - The picture is drawn again before sending (at most 1568 px on the long edge, JPEG), so location
    and date metadata are not included. What you typed in the hint field is sent with it.
  - Each service has its own model name. The defaults and suggestions (`FoodPhotoProvider.defaultModel`,
    `suggestedModels`) are the names found on the services' pages in December 2026 and services rename models often, so
    the **Choose from the list of models** row opens a searchable list that is read from the service **each time it
    opens** (the last list stays on screen until the new one arrives; the arrow in the corner reloads it). OpenRouter's
    list is public, so it needs no key; the others use the saved key. For OpenRouter the list is complete (no cap),
    **free models first** (prompt and answer priced at zero, or an id ending in `:free`), then the paid ones, each group
    by id, with a badge; models whose input kinds do not include images are hidden unless you switch them on. OpenAI keeps
    the chat models and Gemini the `gemini` ones. The field accepts any name.
  - For Anthropic's default model the request also asks the service for its server-side fallback; if the service
    rejects that parameter the request is repeated once without it.
  - Usage is billed to your account at the service.
  - **ChatGPT plan** (instead of a key; needs a **ChatGPT Plus or Pro subscription**, a free account does not work):
    pick the service "ChatGPT plan (Plus or Pro)" and **Continue with ChatGPT**. This is OpenAI's documented "ChatGPT plan usage"
    route for open-source and locally run apps (`developers.openai.com/siwc`, token sharing): OAuth authorization code with
    PKCE and dynamic client registration (`dynamic_agent_client`, the app name as `agent_name_hint`, a persisted
    `urn:uuid:` host id), a redirect to `http://127.0.0.1:<port>/auth/callback`, then plain Responses API requests
    (`store: false`, `stream: true`, the photo as an `input_image` data URL, no temperature or token limit) with the access
    token as the bearer. The page is shown in a Safari sheet over the app, and a listener inside the app (127.0.0.1 only, port
    1455 or a free one) receives the redirect, so the app has to stay on screen while you sign in. Details:
    - The sign-in (client id, access token that lasts an hour, rotating refresh token that lasts 30 days, ID token, scopes) is one
      JSON item in the Keychain (`chatgpt-session`, `WhenUnlockedThisDeviceOnly`), not part of backups; the host id and the issued
      client id (not secrets) are UserDefaults keys that backups skip as well. The access token is refreshed two minutes
      before it ends, refreshes are serialised (`ChatGPTAccount` is an actor with one in-flight refresh), a 401 from the service
      forces one refresh and one retry, and only an unusable refresh token (`invalid_grant`, `refresh_token_reused`, …) ends the
      sign-in; a network error or a 5xx keeps it.
    - The ID token is checked as OpenAI documents: RS256 signature against the published keys, issuer, audience (the issued client),
      expiry and the nonce of that attempt; the granted scopes must contain `chatgpt.tokens.use.direct`, otherwise the plan is not
      used. If the key list cannot be read or has no key of that name the token is accepted on the strength of TLS (OpenID
      Connect Core 3.1.3.7: it came straight from the token endpoint); a signature that fails against its key is refused.
    - Sign out forgets the tokens first (so nothing that starts later can find them), then revokes the refresh token
      (`/api/accounts/oauth/revoke`, up to three tries on a network error or 5xx); when OpenAI does not confirm it the screen says
      to disconnect the app in ChatGPT's settings. A refresh that was already on the wire is dropped when its answer comes back
      (`ChatGPTAccount.generation`, bumped by every sign-in and sign-out; found by Codex in the review of the PR): it neither puts
      the session back nor clears a newer one, and the refresh token it brought is revoked.
    - **One client per account.** OpenAI binds an issued client id to the user and workspace that authorised it, so the app keeps
      the client with the verified identity (`ChatGPTSavedAccount`: ID token `sub`, email, client id; UserDefaults
      `foodPhotoChatGPTAccounts`, newest first, at most five, not in backups). After a sign-out the card offers "Sign in as <email>"
      (reuses that client, so no new app appears in ChatGPT's list; the identity in the ID token must be the saved one, otherwise
      the tokens are revoked and the sign-in refused) and "Use a different ChatGPT account" (registers a new client with
      `dynamic_agent_client`). A client OpenAI no longer knows is forgotten.
    - The model list is read from `GET /v1/models` with the account's token (`visibility` "list", server order); the default
      `gpt-6.2-sol` is the name in OpenAI's own examples, so pick another from the list if the account does not offer it.
    - Failures are named from OpenAI's documented codes (`subscription_sharing_usage_limit_exceeded` → "usage limit reached", with the
      usage page `chatgpt.com/settings/usage`; `…_user_not_eligible` → Plus or Pro needed; `…_unsupported_capability`; 401 → sign in
      again; 503 → try later). The screen shows "Using ChatGPT plan" with a "Manage usage" link and, the first time only, "You're
      using your ChatGPT plan" (OpenAI's wording).
    - **Claude and Google are not offered this way.** Anthropic's consumer terms and Google's Gemini CLI / Antigravity terms do not
      allow their subscriptions to be used through another app's sign-in; those services stay on your own API key.

If neither engine is usable the screen says what to turn on and why the on-device model is unavailable.

## What the camera shows

On a phone with a depth sensor the preview carries a live **depth outline**: the silhouettes of the objects, not a
wash over the whole picture (which looked as if it floated). Of two neighbouring depth pixels whose distances differ
by more than 4 % of the nearer one, the nearer is an edge, so the line runs along the object's own side of its edge;
a lone edge pixel is dropped as noise, and each line is drawn two pixels wide. The outline is coloured by distance (red
20 cm, through green and cyan, to blue 80 cm, `FoodDepthVisual.edges` / `pixels`), turned a quarter turn to the portrait
screen, with a badge naming the sensor (LiDAR or the dual camera), the distance at the middle of the view (median of a
9 x 9 block) and advice: *Move the phone closer / back* until it is 30 to 55 cm, when the ring turns green. While the photo
is analysed the screen shows the photo with the outline and a sweeping light (still when Reduce Motion is on). A phone
without a depth camera shows neither and says that the amount will not be measured. The overlay is drawn from the same
`AVCaptureDepthDataOutput` frames the volume uses, at about 8 frames a second.

### How the MLX packages are linked (and why it looks unusual)

The app links four Swift packages (`xdrip.xcodeproj`, "Package Dependencies"): `mlx-swift-lm`
(`upToNextMinor 3.32.3`: products `MLXVLM`, `MLXLMCommon`), `mlx-swift` (`exact 0.32.3`: `MLX`),
`swift-huggingface` (`upToNextMajor 0.9.0`: `HuggingFace`) and `swift-transformers`
(`upToNextMajor 1.3.0`: `Tokenizers`). No `Package.resolved` is committed; CI resolves the pins.

- **iOS 17.0 is the new minimum** of the app and its tests (mlx-swift-lm needs iOS 17). The widget
  extension stays on 16.2 and the notification extension on 17.4. iPhone 8 and X can no longer install the app.
- **The pins follow the CI's Xcode (27.1).** `mlx-swift` 0.32.3 is the first release that builds with the
  iOS 27 SDK without crashing at launch on iOS older than 26.4, and `mlx-swift-lm` 3.32.3 requires it.
  Both need a Swift toolchain that reads swift-tools-version 6.3, so the build no longer works with Xcode 26.
- **The package macros are not used.** mlx-swift-lm's `#hubDownloader()` and
  `#huggingFaceTokenizerLoader()` pull in swift-syntax and need macro trust on CI. `FoodPhotoMLX.swift`
  contains the tokenizer bridge by hand (`FoodPhotoTokenizerLoader`) and loads the model **from a folder**
  (`ModelConfiguration(directory:extraEOSTokens:)`) through `VLMModelFactory.shared.loadContainer`, with a
  downloader that refuses to download anything (`FoodPhotoNoDownloader`): the files are fetched by
  `FoodPhotoModelDownloader`, so no registry lookup by class name (which the linker could strip) is involved.
  The `HuggingFace` package product (`swift-huggingface`) is therefore no longer imported by any file; it is still
  linked (removing it needs hand edits to `project.pbxproj`) and does no harm.
- The whole file sits behind `#if canImport(MLXVLM) && ...`, so a build without the packages still
  compiles and the picker says the model is not built in (`FoodPhotoMLXSupport.isLinked`).
- **No increased-memory-limit entitlement was added**: it would need the fastlane `identifiers`
  capability list and the provisioning profiles regenerated, which is the owner's signing setup.

## What was not verified

- The cloud requests: the `anthropic-version` value, the structured-output field, the fallback beta
  header, the OpenAI Responses request (`input_text` / `input_image`, `text.format`, `store: false`), the
  chat-completions request and the response handling follow the API documentation as read while writing this and are
  covered only by tests against fixed example responses. No request has been sent to any service, and the model names
  are suggestions (the model list reads the real ones).
- The LiDAR depth path: unit and orientation of `AVDepthData` after conversion to Float32 metres,
  the mapping from the depth map to the photo's intrinsics, and portrait rotation are untested.
  A wrong unit would show as an absurd volume, so look at the first numbers. The live outline is the quickest check:
  a flat table should show no lines, a cup or a plate should be outlined, and the distance badge should match a ruler.
  The outline's quarter turn (`FoodDepthVisual.pixels`), the 4 % edge step and the two-pixel line width are unverified
  on a device (the owner's build 34 showed the full-frame colour wash this replaces).
- The Foundation Models guided generation and its availability check. On the owner's phone (build 34, language
  Ukrainian) Apple's status stayed "model not ready"; the likely cause is the unsupported language (see above), but
  that is a guess from developer reports, not something verified on the phone.
- **The MLX engine** was written against the 3.31.4 sources of the packages read from a clone (the pins are now 3.32.3 and 0.32.3), never
  built or run: package resolution, the Cmlx (C++/Metal) compile and every API call (`VLMModelFactory.loadContainer`,
  `ChatSession`, `UserInput.Image.ciImage`) are first checked by the CI. The memory rule (weights plus a third) is
  a guess calibrated on nothing; the quality of any model on food photos is unknown. The background download
  (`URLSessionConfiguration.background`, resume data, `handleEventsForBackgroundURLSession`) was never run.
- **Sign in with ChatGPT** was written against OpenAI's pages and never run: not the registration, not the redirect, not a
  request. OpenAI describes the loopback redirect for desktop and server tools; nothing says that an iPhone app may use it, that
  the listener binds and is reachable from the Safari sheet on a real phone, that Safari loads an http page on 127.0.0.1 inside
  `SFSafariViewController`, or that a model accepts a photo on this route (images are allowed "when the selected model accepts
  them"). The unit tests cover the arithmetic (PKCE vector of RFC 7636, the percent-encoded address, an RS256 token made with a
  throw-away key, the stream and error parsing, refresh and sign-out against a stub), and the loopback listener is reached on
  127.0.0.1 in the tests, but nothing was exchanged with OpenAI.
- The camera session (depth delivery, preview, capture) and the permission flow.
- The "Service" menu flicker fix (redraw isolation of `FoodPhotoCloudSettingsSections`, no redundant `@Published` writes in
  `FoodPhotoMLXDownloadModel`): found by reading the code (the download poll rewrote its status every second), never seen on a phone.
  If the menu still flickers, look for another state that the screen changes once a second.
- Anything about accuracy: no photo has been compared with a weighed meal.

## Accuracy

Volume from a single top-down view cannot see under overhangs or inside a bowl's hidden volume, and a
food's density and carbohydrate content vary a lot. Expect errors of 20 to 30 % or more, often in
one direction for a given kind of meal. The feature is an aid for the "roughly how much" question;
never dose insulin from it without checking the amounts.

## Privacy

- With only an on-device model, nothing leaves the phone. The vision model's one network use is the
  download you start yourself (Hugging Face; no photo or setting is sent).
- The cloud fallback sends the photo (re-encoded, without metadata) and the typed hint to the service you chose
  (`api.anthropic.com`, `api.openai.com`, `openrouter.ai`, `generativelanguage.googleapis.com` or your own https host),
  only after you confirm that photo. No other data (glucose, treatments, name) is included. The model list sends only
  the key, to the same service.
- Nothing is stored: the photo and depth map exist in memory while the screen is open.
  Settings keys are `experimentalFoodPhotoEnabled`, `experimentalFoodPhotoLocal`,
  `experimentalFoodPhotoLocalEngine`, `experimentalFoodPhotoMLXModel`, `experimentalFoodPhotoMLXCellular`,
  `experimentalFoodPhotoCloud`, `experimentalFoodPhotoProvider`, `experimentalFoodPhotoCustomBase`,
  `experimentalFoodPhotoModel` (Anthropic) and `experimentalFoodPhotoModel.<provider>`; the API keys and the ChatGPT
  sign-in are the only Keychain items (`api-key.<provider>`, Anthropic's `anthropic-api-key`, `chatgpt-session`). Signing in
  with ChatGPT sends the browser to `auth.openai.com` and the app talks to `auth.openai.com` (token, revocation, keys) and
  `api.openai.com` (model list, photo) with that token; nothing about glucose or treatments is sent.

## Files

- `xDrip/Managers/Therapy/FoodPhoto/FoodPhotoVolume.swift`: depth map, plane fit, volume, and `FoodDepthVisual` (colours, quarter turn, distance advice of the live overlay).
- `xDrip/Managers/Therapy/FoodPhoto/FoodPhotoComposition.swift`: answer sanitising, food matching,
  density, prompts, the pipeline policy, the Anthropic codec, the providers (`FoodPhotoProvider`, `FoodPhotoEndpoint`,
  `FoodPhotoOpenAICodec`, `FoodPhotoCloudModelList`), `FoodPhotoPlainListCodec`, settings keys.
- `xDrip/Managers/Therapy/FoodPhoto/FoodPhotoEngines.swift`: Keychain key store, the cloud and
  on-device engines, Vision labels, image preparation.
- `xDrip/Managers/Therapy/FoodPhoto/FoodPhotoChatGPT.swift`: Sign in with ChatGPT: PKCE and the authorize address, the loopback
  listener, the Safari sheet, the token exchange, the ID token checks (JWT, RS256 through Security, JWKS), the session and the
  `ChatGPTAccount` actor (refresh, sign-out), the streamed request and its reader, the error codes, and the settings card.
- `xDrip/Managers/Therapy/FoodPhoto/FoodPhotoMLX.swift`: the model catalogue, the memory guard, the Hub listing and file store, the background downloader and the MLX engine.
- `xDrip/Managers/Therapy/FoodPhoto/FoodPhotoViews.swift`: camera with the depth overlay, flow screen with the scan view,
  settings screen (model cards, download, providers) and the button style used there. The cloud rows (`FoodPhotoCloudSettingsSections`)
  are a view of their own with their own state and no input, and the download model publishes a status only when it changed: the
  screen used to be redrawn once a second by the download poll, and an open "Service" menu flickered with every redraw.
- `xDrip/SwiftUIViews/Treatments/FoodLibrary.swift`: `FoodPickerView` takes an initial meal and a
  `PhotoSource` (photo, measured or not, notes, retake), which is how the result is reviewed.
- `xDrip Tests/FoodPhotoChatGPTTests.swift` with `tools/food_photo_chatgpt_reference.py` (PKCE vector, authorize addresses, the RS256
  token, modulus and DER of the throw-away key; `--generate` makes new ones).
- `xDrip Tests/FoodPhotoTests.swift` and the Python references that produced the numbers of its tests:
  `tools/food_photo_reference.py` (volume, matching, grams) and `tools/food_photo_models_reference.py` (memory rule, download
  plan, plain-list answers, depth colours, quarter turn, distance at the middle); run them to print the values again.
- `AppDelegate.swift` reconnects a running download at launch and hands the system's background events to the downloader.
