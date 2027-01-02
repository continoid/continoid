# User guide

Continoid connects an Android phone or tablet and a Mac over Wi-Fi or USB. Away from home, connect through Tailscale or a configured Continoid service (see
[Connect away from home](#connect-away-from-home)). It has no account. This guide covers the common tasks. For what has
been tried on which devices, see [compatibility](compatibility.md).

> This guide covers [Continoid 1.0.7](../CHANGELOG.md#107). For older builds, see the
> [1.0.6 guide](https://github.com/continoid/continoid/blob/v1.0.6/docs/user-guide.md).

Contents: [install](#install), [pair](#pair-a-phone-and-a-mac), [USB](#connect-over-usb), [clipboard and files](#send-the-clipboard-and-files),
[offline sends](#send-when-back-online), [browser](#send-from-your-browser), [notifications](#notifications),
[Focus](#focus-and-do-not-disturb), [calls](#calls), [codes from messages](#codes-from-messages), [texts](#text-messages),
[remote control](#remote-control), [connect away from home](#connect-away-from-home), [updates](#update-channels-and-updates), [permissions](#permissions),
[reset](#reset-local-data), [uninstall](#uninstall), [troubleshooting](#troubleshooting).

## Install

Both apps are on the
[releases page](https://github.com/continoid/continoid/releases) of
`continoid/continoid`. Each release has an Android APK, Mac DMG and ZIP packages for both Apple silicon and Intel, and a
`SHA256SUMS` file.

On a Mac, you can also install using Homebrew:
`brew tap continoid/tap && brew trust --cask continoid/tap/continoid && brew install --cask continoid/tap/continoid`.
Both apps have [built-in updates](#update-channels-and-updates).

### Android

1. On the phone, open the releases page and download the file ending in `-Android.apk` from the
   newest release without a "Pre-release" label.
2. Open the file. Android asks you to allow installs from that app (your browser or Files). Allow it
   for this install.
3. Open **Continoid** and follow the welcome screen.

To check the download, compare its SHA-256 with the line for that file in `SHA256SUMS`.
Android requires every update to be signed with the same key as the installed app, so Continoid only
installs updates from its own releases.

Continoid supports Android 8.0 and later on ARM64, 32-bit ARM and x86_64 devices.

### Mac

With Homebrew:

```sh
brew tap continoid/tap
brew trust --cask continoid/tap/continoid
brew install --cask continoid/tap/continoid
```

The cask comes from [continoid/homebrew-tap](https://github.com/continoid/homebrew-tap).
It installs the newest Stable release (or prerelease if configured) and removes the download
quarantine flag from the app, because the app is ad-hoc signed without an Apple Developer ID certificate. Homebrew 7 and
later requires explicitly tapping and trusting a third-party cask; the commands above trust only
Continoid's cask. If macOS still blocks first launch, allow it in System Settings > Privacy & Security or pass `--no-quarantine`. The
app updates itself afterwards when self-updates are enabled; `brew uninstall --cask --zap
continoid` removes the app and its data.

With the DMG:

1. Download the file ending in `-macOS.dmg` for Apple silicon or `-macOS-x86_64.dmg` for Intel and open it.
2. Drag **Continoid** to Applications.
3. The first time, right-click the app and choose **Open**, or open System Settings > Privacy &
   Security and press **Open Anyway**. The app is ad-hoc signed without an Apple Developer ID certificate, so macOS
   asks once.
4. Allow **local network** access when macOS asks. Continoid needs it to find and reach your phone.

Continoid needs macOS 13 or later.

The edition installs next to the original Continoid. Both listen on the same port, so quit one
before you run the other on a Mac.

## Pair a phone and a Mac

Open Continoid on both devices. Use the same Wi-Fi, [USB](#connect-over-usb)
or [Bluetooth LE](#pair-over-bluetooth-le). Nearby devices initially appear
under generic names such as **Mac · 6a7b**. These names change every 15
minutes. After pairing, you see the saved device name.

1. On the Mac, the menu-bar panel lists nearby phones. On the phone, open **Settings > Devices > Pair a new
   device** (or tap **Add** on the home screen).
2. Choose the other device. Either side can start.
3. Both screens show a six-digit code. Press **Codes Match** (Mac) and confirm on the phone only if
   the two codes are the same. If they differ, cancel: someone else may be on the network.

After this the devices reconnect on their own. To stop trusting a device, open it and choose
**Forget** (it must be forgotten on both sides to be gone everywhere).

### Pair over Bluetooth LE

1. In **Add device** on the Mac, choose **Pair over Bluetooth LE**.
2. Within 90 seconds, tap **Add** on Android 12 or later and choose **Pair over
   Bluetooth LE**. Allow Nearby devices access and follow any system pairing prompts.
3. Compare the six-digit Continoid codes. Confirm only when they match.

Bluetooth is useful when Wi-Fi and USB are unavailable. It is slower for files
and screen sharing is disabled. Continoid prefers USB or a direct LAN connection
when available. Start Bluetooth pairing again to reconnect over Bluetooth.

### Pair by scanning a QR code

In the Mac’s menu-bar panel, open **Add device** and choose **Pair with a QR code**. Scan it with
the phone’s camera while both devices are on the same local network. The page can provide the
Android installer bundled with the Mac build. After installing or updating, return to the page and
tap **Open Continoid to pair**. Check that the six-digit code matches on both devices before
approving. If the Mac’s pairing timer expires while you install, press **Allow pairing for two
more minutes** on the Mac. You can also use the installer link to update an already paired phone.
Android checks the installed app’s signing identity and asks before installing.

If Continoid is already installed on Android, turn on **Open Continoid directly on Android** in
the Mac’s QR window before scanning. Android can open the confirmation screen directly using
the verified link. If a browser opens instead, tap **Open local pairing page**. For setup without
internet access, leave the switch off. Both methods still require the six-digit code check.


## Settings on both devices

The apps use the same six settings categories.

- **Devices:** device name, paired devices, pairing, Tailscale and connecting away from home.
- **Sharing:** clipboard, files, links and related sharing preferences.
- **Device:** notifications, codes, focus, messages, calls, battery, Find Device and Ping.
- **Control:** remote control, screen sharing and control permissions.
- **Privacy:** activity, permissions, logging and reset.
- **App:** updates, general preferences (including Launch at login), settings sync and about.

On Mac, click **Continoid** at the bottom of the Settings sidebar to open the App category.
The **Support** button just above it links to Buy Me a Coffee and the project on GitHub.

On Android, with one paired Mac, turning on a feature such as **Calls window** allows that Mac
in the same step. With multiple paired devices, choose which ones to allow. A checkmark means
the feature is allowed. An empty box with a red outline means you can tap to allow it.
The list includes paired devices even when they are offline.

**Find device and Ping** now control incoming sounds. To ring your phone from the Mac,
allow **Find device** for that Mac on the phone. You can leave it off on the Mac.
Turning it off on the phone stops a ring in progress. **Ping** plays one short sound.
On the Mac, set **Keyboard shortcut** under **Settings > Device > Ping**.
It pings the device selected in the menu bar panel.

## Send the clipboard and files

### Clipboard history and automatic screenshots

Open **Clipboard history** in the Mac’s menu-bar panel. Turn on history to search text clips from either
device. Choose **Copy** for this Mac or **Put back on both** to also restore the clip on the selected phone.
Continoid keeps history for up to seven days and skips clips marked concealed by password managers.
[Unlock to reveal](#lock-phone-content-behind-your-macs-unlock)
also protects this window. **Clear history** asks before deleting the saved clips on this Mac.

To send new screenshots automatically, turn on **Send screenshots automatically** on each device that
should send them. Both devices need **Files** enabled for the other, and Android needs full photo access.
Screenshots from a Mac appear in the Android gallery under `Pictures/Continoid` on compatible
phones. Phone screenshots arrive in the Mac’s normal receive folder.

### Send the last screen capture from Android

Screen captures have their own action. **Send copied item** sends the clipboard,
even if you just took a screenshot.

1. Connect to the intended Mac and allow **Clipboard** and **Files** for that pairing.
2. Under **Settings > Sharing > Clipboard**, turn on **Send copied item notification**.
   Check **Copy images and files** and **Show Send last screen capture**.
3. Expand the connection notification and check the Mac's name next to **Send last capture to**.
   Tap that action and allow photo or video access if asked. It sends the newest screenshot or
   screen recording Continoid can read as a file. To pick a particular capture, share it from your gallery.

If the selected Mac changes or disconnects, check the destination in the refreshed notification and try again.
You can leave **Send screenshots automatically** off.

### Clipboard

- **Mac to phone:** copy on the Mac. With "Automatic clipboard" on (default), it reaches the phone
  without a tap. The Mac shortcut for "Send clipboard" is Control-Option-C (you can change it in
  Settings).
- **Phone to Mac:** while Continoid is open it is automatic. Otherwise add the **Send copied item**
  tile to Quick Settings, or turn on **Send copied item notification** in Settings > Sharing > Clipboard
  to send from the connection notification. This option is off by default. Android does not
  let an ordinary app read the clipboard in the background (Android 10 and later); see
  [why](continoid-edition.md#automatic-clipboard-and-why-it-is-not-fully-automatic-from-the-phone).
  The connection notification is dismissible on supported Android versions. To hide it across app
  restarts, use **Settings > App > General > Connection notification** to open its Android notification settings.
  The power button on the Devices tab turns off Continoid and closes the app.
- **Images and files:** with **Copy images and files** on in Settings > Sharing > Clipboard, copied images,
  videos and files move when you paste. This works between two Continoid edition apps. With
  the original Continoid only text up to 32 KiB moves.

Anything marked sensitive (for example by a password manager) is not sent.

When clipboard notification controls are enabled and Continoid can identify the current phone clipboard,
its connection notification also offers **Open link**, **Call** or **Email**, beside **Send copied item**. These
actions open the item on this phone: Call fills the dialler for you to confirm,
and Email opens a draft. They do not send the item to a linked device.

Android limits background clipboard access. When the type is unknown, the
notification hides the actions that depend on its type. Sensitive items and short code-like
numbers get no local action. On a local-action tap, Continoid reads the clipboard
again with input focus; if it changed, the old action is refused. Clipboard text
is not shown in the notification or stored for these actions.

### Files

- **From the Mac:** drop files on the panel, or use the send bar.
- **From the phone:** tap the attach button in the send bar, or use Android's **Share** menu and
  choose Continoid.
- **Pick several files:** Shift-click the first and last file to select everything between them.
  Use ⌘-click on Mac or Ctrl-click with an Android keyboard to toggle separate files; add Shift
  to include another range. ⌘A/Ctrl+A selects loaded files, and Escape clears the selection.
  [All selection shortcuts and keyboard controls](file-selection.md).
- Several files go one after another in a queue. Each can be cancelled on its own. An interrupted
  send can be retried once the devices reconnect.
- Android saves files to `Download/Continoid`. The Mac saves them to `Downloads/Continoid` by default.
  To change the Mac destination, open **Settings > Sharing > Files**. Under
  **Folders sent to this Mac**, select **Choose Folder…** to set the destination for files and folders.
  **Ask each time** prompts for incoming folders only. Individual files still go to the saved location.
  A file never replaces an existing one.
- By default, Continoid skips hidden files such as `.gitignore` and system files such as `.DS_Store`
  and `Thumbs.db`. To include them, open **Settings > Sharing > Files**. On the Mac, use the switches
  under **Sending folders**. The phone settings also apply
  when a Mac downloads a folder from it.
- When you use **Take Photo** on your Mac, Continoid saves the photo from your device. Turn on
  **Copy to clipboard when using “Take Photo”** in **Settings > Sharing > Files** to paste it straight
  into another app. Photos you take independently on your device stay off the Mac clipboard.
- Open **Files > More options** to set copy and download quality and what happens when you drop
  files on the menu bar icon. To adjust a single transfer, use the send window or Tray.

### Send when back online

Select files, choose the offline paired device and confirm **Send when back online**.
On Android you can also start from **Share > Send to device**. Only the named device can receive the files.
Open **Transfers** to check the expiry or cancel a waiting send.

| Where you start | What to keep available |
| --- | --- |
| Mac | Leave the originals available, including any external drive. The Mac checks files and folder contents again before sending. If the selection changed, choose it again. |
| Android | Select files only. Folders need a connection. Leave room for private copies of up to 50 files totalling 1 GiB across the queue. Editing the original later does not update a queued copy. Cancel it and share the revised file. |

A waiting send survives an app restart and expires after 24 hours. Once a send has been attempted,
an interruption may require **Retry** to avoid sending the same files twice. Check the receiving device
first. [Resuming an interrupted transfer](file-resume.md) can reuse bytes already verified by the receiver.

## Send from your browser

Continoid can send the current tab from Safari or Chrome without an extension. To send pages or links
from the toolbar or right-click menu in Chrome, Edge, Firefox, Brave or Arc, use the extension.

1. In Continoid on your Mac, choose **Settings > Sharing > Links > Browser extensions > Get the extension**.
   This sets up the Mac connector and opens the installation guide.
2. Add the extension to your browser from the release's `-Chrome.zip`, `-Edge.zip` or `-Firefox.zip`
   ([steps](browser-extensions.md#install-by-hand)) until it is in the browsers' stores.
3. Click the Continoid button, choose a device and **Send**, or right-click a link. **Alt+Shift+S** sends
   the page to the device you used last.

On 1.0.6, choose **Install Mac connector** first. Update the extension separately for the new
[pending link privacy behaviour](browser-extensions.md#what-crosses-and-the-checks-at-each-step).

## Notifications

Phone notifications can appear on the Mac.

1. On the phone, open **Settings > Device** and turn on **Notification forwarding**.
2. Choose **Notification forwarding** and allow **notification access** for Continoid in Android's
   own screen.
3. On the Mac, allow notifications for Continoid when asked.
4. Under **Notification apps**, choose which apps may be shown on the Mac.

Each banner shows the source app icon and puts any actions offered by the phone app directly on
the banner. Choose **Reply** to type without leaving the banner. Dismissals sync both ways.
Continoid's notification history on the Mac is off by default.

With several Macs, [smart notification routing](smart-device-routing.md) chooses one to alert.
Compatible Macs can still show the notification quietly in Continoid. Choose a **Preferred Mac**
on the phone as a fallback when you are away from the keyboard.

### Mute device notifications for a while

On the Mac, open Settings > Device > Notifications and choose a length under **Mute device
notifications**: 1, 4, 8, 12 or 24 hours, or until you turn them back on. The phone and its apps
are not changed, and incoming calls still ring. What arrived meanwhile stays in the phone's own
shade, and in the Mac's notification history when that is on.

### Focus and Do Not Disturb

Open **Settings > Device > Do Not Disturb Sync** on both devices. Turn on the same direction
on each. You can set up either direction or both.

- **Phone follows Mac Focus** needs Android Do Not Disturb access. In **System Settings > Focus**
  on the Mac, add the Continoid filter to each Focus you want to share.
- **Mac follows phone Do Not Disturb** uses two Apple shortcuts. Create one to turn your chosen
  Focus on and one to turn it off, then select each in Continoid on the Mac.

See the [setup steps](automation.md#focus-and-do-not-disturb-sync) for the filters and shortcuts.

## Lock phone content behind your Mac's unlock

Continoid can ask for Touch ID, Apple Watch or your Mac password before it shows a phone's texts,
calls, photos, files or screen. Choose **Never**, **After the Mac wakes** or **Every time** in
Settings > Privacy > **Unlock to reveal** on the Mac.

- The choice stays on this Mac; turning it on for one Mac does not change another.
- **After the Mac wakes** asks once after a wake or the lock screen, then not again while the Mac
  stays awake and unlocked.
- **Every time** asks for each window. One action that opens two windows, such as a notification
  that opens a conversation, asks once.
- If the Mac has no password and no Touch ID, the windows open without asking.

## Calls

- **Call from the Mac:** copy a phone number and press **Call** in Continoid or Control-Option-P. In
  apps with macOS Services, select a number and choose **Services > Call with Continoid**. By
  default the phone shows a notification; tap it to review the number in the dialer.
- **Call status and answer controls on the Mac:** on the phone open **Settings > Device > Calls** and turn on
  **Call status and controls**. Android asks for Phone permissions. After that the Mac shows incoming
  and active calls with **Answer**, **Decline** or **Hang Up**, and **Mute**. To use **Speaker**,
  enable **Continoid dialer controls** in Android Accessibility from the Calls settings.
  Some banking and payment apps may stop working while either this service or **Continoid control**
  (for locking and controlling the phone from the Mac) is enabled. If that happens, revoke the
  corresponding permission in Android Accessibility settings. Call status and controls does not ask
  for contacts or call history, and Continoid never dials emergency numbers itself.
- **Calls window:** a keypad, your phone's contacts and recent calls on the Mac. Turn it on in
  the **Calls window** card under Settings > Device on Android. If several devices are paired,
  select your Mac under **Allow on these devices**. The phone
  asks for Phone, Contacts and Call history. Open the window from the Mac's menu bar panel.
  Select **Recents** to see each call separately, including repeat calls to the same number.
  Click **Recents** again to refresh call history or recheck access. On the Mac, go to
  **Settings > Device > Calls window** to choose the last 10, 20 or 50 calls and set the **Default tab**
  that appears when you open the window. Select **Mac contacts** to browse local contacts.
  **Phone contacts** lists contacts with phone numbers in pages of up to 20. Select **Load more contacts**
  for the next page. Older Android builds support contact search only. Typing a name or number searches
  all three sources. Press Return to call.
  If WhatsApp is installed on the Mac and the phone supports WhatsApp calls for the selected contact,
  press Option-Return for voice or Shift-Option-Return for video. Command-1 and Command-2 pick the SIM.
  The phone places every call, so the audio stays on the phone or its earbuds.
- **Pause media during phone calls** pauses the selected Mac player when **Quiet media during calls**
  is not handling that phone. Resume playback manually. Quiet media can pause or mute supported apps
  across devices and restore sound or playback after the last call.
- **Phone links:** on the Mac, Settings > Device > Calls > **Phone links** > **Use Continoid** sends `tel:` links
  from your browser to Continoid.

## Codes from messages

When Continoid finds a one-time code in a text or email, the Mac notification offers **Copy code**.
The preview masks the code and shows **Code copied** below the message after you copy it. Code
detection is off by default.

1. Allow [notification forwarding](#notifications) for your messaging app. On the Mac, open
   **Settings > Device > Codes from messages** and turn on **Show codes from text messages**.
   Continoid uses Apple Intelligence on eligible Macs running macOS 26 or later. If unavailable,
   it can use an optional Gemma download (253 MB, macOS 13.3 or later).
2. **On the phone (Android 15 and later):** Android hides code text from apps it does not trust. Open
   **Settings > Device > Codes from messages** and tap **Link this device to the Mac**. The
   Mac advertises over Bluetooth for a minute, Android's own dialog finds it, and you tap **Allow**
   once. Turn on Bluetooth (and, if Android finds no Mac, Location) on the phone. The Mac asks for
   Bluetooth permission the first time.
3. **With more than one Mac:** the phone shows which Mac it is linked to and lets you pick which Mac
   to link.
4. The phone shows **Code access: allowed**, **hidden by Android** or **not linked**.
   The Mac hides this row once access is allowed.

For email, enable **Also read codes in email** on both devices and allow notifications from Gmail,
Outlook, Proton Mail or Spark. Continoid reads the notification preview without opening your inbox.

When Android shortens a visible SMS, two updated apps can use matching expanded
text for code reading. The extra text stays out of banners and history. This cannot reveal text
hidden by Android. On eligible Macs a clearly labelled code can work even while Apple Intelligence
is preparing. Two different clearly labelled active codes leave the notification plain.

**Copy automatically** works with local app access off. Upgrading from the older sender filters
turns access off. Only enable [Let other apps read verification codes](local-agent-codes.md) under
**More options** if you want any process running under your Mac account to read new codes from
**all senders**, including banks, for up to ten minutes.

If linking does not work, the phone shows a one-time ADB command to run from a computer, with a Copy
button. Removing the link in Android settings may also turn off Continoid's notification access.

Copied codes stay on the Mac. Continoid marks them so cooperating clipboard managers skip them
and clears them after 60 seconds if you have not copied anything else. Codes and message text
stay out of logs and diagnostics.

## Text messages

Read and answer your phone's text messages on the Mac. It is off until you turn it on.

1. On the phone, open **Settings > Device > Text messages** and turn it on. With several paired Macs, choose which
   may use it in the Devices row. Allow SMS access
   when asked; contacts access is optional (without it you see numbers instead of names).
2. On the Mac, open **Settings > Device > Text messages** and turn it on.

With several paired phones, use **Show status for** in the Mac's Text messages settings to
check connection, SMS access, contacts and SIMs for one phone. Changing the filter only changes
the displayed status. The storage setting applies to the whole Mac.

### Drafts and retries

Switch phones or conversations and return to your draft, even while
the phone is offline. Drafts stay in memory until you quit the Mac app. Reconnecting does not
send a draft. Forwarding a message leaves the conversation's draft alone.

**Send unconfirmed** means the phone may already have sent the message. Check its messaging app
before choosing **Retry > Send again**. Sending again creates a new message and could deliver a duplicate.

### Read and manage conversations

- A text message notification on the Mac has a **Reply** field. Your reply goes through your
  messaging app when it can, or as an SMS. If replies from your messaging app do not arrive, turn
  on **Send replies as SMS** on the phone.
- **Messages** (from the menu bar panel, or by clicking a text notification) shows your
  conversations. Pick a conversation to read it and reply; use **New message** to write to a
  contact or a number. On a device with two SIMs, choose the SIM next to the send button.
- Unread conversations come first, newest first, then the rest. **Unread** shows only those;
  opening a conversation takes you to the first unread message.
- Right-click a conversation, swipe it, or use the buttons above it to mark it read or unread, pin,
  mute (no banners on the Mac), archive or delete it. Click **Select** (or Command-click) to act on
  several at once. Command-F searches every message kept on the Mac, Shift-Command-U marks read or
  unread, Command-Delete deletes.
- Right-click a message to copy its text or code, forward it, see its details, or delete it.
- These choices stay on the Mac; your phone's messaging app is not changed. Two things reach the
  phone: marking a conversation read also uses your messaging app's own **Mark as read** while its
  notification is still showing (the window says when it did), and **Block on device…** opens
  Android's Blocked numbers screen, where you add the number yourself.
- Deleting removes a conversation or message from this Mac only; it stays on your phone. A deleted
  conversation comes back when a new message arrives in it, and so does an archived one unless
  it is muted.
- Group conversations can be read on the Mac; answer them on the phone.
- Your messages go only to your own paired Macs, encrypted. Continoid never becomes your default SMS
  app. Turning Text messages off, or forgetting the phone, deletes the copy on the Mac.

## Remote control

The phone can act as a touchpad, keyboard and slides remote for a Mac. The Mac grants access,
and the feature works between Continoid edition apps.

1. **Mac:** Settings > Control > **Remote control**: turn it on, and choose the phone in its Devices row. macOS asks for
   Accessibility access when it first becomes usable.
2. **Phone:** the Mac's device page shows a **Remote control** entry after the Mac grants access.
   Settings > Control > Remote control contains pointer and volume-key preferences.
3. Start a session. While it runs, the Mac shows a pill at the top of the screen with **Stop**, and
   the menu-bar icon changes. Control-Option-Escape on the Mac also stops it.

The Mac keeps a 30-day session record (device, times and counts, never what you typed) that you can
clear in the same pane.

### Use an Android tablet as a second Mac display

On a paired tablet, open the Mac’s device page and tap **Extend display**. The Mac must allow the tablet to see its screen in Settings > Control > This Mac’s screen, and Continoid needs macOS Screen Recording access. If the Mac asks, approve the request there.

Continoid creates a temporary display that you can arrange in macOS System Settings > Displays. Drag Mac windows onto the tablet and use the Mac’s keyboard, trackpad or mouse across both displays. Use the tablet’s display controls to turn on touch control if the Mac also grants Remote control and has Accessibility access.

The tablet opens in full screen. Tap the small controls button to show the viewer controls, or stop the session from the Mac. Stop or leave the viewer to disconnect the extended display. At connection time Continoid sizes the monitor to the tablet’s orientation, up to 1920 pixels on its long side. Reconnect to use the other orientation. The Android tablet requires no additional permissions for viewing.

This feature is available on supported Macs with the virtual-display API and on Android devices with a smallest screen width of at least 600 dp.

## Connect away from home

Settings > Devices offers two ways to connect away from home. Tailscale uses your private network.
The **Connect away from home (Continoid)** switch is off by default and requires a service deployment
configured by the person who builds the apps. See [deployment](connect-anywhere-deploy.md)
for setup. If a relay is configured, it forwards encrypted traffic and observes network addresses,
timing and traffic size.

Already use Tailscale? Continoid can use that private network too. The setup helper at
Settings > Devices > Use Tailscale opens the official Tailscale app and explains how to connect both devices; it
does not add another VPN engine or Tailscale login to Continoid. See
[Connect Continoid through Tailscale](tailscale-setup.md) for setup, device discovery
and pairing. This method is independent of the Continoid service switch above.

## Update channels and updates

Continoid updates itself. On Mac, click **Continoid** at the bottom of the Settings sidebar to find **Updates**.
On Android, open **Settings > App > Updates**.

| Channel | For |
| --- | --- |
| **Stable** (default) | Tested releases. Best for most people. |
| **Beta** | New features before they reach Stable. |

Existing Nightly selections are migrated to Beta.
Switching to a steadier channel never downgrades; it waits for that channel's next newer build.
The apps check daily, and **Check now** checks at once. An update installs when you tap **Install**
(the Mac shows each step with **Install**, **Later** and **Skip**), when you use **Update all** on a
paired device, or by itself with **Update all devices automatically** (below). On Android 12 and later an update you started usually finishes without a second tap;
when Android still wants one, Continoid shows "Tap to finish updating Continoid".
On Android the download must match its published checksum and be signed with the same certificate as the
installed app. On the Mac the update must carry a valid EdDSA signature. Details are in
[the edition notes](continoid-edition.md#channels-and-feeds).

### Update all

When one of your devices has an update, **Update all** appears on the phone's home screen and in the
Mac's menu-bar panel, and in **Updates** on both. It updates every device connected to the
one you are using: on the phone, all connected Macs and the phone; on a Mac, its connected phones and
that Mac, plus any Mac it is paired with (Macs can pair with each other on the same Wi-Fi, or over your
tailnet). A Mac reached only through another device is not included; start Update all on the phone to
reach every Mac it is connected to.

1. Tap **Update all**. The preview lists each device with its version now and after, and its channel.
   Devices it skips are listed with the reason, for example not connected, or "Update this one by
   hand" for a device without this feature.
2. Confirm. Continoid updates and restarts on the other devices first. It updates on the
   device you are using after a 10-second countdown. On the Mac, choose **Later** to install
   when you quit Continoid.
3. Watch each device's progress. A device that fails shows **Retry**. "Waiting for you on OnePlus 11"
   means the phone wants a tap: open the notification on the phone.

Each device stays on its own channel and only installs its own signed update. If a device starts again
on its old version, Continoid says "Update didn't apply" and does not try that version again by itself.
To stop other devices from starting updates on one device, turn off **Let paired devices start updates
on this device** under **Updates > More options**.

### Update all devices automatically

With **Update all devices automatically** on (under **Updates**, on by default for Beta,
off for Stable), a new version reaches every connected device without a tap. Your devices check every
30 minutes on all channels, and when they start or wake up (at least 10 minutes between checks). When one finds a new
version, the other connected devices update first and it restarts last.

- It waits while you are on a call, sharing your screen, using remote control, sending or receiving
  files, downloading from Android files, or in setup or pairing, on any of your connected devices, and
  looks again every few minutes.
- The notice on the Mac names the devices that are updating. Continoid restarts
  after 60 seconds. Choose **Later** to put it off for an hour. After three Laters it waits until
  you step away (the Mac idle or locked, or the
  phone's screen off while it charges).
- A device updated this way says "Started automatically by" the device that started it, and the
  activity stream lists what happened, for example "Updated automatically to 1.0 Beta 2"
  or "Waiting: call in progress".
- **Updates** shows what it is doing now and how the last automatic update went.
- With settings sync on, turning it on or off on one device does the same on your other devices.

On a Mac you can also start it from Terminal: `"/Applications/Continoid.app/Contents/MacOS/ContinoidMac" --update-all`
checks now, updates the connected phones and then the Mac, and prints what it did.

## Permissions

Continoid asks for each optional permission only when a feature needs it.

On the phone, **Settings > Privacy > Permissions** lists every optional permission with its state
(allowed or not) and a **Manage** button that opens the right Android screen. The first time a
feature needs a permission, Continoid explains why and what stops working without it. If you decline,
only that feature stays off.

If you do not see this screen, you are running a build from before it was added; update first.

What the optional permissions are for:

| Permission | Used for |
| --- | --- |
| Notifications (Android 13+) | The connection notification, transfer progress and Send copied item |
| Notification access | Forwarding phone notifications; reading code messages |
| SMS | Text messages: your conversations on the Mac and sending replies (only if you turn it on) |
| Contacts | Names in Text messages and phone contacts in the Calls window |
| Call history | Recent calls in the Calls window |
| Phone | Call status and Answer, Decline, Hang Up (only if you turn on Call status and controls); choosing the SIM for Text messages on a dual-SIM phone |
| Photos and videos | Sending accessible screen captures, automatically sharing new screenshots or browsing permitted media |
| Camera | Taking a photo requested from the Mac |
| Do Not Disturb access | Following Mac Focus or changing quiet mode from a Mac |
| Battery optimisation | Staying connected while the phone sleeps |
| Install unknown apps | Installing Continoid's own updates |
| Nearby devices (Android 12+) | Connecting through Bluetooth LE |
| Companion link (Bluetooth dialog) | Android 15+ code access |
| Logs (ADB only) | The optional "Background clipboard (advanced)" |

On the Mac, Local Network allows discovery and connections. Notifications allows phone alerts
and Bluetooth supports nearby pairing and linking for codes. Optional features can ask for Contacts (Mac contacts
in Calls), Accessibility (remote input), Screen Recording (sharing or extending the Mac display)
and Automation (supported players or sending the current browser tab).

## Reset local data

On either device, open **Settings > Privacy** and choose **Reset Continoid on this device**.
Review the list for that device before confirming.

- **Activity and logs** clears activity and diagnostics. On the Mac this includes
  clipboard and notification history, local message copies, transfer history and interrupted file
  checkpoints. It removes their partial files from accessible receive folders. Active transfers
  keep their checkpoints.
- **Downloaded models and caches** removes cached data. On the Mac this includes the downloaded
  code model and folder transfer journals. Interrupted folders will need to start again.
- **Settings:** your preferences, back to defaults.
- **Everything, including pairings:** all of the above, and the trust records. You must pair again.

Resetting one device leaves the other device's data and completed downloads in place.

## Uninstall

1. On each device, **Forget** the other, so no stale trust record is left.
2. **Android:** uninstall Continoid from Android's app settings. If you linked the phone for codes,
   also remove the link in Android's companion-device settings.
3. **Mac:** quit Continoid, move **Continoid** from Applications to the Bin. Then, if you want
   the data gone, delete `~/Library/Application Support/com.continoid.app` (pairing keys, activity,
   diagnostics, models) and `~/Library/Caches/com.continoid.app`.

Files you received stay in `Download/Continoid` and `Downloads/Continoid`.

## Check the phone from the Mac

- **Recent photos** in the menu-bar panel shows live thumbnails. Open one, drag it into Finder,
  or right-click to save it to Downloads or Desktop. **See all photos** opens the full browser.
- **Active notifications** in the panel updates while it is open. Still-active notifications return
  to the list when the phone reconnects or a mute ends.
- The phone’s menu-bar status shows its network type and cellular signal when Android provides them.
- **Playing on the device** shows the Android player, cover art and available controls. Turn on
  **Control Android playback with Mac media keys** to use Play/Pause, Previous and Next on the Mac.
  Continoid needs notification access on Android to read the active player.
- To control playback in the other direction, turn on **Control Mac playback from Android**.
  Under **Player on this Mac**, choose an app or let **Automatic** follow what’s playing on the Mac.
- In the phone’s menu, **On the device now** asks for its current notifications once. Use
  **Refresh** for another look and the bell menu to mute an app on this Mac. Manage muted apps in
  **Settings > Notifications**. **Show Android Screen** opens the existing screen-sharing flow, which asks the
  phone for permission when required.
- Caller photos appear in contacts, recent calls, and incoming call cards when Android provides them.

These features use the existing encrypted pairing over the local network or USB.

## Connect over USB

Open Continoid on both devices and connect the Android phone or tablet to the Mac with a USB data cable.
Unlock the Android device and allow Continoid to use the USB accessory when Android asks. On a Mac that
requires approval for new USB accessories, allow the connection there as well.

- A paired device automatically prefers USB. The connection route shows **USB**.
- To pair for the first time, choose **Mac via USB** in the Android app’s pairing list and allow pairing on the Mac.
  Compare the six-digit codes on both screens in the usual way.
- When you unplug, Continoid reconnects over Wi-Fi using the same pairing. An active screen share keeps its capture
  and extended display during a brief route change (up to 15 seconds), then resumes with a fresh video key frame.
  If you were controlling the shared screen, you can start control again after the change.
- Continoid waits for an active file transfer to finish before moving a Wi-Fi session onto USB.

USB uses Android Open Accessory and macOS’s USB host APIs. USB debugging, ADB and a tethering driver are unnecessary.
A compatible Android device must expose its USB data interface to the Mac. If the device is unavailable over USB,
check that the cable carries data, unlock it and allow USB access. Wi-Fi connections continue to work independently.


## Troubleshooting

**The devices do not find each other.** Check both are on the same Wi-Fi. Some guest or office
networks block devices from seeing each other. On the Mac, check System Settings > Privacy &
Security > Local Network allows Continoid. Press **Look for devices again** (the refresh button on the phone's home screen, or in the Mac panel), or
**Retry now** on a paired device. Check the original Continoid is not running on the Mac.

**It disconnects overnight or when the phone sleeps.** Allow Continoid to stay connected: Settings >
App > General > "Stay connected while the device sleeps". Many phones add their own limit; see
[compatibility](compatibility.md#phone-makers-and-skins). On OnePlus, open App info > Battery usage and
allow background activity.

**Notification access will not turn on (Android 13 and later).** An app installed from a file or a
browser is blocked from this switch until you allow restricted settings. Setup shows the steps when it
sees this; you can also do them yourself: Settings > Apps > Continoid, tap the three dots at the top right,
tap **Allow restricted settings**, then turn on notification access again. On some phones the three
dots appear only after Android has blocked the switch once, so tap **Allow** in Continoid first.

**Phone notifications do not appear on the Mac.** Check Notification forwarding is on, Continoid has
notification access on the phone ("Needs notification access" means it does not), the app is chosen
under Notification apps, and the Mac allows Continoid notifications.

**Copying on the phone does not reach the Mac.** This is Android's limit. Open Continoid, or tap **Send
copied item**.

**No code appears for a text message.** Check forwarding for the default messaging app and
**Codes from messages** on the Mac. On Android 15 or later, link the phone if it says
**hidden by Android** or **not linked**. **Test** checks the model
directly, so it can miss the sample even if local label matching works. If offered, download
Gemma as a fallback. See [how the Mac reads codes](continoid-edition.md#on-device-code-model).

**Remote control says Accessibility is needed.** Allow Continoid in System Settings > Privacy & Security >
Accessibility. After an update you may need to switch it off and on again in that list.

**Something else is wrong.** With the phone connected, choose **Save Logs** in the Mac’s Privacy > Logging settings. The export combines the available [diagnostics](diagnostics.md) in one JSON file. Then open an issue at
[github.com/continoid/continoid/issues](https://github.com/continoid/continoid/issues).
Do not paste private content into the issue.
