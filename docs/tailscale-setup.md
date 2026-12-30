# Connect Continoid through Tailscale

Use Tailscale when your devices already share a private network, or when you want
to manage that network yourself. Continoid uses the official Tailscale app installed
on each device; it does not include another VPN engine or ask for your Tailscale
password.

Continoid's **Connect away from home (Continoid)** service is off by default. Once configured, it can
connect paired devices directly or through an encrypted Continoid relay. Tailscale
works with that switch off.
Being on the same Tailscale network does not pair devices or grant Continoid
permissions.

## Set up Tailscale once

1. Open Continoid's **Settings > Devices > Tailscale** or **Pair a new device**.
2. Choose **Get Tailscale** if it is missing, or **Open Tailscale** if installed.
   Use the official [Mac](https://tailscale.com/download/mac) or
   [Android](https://tailscale.com/download/android) app. If you already use
   Tailscale, keep that installation and account.
3. In Tailscale, sign in and connect each device to the same Tailscale network.
   Complete any device approval required by your network administrator. Android
   asks for VPN permission in its own system dialog.
4. Return to Continoid and check again. Open Continoid's pairing screen on the other
   device, or choose **Allow pairing** there.

Continoid opens Tailscale only when you choose the action. It does not sign you in,
switch accounts, change VPN settings or disconnect another VPN for you.

## Pair your devices

On the Mac, **Pair a new device** lists reachable Continoid devices on your
Tailscale network alongside nearby devices. Tailscale entries are labelled
**On your tailnet**. Choose the device and compare the code on both screens.

On Android, the official Tailscale app does not expose a peer list or signed-in
status to Continoid. The setup row therefore reports whether the app can be opened,
without treating installation or a generic VPN as proof of a Tailscale connection.
You can start pairing from the Mac, or enter the other device's Tailscale name
(MagicDNS) or address in Continoid's existing address field. Find that name or
address in Tailscale. A reachable Continoid session is checked separately.

New devices paired over a Tailscale address start restricted. After verifying
the device, choose **Trust as my device** in its Continoid settings, then choose
what to share. A Tailscale sign-in never bypasses Continoid's code comparison or
per-device permissions. Servers retain their separate grant controls.

Since 1.0.6, Android reconnects to saved tailnet addresses through the active tailnet VPN,
including over mobile data. When network access returns, Continoid retries. Keep Tailscale
connected on both devices for this route.

## If the device does not appear

- Check Tailscale is connected on both devices and both belong to the same
  Tailscale network. An installed app can still be signed out, stopped or waiting
  for device approval.
- Open Continoid on both devices and allow pairing on the receiving device. On the
  Mac, use **Look again** to refresh discovery.
- Try the other device's Tailscale address. MagicDNS names require working DNS;
  using the address avoids that dependency. Network access rules must permit
  Continoid's pairing port, TCP `42458`.
- Android normally permits one active VPN. If another VPN is active, make the
  choice in Android or Tailscale; Continoid does not change it automatically.
- If the Mac has a command-line-only Tailscale installation, finish sign-in and
  connection there using the [official CLI guide](https://tailscale.com/kb/1080/cli).
  Continoid can read its status, but there is no Tailscale app window to open.

The Continoid service switch controls Continoid's own away-from-home service.
Independent Tailscale connections and same-Wi-Fi pairing remain available. To
disconnect Tailscale itself, use Tailscale.

Technical details: [tailnet pairing and trust](mesh-and-codes.md#pairing-over-the-tailnet),
[Connect anywhere](connect-anywhere.md),
[supported Mac variants](https://tailscale.com/kb/1065/macos-variants).
