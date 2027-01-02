# Compatibility

The compatibility matrix records inherited device testing and platform limitations.

- **Tested live** means a maintainer ran the app on that exact phone or Mac and it worked.
- **Emulator** means the signed release APK passed the scripted smoke below on a Google APIs
  emulator of that Android version. It shows the app starts, sets up and lays out on that
  version. It says nothing about a phone maker's battery rules, Bluetooth or a real network.
- **Not tested** means nobody has reported a result yet. It does not mean unsupported.

The development [Build workflow](../.github/workflows/ci.yml) runs shared and Android checks on
Ubuntu and Swift checks and the app build on macOS 26. It runs on pull requests and pushes to
`main`. See the [local check commands](../CONTRIBUTING.md#running-the-checks).

The matrix records dated device results. CI and local build results alone leave those rows as they are.

## Matrix

| Android | API | Status | Where |
| --- | --- | --- | --- |
| 8.0 | 26 | Emulator | Pixel 6 profile, Google APIs arm64, 2026-10-27 |
| 8.1 to 9 | 27 to 28 | Not tested | |
| 10 | 29 | Emulator | Pixel 6 profile, 2026-10-27 |
| 11 | 30 | Not tested | |
| 12 | 31 | Emulator | Pixel 6 profile, 2026-10-27 |
| 12L | 32 | Not tested | |
| 13 | 33 | Emulator | Pixel 6 profile, 2026-10-27 |
| 14 | 34 | Emulator | Pixel 6 profile, 2026-10-27 |
| 15 | 35 | Emulator | Pixel 6 profile, 2026-10-27 |
| 16 | 36 | Tested live and Emulator | OnePlus 11, OxygenOS, 0.6.0-rev.1-beta.13 and earlier betas; Pixel 6 profile, 2026-10-27 |

| Mac | macOS | Status | Where |
| --- | --- | --- | --- |
| Apple silicon (M4) | 27.0.1 | Tested live | With the OnePlus 11 row above; Swift tests and app build run here too |
| Apple silicon | 13, 14, 15, 26 | See feature notes | [Extended display](screen-sharing.md) was exercised on macOS 15.8.4 with a tablet emulator. |
| Intel | any | Not tested | See [macOS versions](#macos-versions) |

Per-feature manual checklists are tracked alongside [testing-remote-input.md](testing-remote-input.md).

### The emulator smoke

Each emulator ran the signed release APK (build 0.10.0-rev.1-dev from `continoid/v010-review`) through
the same script, in `scripts/continoid/compat-smoke/`:

1. Install on a clean emulator and launch.
2. Setup: Get started quickly, Pair later, skip the permission steps, Start.
3. Home in portrait and landscape.
4. Every Settings page (Devices and permissions, Clipboard, Notifications, Calls, Files, Media
   and quick actions, Remote control, Privacy, Updates, General, About), each scrolled.
5. Settings > Privacy > Permissions in portrait and landscape; General in landscape.
6. Kill the process as the system would (`kill -9` as root) while it is on Settings > Privacy,
   then open it again.
7. Read the crash buffer and app errors from logcat, and check every screen for text that runs
   off the screen or overlaps other text.

Results on all seven versions: no crash, no ANR and no app error in logcat. After the kill the
connection service restarted on its own and the app reopened on Settings > Privacy. No text ran
off the screen. On Android 12 and 13 in landscape, the check flagged the Permissions title
over a Manage button; the screenshots show list rows scrolling under the page bar, which is how
the page is drawn, not a break.

To run it again, follow the header of `scripts/continoid/compat-smoke/run-all.sh`. It uses the emulator
lock `/tmp/android-emulator.lock` on the personal Mac.

## Android versions

The app supports Android 8.0 (API 26, `minSdk`) and up. It is built for Android 16 (API 36,
`targetSdk` and `compileSdk`). Both values are in `android/app/build.gradle.kts`.

| Android | API | What differs on this version |
| --- | --- | --- |
| 8.0 to 8.1 | 26 to 27 | Lowest supported version. |
| 9 | 28 | Diagnostics add the app standby bucket from here (see [diagnostics](diagnostics.md)). |
| 10 to 12L | 29 to 32 | Clipboard reads are restricted in the background. Screen capture access uses the older storage permission. |
| 13 to 14 | 33 to 34 | Notification permission is a runtime prompt. Android 13 adds the sensitive-clip flag that Continoid honours. "Keep Wi-Fi awake" applies to Android 13 and earlier. On Android 14, selected media access limits the manual capture action to media the app can read. Automatic screenshot sharing needs full photo access. Sideloaded apps can encounter restricted settings. |
| 15 | 35 | Android hides the text of notifications it thinks hold a code unless the phone is linked to the Mac (see below). |
| 16 | 36 | As Android 15. |

### Restricted settings (Android 13 and later)

An app installed from a file or a browser cannot turn on Notification access or Accessibility until the
person opens App info, taps More (the three dots) and chooses **Allow restricted settings**
([Android Help](https://support.google.com/android/answer/12623953)). The system dialog says "Restricted
setting. For your security, this setting is currently unavailable" (the Settings app's own strings, in
[AOSP](https://android.googlesource.com/platform/packages/apps/Settings/+/refs/heads/main/res/values/strings.xml)).
Community guides report that on some phones the More menu shows only after Android has blocked the
switch once; Google's page does not say so.

Since 0.10, setup helps with this:

- The Notification access "why" text says so on Android 13 and later.
- Android does not tell an app it was blocked, so Continoid guesses: on setup's Notification access step or
  Permissions page, when Allow opened Android's screen and Continoid is back with nothing granted, a card says
  Android may be blocking it, lists the three steps and has an **Open App info** button.
- Accessibility has no row yet. When phone control ships
  ([screen-control-decision.md](screen-control-decision.md)) it joins the same card.
- Not tested on a phone where Android really blocks the switch. The card's trigger and copy are covered by
  unit tests, and its layout by the setup screenshots.

## USB and Android CPU architectures

As of 1.0.5, the release APK contains native libraries for `arm64-v8a`, `armeabi-v7a` and `x86_64`.
USB pairing and sessions use Android Open Accessory. A data-capable USB cable and compatible Android USB interface are required, with accessory permission on the device and Mac approval where prompted. USB debugging is unnecessary. Screen-sharing handoff can retain capture for up to 15 seconds. See the [USB guide](user-guide.md#connect-over-usb).

The compatibility matrix above records earlier testing. USB compatibility varies by hardware and Android configuration, and the matrix does not establish physical-device USB coverage.

## Pairing across versions

Install the rebranded Continoid build on both devices. Its discovery and session identifiers are
specific to Continoid. For existing installations, update both devices together and pair again if
the previous pairing no longer connects.

With mismatched versions, the Mac app in 1.0.7 only requests contact pages if the phone
advertises support. It can still search older phones. Both apps must support expanded SMS
previews for the Mac to read beyond the visible notification. The phone otherwise sends the
ordinary notification fields. Older builds can still require Find device and Ping to be enabled
at both ends. Update both devices for independent incoming permissions.

## Phone makers and skins

Only the OnePlus 11 has been tried. The rest is what public sources report, checked against the
in-app checklist (Settings > General, "Keep Continoid running", from `setup/OemBattery.kt`). The
checklist appears on OnePlus, Oppo and Realme, Xiaomi, Redmi and Poco, Samsung, Vivo and iQOO, and (since
0.10) Google Pixel, which is found by the manufacturer name "Google".

| Maker | Status | What stops Continoid | In-app checklist |
| --- | --- | --- | --- |
| OnePlus (OxygenOS) | Tested live on OnePlus 11, Android 16 | Swiping from Recents can kill the app. Deep optimisation and Sleep standby optimisation (Battery, Battery optimisation, Advanced optimisation) cut the network while the phone sleeps. Firmware updates can reset the battery choice. A OnePlus 13 was reported to drop a notification listener and not rebind it. ([dontkillmyapp](https://dontkillmyapp.com/oneplus), [faceclaw #55](https://github.com/jimrandomh/faceclaw/pull/55)) | Auto launch, background activity, battery optimisation, and since 0.10 Deep and Sleep standby optimisation. Lock in Recents is not listed. |
| Samsung (One UI) | Not tested | Apps unused for about 3 days become Sleeping apps and 16 days Deep sleeping apps, with background work and notifications limited. Never sleeping apps exempts Continoid. Samsung may re-add apps to the lists after an update. ([Samsung developers](https://developer.samsung.com/mobile/app-management.html), [dontkillmyapp](https://dontkillmyapp.com/samsung)) | Unrestricted battery, Put unused apps to sleep off, Never sleeping apps, and since 0.10 removing Continoid from Sleeping and Deep sleeping apps. Auto-disable unused apps and Adaptive battery are not listed. |
| Xiaomi, Redmi, Poco (MIUI, HyperOS) | Not tested | Background work usually fails on default settings. Autostart must be on and Battery saver set to No restrictions; locking the app in Recents keeps it through Clear all. MIUI is reported to not rebind notification listeners after a kill. ([dontkillmyapp](https://dontkillmyapp.com/xiaomi), [ListenBrainz #772](https://github.com/metabrainz/listenbrainz-android/issues/772)) | Autostart, No restrictions, battery optimisation and lock in Recents. "Pause app activity if unused" is not listed. |
| Google Pixel | Not tested | Close to stock Android: Doze, Adaptive Battery and a Background restriction the user can set by accident. A rarely opened app is paused ("Pause app activity if unused") after months. ([dontkillmyapp](https://dontkillmyapp.com/google), [Android hibernation](https://developer.android.com/topic/performance/app-hibernation)) | Since 0.10: App battery usage set to Unrestricted, Adaptive Battery, and Pause app activity if unused off, for Android 14 to 16. Sources and wording are in [Pixel steps](#pixel-steps). Android's own battery optimisation step in setup still comes first. |
| Oppo and Realme (ColorOS), Vivo and iQOO | Not tested | Aggressive background limits; check battery, auto launch and notification access. | Have their own checklists. |
| Motorola, Nothing, Honor, Huawei | Not tested | Honor (MagicOS) is reported to not rebind notification listeners after an update. ([ListenBrainz #772](https://github.com/metabrainz/listenbrainz-android/issues/772)) | No checklist. |

### Pixel steps

The in-app Pixel checklist (Settings > General, "Keep Continoid running on Google Pixel") has three steps,
for the Android 14 to 16 Pixel Settings app. Each was checked on 2026-10-29 against Google's own
documentation and the Settings app's source strings. No step has been run on a Pixel yet.

| Step in the app | What the app tells the person | Checked against |
| --- | --- | --- |
| App battery usage | Settings, Apps, Continoid, App battery usage: tap Allow background usage, then choose Unrestricted. | Pixel Phone Help gives the path (Settings, Apps, See all apps, the app, App battery usage, Allow background usage) and recommends Optimized, so Unrestricted is the same page one choice over ([Keep Adaptive Battery and battery optimization on](https://support.google.com/pixelphone/answer/7015477)). The labels "Allow background usage", Unrestricted, Optimized and Restricted are the Settings app's own strings ([AOSP `strings.xml`](https://android.googlesource.com/platform/packages/apps/Settings/+/refs/heads/main/res/values/strings.xml)). Android 14 QPR1 showed three choices on one screen; from QPR2 the page has the "Allow background usage" row you tap to reach them ([9to5Google](https://9to5google.com/2024/03/15/android-14-qpr2-app-battery-usage/)). |
| Adaptive Battery | Settings, Battery, Battery Saver, Adaptive Battery. Unrestricted already keeps Continoid out of it, so it can stay on. If notifications still arrive late, turn it off. | Pixel Help puts Use Adaptive Battery under Battery, Battery Saver, Adaptive Battery (same page as above) and recommends keeping it on, and says that an app with battery optimisation turned off "can run more while you're not using it, even when Adaptive Battery is on". Android's App Standby page says apps on the Doze exemption list are exempt from the standby-bucket limits ([App Standby](https://developer.android.com/topic/performance/appstandby)). Some third-party guides give Battery, Adaptive preferences for Android 11 to 13; the app uses the Pixel Help path. |
| Pause app activity if unused | Settings, Apps, Continoid, Unused app settings: turn off Pause app activity if unused. Some versions call it Manage app if unused. | Pixel Help, "Manage unused apps on your Android device": App info, Unused apps, turn off Pause app activity if unused ([page](https://support.google.com/pixelphone/answer/13627979)). Android documents hibernation after a few months without use ([App hibernation](https://developer.android.com/topic/performance/app-hibernation)). The Settings app has both labels: "Pause app activity if unused" and the newer "Manage app if unused" ([AOSP `strings.xml`](https://android.googlesource.com/platform/packages/apps/Settings/+/refs/heads/main/res/values/strings.xml)). |

The first step opens Continoid's App info, where App battery usage is the next row. The second opens
Android's Battery Saver page. The third opens App info. If a screen cannot open, App info opens instead.
The Adaptive Battery wording is a judgement call: Google recommends leaving it on, so the step does not ask
to turn it off.

What Continoid already does: the connection service is a `connectedDevice` foreground service
(Android 15's six-hour limit applies only to `dataSync` and `mediaProcessing`,
[Android docs](https://developer.android.com/develop/background-work/services/fgs/timeout)) and
restarts itself after the process is killed, as the emulator smoke shows. The notification
listener asks to rebind when Android disconnects it. Nothing rebinds it after an app update
until Continoid is opened.

The three things to check on any phone:

1. **The connection service is stopped in the background.** Allow Continoid to run in the
   background in Settings > General, then follow the phone maker's checklist there.
2. **Notification access is off or unbound.** Settings > Notifications shows "Needs notification
   access" when it is off. If notifications stop after an update, open Continoid once, or turn its
   notification access off and on.
3. **The companion link does not complete.** Linking uses Android's own Bluetooth dialog.
   Bluetooth (and, on some phones, Location) must be on. If a phone cannot make the link, use the
   ADB command shown on the phone.

## macOS versions

The app needs macOS 13 or later (`macos/Package.swift`, `LSMinimumSystemVersion` 13.0).

| macOS | Status | Notes |
| --- | --- | --- |
| 13.0 to 13.2 | Untested | Supported by the app, but "On this Mac" for codes shows as not available (the model runtime needs 13.3). |
| 13.3 and later 13.x | Untested | |
| 14 | Untested | |
| 15 | Feature test | Extended display with a tablet emulator. |
| 26 | Automated checks | Eligible Macs support Apple Intelligence when enabled. Live device coverage remains pending. |
| 27 | Tested live (27.0.1, M4) | With the OnePlus 11 row above. |

| Mac hardware | Status | Notes |
| --- | --- | --- |
| Apple silicon (M-series) | Tested live on macOS 27 (M4) | |
| Intel | Build verified under Rosetta | The supplemental 1.0.3 Intel installer is published. Release packaging builds and verifies separate Intel and Apple silicon installers and update feeds. Physical Intel testing remains pending. |

macOS permissions that matter, and when they are asked:

- **Local network:** needed for discovery and connections.
- **Notifications:** only when Android notification display is on.
- **Bluetooth** is used for optional Bluetooth LE pairing with Android 12 or later and linking a phone for codes.
- **Accessibility:** only when remote control is on and a phone is allowed. Whether macOS keeps the
  grant after an update of an ad-hoc signed build is not tested (see
  [testing-remote-input.md](testing-remote-input.md)).
- **Automation:** Music or Spotify, only if media control is chosen.
- **Contacts:** for Mac contacts in the Calls window.
- **Screen Recording:** for sharing the Mac screen or extending it to a tablet.

## How to report a result

A report moves a row to Tested live. It also helps if something fails.

Open an issue at
[github.com/continoid/continoid/issues](https://github.com/continoid/continoid/issues).
Include:

1. **Phone:** make and model, Android version, and the skin with its build number (Android
   Settings > About phone).
2. **Mac:** model or chip, and macOS version.
3. **App versions:** Continoid on the phone (Settings > About > Version) and on the Mac
   (Settings > About). Also say which update channel you use (Settings > Updates).
4. **What you tried and what happened:** which features, and what you expected. For a success
   report, name the features you checked.
5. **A diagnostics export from each device.** See [diagnostics](diagnostics.md) for how, what is
   inside, and how to check it before sharing.

Do not paste clipboard text, notification text, codes, phone numbers or file names into an
issue.

When a report confirms a combination, a maintainer adds a row to the Tested table with the date and
the app version from the report. Reports of failure stay open as issues and are linked from the
row they affect.

See also: [user guide](user-guide.md), [diagnostics](diagnostics.md).
