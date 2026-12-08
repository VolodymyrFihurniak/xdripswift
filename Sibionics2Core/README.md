# Sibionics 2 V116A core

This module vendors the complete stock V1.1.6A algorithm from ctqvva/JugglucoNG at commit `34ad7bbdcf3b53d1690347738a6a70f6a985b251`, under GPL-3.0, so the iOS app can use the same tested state machine instead of a guessed or fitted approximation. The copied algorithm has only the portability edits listed in `THIRD_PARTY_NOTICES.md`; BLE, sensitivity selection, input validation, live/replay correction state, persistence, unit conversion, and app delivery remain Swift code in xDrip.

Kotlin Multiplatform is a build bridge for the unchanged V116A core, not a move of the xDrip driver architecture. `commonMain` contains the core and minimal DTOs, `jvmTest` checks all 130 licensed fixture rows plus native state/snapshot vectors, and the iOS targets are combined into a static XCFramework.

The macOS workflow must build the framework before Xcode/Fastlane:

```sh
gradle -p Sibionics2Core assembleSibionics2CoreReleaseXCFramework
```

Gradle task: `assembleSibionics2CoreReleaseXCFramework`  
Output: `Sibionics2Core/build/XCFrameworks/release/Sibionics2Core.xcframework`

The build requires JDK 17 and an Apple host with Xcode command-line tools.

## Adaptive V2

`adaptive2/` vendors JugglucoNG's Adaptive V2 estimator (commit `426f453d89be7f418f4268aae836fbcfb29c2c26`), bridged by `SibionicsAdaptiveV2Facade`. A stock facade passes it the observation of the sample it has just processed (`processAdaptiveV2`). `jvmTest` checks determinism, exact continuation through chunked snapshots, rejection of damaged snapshots and the portable stream primitives against `java.io`. The JVM target has been built and tested on Linux with JDK 21; the iOS targets are built only in the macOS workflow.

## CareSens Air calibration engine

`drivers/caresens/` vendors JugglucoNG's open CareSens Air calibration engine (commit `8b18dc76c93afbd9bb66e80ff51eac01394a4276`), bridged by `CareSensAirFacade`: Swift opens it with the sensor's 446-byte factory block, feeds every raw record in sequence order and reads the newest output through primitive getters. The engine is a pure function of those two inputs, so the app replays its journal of raw records instead of persisting engine state. The facade also builds the factory block from the transmitter's header and continuation frames (`buildFactoryBlock`). `jvmTest` checks the engine against the JugglucoNG fixtures in `src/jvmTest/resources/caresens/`, the factory-block builder against vectors from an independent Python port (`tools/caresens_factory_reference.py`) and the golden lines the Swift bridge tests compare with (`CareSensAirSwiftWiringVectors.kt`). The JVM target has been built and tested on Linux with JDK 21 (67 tests); the iOS targets are built only in the macOS workflow.
