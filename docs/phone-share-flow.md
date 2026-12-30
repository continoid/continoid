# Send to device

Choose **Share > Send to device** in an Android app to send a link, text or files to a paired Mac.
The sheet names the destination and shows the outcome. The development build adds an explicit
[offline file queue](#offline-files) to the connected-device flow in 1.0.6.

## Destination and controls

The sharing device chooses among connected, trusted devices with the required feature enabled at both ends:

1. The unlocked device with input in the last two minutes, using the freshest recent-input estimate. Most recent wins; device ID breaks exact ties.
2. The device this sender last shared to successfully, if connected and eligible.
3. The only eligible connected device.
4. Otherwise, show the list.

In **Settings > Sharing > Files > When I share**, choose **Send to the device I'm using**
(default) or **Always ask**. This choice and the last successful destination stay on this phone.
Always ask preselects the suggested device without sending. Automatic sending only targets a connected Mac.

Automatic sending has a visible 1.5-second grace period with **Change** and **Cancel**. Backgrounding pauses it; returning starts a full grace period. Change cancels automatic sending and opens the list. The destination and authenticated session are fixed before dispatch. A disconnect, replacement session or permission change fails that attempt instead of choosing another device. Retry is an explicit action and may use the named device's new session. Rotation preserves the operation; process death requires a fresh choice.

Links request browser opening. Unset **Open links from other devices right away** now means on; explicit off stays off. With it off, the newest link replaces the parked one and the phone explains how to find it in Continoid's menu bar. Explicit shares keep the three-second per-sender rate limit. Browser failures, rate limits and delivery timeouts get visible results. Opened, copied and completed file sends close the sheet after 1.6 seconds. A parked link keeps its directions visible until Close.

Plain text uses the named device's Clipboard grant and normal delivery acknowledgement. `share_receive_draft1` adds `clipboard.share`, which shows a small notification with only the sender name. Older Macs receive `clipboard.update`. Text over 32 KiB asks to be sent as a file. Files use the normal transfer queue; the sheet waits for its own batch and retries only failed files.

## Offline files

In the development build, choose **Change** during the countdown if needed, select an eligible
offline Mac and tap **Send when back online**. This also works from Attach. The offline action
accepts files only. Links, clipboard text and Android folder sends need a connection.

Android copies the selection into private storage before confirming it, since the source app may
withdraw read access when its share sheet closes. The whole selection must fit within the queue
limits of 50 files and 1 GiB. If staging fails, check storage and source access before trying again.
An accepted send survives a restart and waits for the same Mac for up to 24 hours. Open **Transfers**
to check the expiry or cancel it. See [waiting and interrupted sends](file-resume.md#waiting-for-a-device).

The separate [last capture action](user-guide.md#send-the-last-screen-capture-from-android) requires
the named Mac to be connected. It checks the destination again after looking up the capture.

## Presence and privacy

The share sheet and [smart notification routing](smart-device-routing.md) use the same
`device_presence_draft1` samples. Each has its own destination rules.

**Mac Settings > Device > Notifications > Share when I'm using this device** starts on and can be turned off. Sampling runs only while a trusted, compatible protocol-2 phone subscribes. Agent devices and Mac peers cannot subscribe. The Mac reads aggregate idle time, without keys, foreground app names, screenshots or browsing history. Lock and sleep report unavailable immediately.

Samples carry active/idle/locked/unknown and whole seconds since input. Android uses its own monotonic arrival time, expires samples at 20 seconds, and adds sample age to the input age. Sequence fences reject reordered packets and survive same-session opt-out. Reconnect, disconnect and forgetting invalidate old samples. See [the contract](protocol-contract.md) and [shared vectors](../protocol/test-vectors/device-presence-v1.json).

Link activity now records the sending session's device ID and name, independently of the selected device.

## Exported share activity

Any foreground app can explicitly launch Android's exported share activity. Android does not establish that a share came from a deliberate tap in another app. The residual risk is that an app can present a share and, after the visible grace period, send arbitrary text, an HTTP(S) link or a readable external content URI to an already trusted and permitted device. A link could open an unwanted web page. No custom URL scheme is executed, no internal/file URI is accepted, and no new trust or grant is created. ACTION_SEND and SEND_MULTIPLE are the only accepted actions. The primary-user check and both devices' existing feature grants remain required. **Always ask**, Change and Cancel let the owner prevent automatic sends.

## Validation

The 11 November device wording follow-up is text only. Builds, tests, lint, Mac compilation and fixture rendering were skipped at Rahul's request. The PNGs below predate the wording changes and still show the previous copy.

Results and screenshots are recorded here after live checks. No installed Continoid app, real phone setting or real Mac pairing may be changed for this acceptance run. Test builds use their own app/bundle IDs, support folders, ports and Handoff preference domain. Release signing identities are not used.

The throwaway Mac's debug controls add `share-presence` (active/idle/locked/system), `share-links-now` (on/off) and `share-browser` (an absolute executable path). They run only with `ContinoidTestInstance`; the browser hook lets acceptance open an owned agent-browser tab without touching an everyday browser. Forced presence tests exercise the real publisher, encrypted session, phone store and routing. They do not prove transitions across three physical Macs.

### Check results, 11 November 2026

- Android: debug and unsigned minified release builds, lint, and 68 scoped unit/contract/vector/search/screenshot checks passed on the backup Mac. The personal Mac also built both variants with the Rust core.
- Mac: 23 focused tests passed on the personal Mac against the first implementation snapshot (`af72ece`). Later setup-default, search/copy and parked-sender changes need the queued current-revision Mac test run. The normal app and isolated test bundles built on the backup Mac with SDK 26.5. Its default SDK 27.2 has a missing SwiftUI macro plugin; the CLT installation also lacks XCTest, so full Mac tests remain for Continoid CI.
- Python: all 103 checks passed on contabo, including protocol coverage and generated tables.
- Live: the test-signed minified APK launched and completed setup on `continoid-api36`, under the separate `com.continoid.app.shareqa` ID.
- Blocked: the device tool twice returned `android-app-close-timeout` while stopping the emulator's existing Continoid process, including its prescribed debug retry. Device driving stopped. Link opening on the active Mac, Always ask, lock/idle fallback, offline rows, actual light/dark share captures and performance acceptance remain open. No adb/SSH UI workaround was used. Continoid CI is queued.

The PNGs below are **rendered Robolectric fixtures**, not live emulator evidence. They show the actual Compose sheet at 390 × 844 dp. Both palettes, active/preselected and offline rows, grace, failure, success and long names were inspected. No visible text or button clipping was found. Timing and performance are not certified from these images.

| Light | Dark |
| --- | --- |
| ![Rendered light chooser](screenshots/share-flow/rendered-chooser-light.png) | ![Rendered dark chooser](screenshots/share-flow/rendered-chooser-dark.png) |

[Grace](screenshots/share-flow/rendered-grace-light.png), [failure](screenshots/share-flow/rendered-failure-dark.png), [success](screenshots/share-flow/rendered-opened-light.png), [long name](screenshots/share-flow/rendered-long-name-dark.png).
