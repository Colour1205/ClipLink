<div align="center">

# ClipLink

## 🌐 [cliplink.uaena.io](https://cliplink.uaena.io)

Downloads, how to set up, and help &nbsp;·&nbsp; [中文](https://cliplink.uaena.io/zh/)

</div>

ClipLink sends what you copy (text, pictures and files) to your other devices. It works on Windows, Android and HarmonyOS, and iPhone is coming soon.

- **No account.** There is nothing to sign up for.
- **No cloud.** What you copy goes straight from one of your devices to another. There is no ClipLink server.
- **Private.** Devices must be paired first, and everything they send each other is encrypted.
- **Free and open source.**

<p align="center">
  <img src="site/assets/shot-windows.webp" width="560" alt="ClipLink on Windows">
</p>
<p align="center">
  <img src="site/assets/shot-ios.webp" height="400" alt="ClipLink on iPhone">
  &nbsp;
  <img src="site/assets/shot-android.webp" height="400" alt="ClipLink on Android">
  &nbsp;
  <img src="site/assets/shot-hmos.webp" height="400" alt="ClipLink on HarmonyOS">
</p>

## Get it

| Device | How |
| --- | --- |
| **Windows** | Download `ClipLink-Setup-<version>.exe` from [Releases](https://github.com/Colour1205/ClipLink/releases/latest) (Windows 10 or newer) |
| **Android** | Download `ClipLink-<version>.apk` from [Releases](https://github.com/Colour1205/ClipLink/releases/latest) (Android 12 or newer). Also on Google Play as an alpha test: [join here](https://play.google.com/apps/testing/io.uaena.cliplink) |
| **HarmonyOS** | Get it from [Huawei AppGallery](https://appgallery.huawei.com/app/detail?id=io.uaena.cliplink) (HarmonyOS 7 or newer) |
| **iPhone** | Coming soon |

The Windows installer is not signed yet, so Windows may say the publisher is unknown. Choose **More info**, then **Run anyway**.

## How to use it

1. **Install** ClipLink on each device. The first time the HarmonyOS app opens, it shows a short welcome, asks you to agree to the privacy policy, and asks for the permissions it needs.
2. **Pair** them. Pick the other device from the Nearby list, scan its QR code, type in its address, or turn on Auto connect with the same passcode on both.
3. **Copy** on one device. It shows up on the others. On a phone, ClipLink sends what you copied when you tap Paste, when you share it to ClipLink, or when you open ClipLink with Send clipboard on open turned on.

Your devices need to reach each other: on the same Wi-Fi, or through a VPN such as Tailscale.

## Privacy

ClipLink does not collect anything. Read the [privacy policy](https://cliplink.uaena.io/privacy.html).

## To do

1. **A switch in Settings to turn pairing on or off.**
2. **A switch in Settings to turn discoverability on or off.** When it is off, the device is hidden: it does not announce itself and does not answer other devices' announcements. Another device can still reach it, but only if it already knows its IP address. Today the app retries saved Tailscale addresses every 30 seconds. It should retry every saved address instead, not just the Tailscale ones.
3. **Sync between devices that are not on the same network**, without needing a VPN such as Tailscale.
4. **Better handling of large pictures**: send them in smaller pieces, the way files already are, so a big picture does not hold up everything else.
5. **A rule for when two devices copy at almost the same moment.** Today both copies are kept, in time order, and neither one wins.
6. **A direct connection between two devices**, with no router in between, like AirDrop, Nearby Share or Wi-Fi Direct. Today the data goes from one device through your Wi-Fi router to the other. It stays inside your network and is encrypted, but both devices have to be on the same network.
7. **Stay paired when the network changes.** Two paired devices that move together to a new place, such as from home to the office, should still be paired. They should find each other on the new network and connect again without pairing again.

## For developers

- How it works: [architecture](docs/architecture.md), [protocol](docs/protocol.md) and [security](docs/security.md)
- The apps: [`windows/`](windows/), [`mobile/android/`](mobile/android/), [`mobile/harmonyos/`](mobile/harmonyos/) and [`mobile/ios/`](mobile/ios/). Each folder has its own README. Windows, Android and iOS have build steps there. The HarmonyOS app is built and run from DevEco Studio 26 (open `mobile/harmonyos/`).
- The website is in [`site/`](site/).

To build the Windows app (needs the .NET 10 SDK):

```powershell
powershell -ExecutionPolicy Bypass -File windows\publish.ps1
```

## License

ClipLink is open source under the [Apache License 2.0](LICENSE).
