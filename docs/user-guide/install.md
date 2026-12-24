# Install and update this fork

xDrip4iOS is not in the App Store. You build it yourself, either with GitHub Actions (no Mac needed)
or with Xcode on a Mac. You need a paid [Apple Developer account](https://developer.apple.com) and an
iPhone or iPad with iOS 17 or later.

## Before you replace an existing xDrip4iOS

This fork uses the same bundle identifier as upstream xDrip4iOS (`com.<TEAMID>.xdripswift`), so a
build made with your team ID installs over your upstream build and is meant to keep its data. That
holds only if your upstream build is not a newer version than this fork (see
[`xDrip/Version.xcconfig`](../../xDrip/Version.xcconfig)).

- Make a backup first: **Settings → Data Management → Create Backup**.
- The fork's database adds records for its own sensors. Upstream xDrip4iOS does not know them, so do
  not plan on installing the upstream app back over the fork: expect it not to start. Delete the app
  first (this removes its data).

## Build with GitHub Actions

Follow [the TestFlight guide](../../fastlane/testflight.md), with these differences.

1. **Fork this repository**, not `JohanDegraeve/xdripswift`. Keep the name `xdripswift`: the build
   workflow addresses the repository by that name.
2. **Turn on Time Sensitive Notifications by hand.** "2. Add Identifiers" cannot do it, because
   Apple's API refuses that capability. After the App Groups step: Apple Developer portal →
   Certificates, Identifiers & Profiles → Identifiers → `com.<TEAMID>.xdripswift` → tick
   **Time Sensitive Notifications** → Save. Only the main app needs it. Then run
   "3. Create Certificates". If you tick it later, run "3. Create Certificates" again. Without it
   "4. Build xDrip4iOS" fails at signing.
3. **Turn off the automatic sync with upstream.** In your repository: Settings → Secrets and
   variables → Actions → Variables → add `SCHEDULED_SYNC` with the value `false`. With the sync on,
   a scheduled run merges upstream `master` into your branch. This fork changes many of the same
   files, so the merge can fail, and a merge that succeeds builds a combination nobody has tested.
   The monthly build still runs and builds your branch as it is.
4. **Expect a longer build.** It also runs the Kotlin tests, builds the `Sibionics2Core` framework
   and runs the whole test suite. A failing test stops the build before anything is uploaded.

TestFlight builds expire after 90 days. Scheduled workflows can be switched off by GitHub (a fork
starts with them off, and an inactive repository loses them), so check the Actions tab now and then,
or start "4. Build xDrip4iOS" by hand.

### Check a branch without signing

The workflow **Unsigned build and tests** compiles the app and runs the tests with no secrets and no
Apple account. It produces nothing you can install.

## Build with Xcode on a Mac

1. Install Xcode (the workflows use 27.1), JDK 17 and Gradle 9.5.0.
2. Build the Kotlin framework the project links to. Do this before the first build and again after
   anything in `Sibionics2Core` changes:

   ```sh
   gradle -p Sibionics2Core assembleSibionics2CoreReleaseXCFramework
   ```

3. Create `xDripConfigOverride.xcconfig` in the repository root (git ignores it):

   ```
   XDRIP_DEVELOPMENT_TEAM = YOURTEAMID
   ```

4. Open `xdrip.xcworkspace`, choose the `xdrip` scheme and your device, and run.

## Keep your data safe

- **Settings → Data Management → Automatic daily backup** (off by default) saves settings, readings
  and treatments, without accounts, at most once a day when you open the app. You find the files in
  the Files app, in this app's own folder, under **Automatic backups**.
- **Create Backup** and **Restore Backup** are on the same screen.
- Keys imported for an Ottai sensor are never part of a backup. Keep your own copy.
