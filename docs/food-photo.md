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

- **On this phone** (on by default once the feature is on). Apple's Foundation Models framework
  (iOS 26, Apple Intelligence) with guided generation. In the iOS 26 SDK that framework takes text
  only, so it does **not see the photo**: it is given the labels of Vision's image classifier, the
  measured volume and the text you typed. It is therefore good at turning "pasta, tomato, cheese"
  into amounts and weak at recognising a dish by itself; type what the meal is when it guesses
  wrong. A model that reads the picture itself (an MLX vision-language model, or image attachments
  in a later SDK) is the obvious next engine and is not included. Nothing leaves the phone.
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

## What was not verified

- The cloud request: the `anthropic-version` value, the structured-output field, the fallback beta
  header and the response handling follow the API documentation as read while writing this and are covered
  only by tests against fixed example responses. No request has been sent.
- The LiDAR depth path: unit and orientation of `AVDepthData` after conversion to Float32 metres,
  the mapping from the depth map to the photo's intrinsics, and portrait rotation are untested.
  A wrong unit would show as an absurd volume, so look at the first numbers.
- The Foundation Models guided generation and its availability check.
- The camera session (depth delivery, preview, capture) and the permission flow.
- Anything about accuracy: no photo has been compared with a weighed meal.

## Accuracy

Volume from a single top-down view cannot see under overhangs or inside a bowl's hidden volume, and a
food's density and carbohydrate content vary a lot. Expect errors of 20 to 30 % or more, often in
one direction for a given kind of meal. The feature is an aid for the "roughly how much" question;
never dose insulin from it without checking the amounts.

## Privacy

- With only the on-device model, nothing leaves the phone.
- The cloud fallback sends the photo (re-encoded, without metadata) and the typed hint to
  `api.anthropic.com`, only after you confirm that photo. No other data (glucose, treatments, name)
  is included.
- Nothing is stored: the photo and depth map exist in memory while the screen is open.
  Settings keys are `experimentalFoodPhotoEnabled`, `experimentalFoodPhotoLocal`,
  `experimentalFoodPhotoCloud` and `experimentalFoodPhotoModel`; the API key is the only Keychain item.

## Files

- `xDrip/Managers/Therapy/FoodPhoto/FoodPhotoVolume.swift`: depth map, plane fit, volume.
- `xDrip/Managers/Therapy/FoodPhoto/FoodPhotoComposition.swift`: answer sanitising, food matching,
  density, prompts, the pipeline policy, the cloud request/response codec, settings keys.
- `xDrip/Managers/Therapy/FoodPhoto/FoodPhotoEngines.swift`: Keychain key store, the cloud and
  on-device engines, Vision labels, image preparation.
- `xDrip/Managers/Therapy/FoodPhoto/FoodPhotoViews.swift`: camera, flow screen, settings screen.
- `xDrip/SwiftUIViews/Treatments/FoodLibrary.swift`: `FoodPickerView` takes an initial meal and a
  notice, which is how the result is reviewed.
- `xDrip Tests/FoodPhotoTests.swift` and `tools/food_photo_reference.py`: tests and the Python
  reference that produced their numbers (`python3 tools/food_photo_reference.py` prints them again).
