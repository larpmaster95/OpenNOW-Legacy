# OpenNOW Air

iPadOS 16.4+ • arm64 • experimental iPad Air 1 build. The iOS 12 app and its history remain on [main](https://github.com/larpmaster95/OpenNOW-Legacy/tree/main). This is a community build for use with your own GeForce NOW account. Device performance, sign-in, controller behavior and gameplay still need testing on the iPad.

## First launch

1. From [Releases](https://github.com/larpmaster95/OpenNOW-Legacy/releases), pick **OpenNOW Air** and download the unsigned IPA. Use your normal signing workflow with your own Apple development identity. Include the embedded widget and WebRTC framework. If you assign a new bundle ID, the widget ID must remain prefixed by the app ID.
2. Sign in and open **Store → Air Deck** or **Settings → Stream → Stream Quality**. Changes apply to new streams. A game-specific override can take priority.
3. Try Air 4:3 first. If the game letterboxes or the server rejects this size, switch to Widescreen. If decoding stutters or Wi-Fi struggles, try Low data. Actual delivery depends on the game, provider, plan and network.

| Profile | Video | Target | Cap | Video at cap |
| --- | --- | --- | --- | --- |
| Air 4:3 | 1024 × 768 | 60 fps | 10 Mbps | 4.5 GB/h |
| Widescreen | 1280 × 720 | 60 fps | 12 Mbps | 5.4 GB/h |
| Low data | 1024 × 768 | 30 fps | 5 Mbps | 2.25 GB/h |

These choices request H.264, 8-bit SDR, no stretching, no sharpening and no upscaling. Audio and network overhead are extra. First launch sets the console layout, linear mouse input, displayed FPS and packet loss. Air Deck also offers an optional post-session report and an undo button after switching profiles.

## PC keyboard and mouse

Use a trusted local network. Your PC runs a single local file with no installer or external scripts. The iPad streams the game. The PC sends game controls only.

1. Download **AirLink.html** from the same release. Save it to disk and open it in desktop Chrome or Edge. Keep the tab visible.
2. For touch-first games, turn on **Air Deck → Desktop input** before launching. This disables native game touch until you switch it off. Finger mouse still works.
3. In a stream, open **Stream Controls → PC Link → Start PC Link**. Enter the iPad Wi-Fi address and temporary code on your PC. Allow local network access if asked.
4. When paired, close both iPad menus, then click **Capture input** on the PC. The cursor locks and the iPad receives relative motion. Tune sensitivity in the stream mouse settings.
5. Press **Esc** to release capture, **F8** to send Escape. The browser or operating system can reserve shortcuts. A–Z use physical key positions, so choose the matching keyboard layout in OpenNOW. Function keys, modifiers, arrows, five mouse buttons and vertical scrolling are supported. Use the in-app keyboard for text entry.
6. Click **Disconnect** or end the stream to stop. After switching apps, a timeout or an incorrect code, start PC Link again. No pairing code is stored.

If pairing fails, confirm both devices are on the same home LAN, the iPad is on Wi-Fi and the network permits client-to-client connections. Use a private IPv4 address (10.x, 172.16–31.x or 192.168.x). Do not forward TCP port 49716. Input is suspended while iPad controls are open. For local access errors check iPad Settings → Privacy & Security → Local Network. Prefer a wired PC and nearby Wi-Fi access point.

## Controller

Pair a compatible controller in iPad Settings → Bluetooth. Enable passthrough and expand **Test controller** in Air Deck to see both sticks, both triggers, face buttons and bumpers. In game, use **Stream Controls → Controller** for upstream mapping and rumble options. Support varies by controller and game.

## Source and builds

This branch applies a small overlay to [OpenCloudGaming/OpenNOW iOS build 190](https://github.com/OpenCloudGaming/OpenNOW/tree/ad8b82b35736318962ebe481e5e10cca8ddb202b/ios). The upload and the pinned Git revision match. The existing authentication, game catalog, WebRTC/NVST, touch and controller paths remain upstream. The widget uses its existing compact layout without an iOS 27-only API. The new bundle ID keeps Air separate from Legacy.

On macOS with Xcode 26.3 or 26.6 and the iOS platform installed, start in a clean checkout of this branch and run once per fresh upstream checkout.

```sh
git clone --no-checkout https://github.com/OpenCloudGaming/OpenNOW.git upstream
git -C upstream checkout ad8b82b35736318962ebe481e5e10cca8ddb202b -- ios
bash build.sh
```

The app project with the applied Swift sources is in upstream/ios/OpenNOWiOS. The build verifies the vendored native libraries, arm64 slices, minimum OS and ZIP integrity. Release checksums are in SHA256SUMS.txt. Windows users can compare the IPA digest with Get-FileHash. No signing credentials are required for CI.

PC Link uses a fresh random pairing code, a server challenge with HMAC-SHA256 proof, and sequential AES-GCM input records over a local WebSocket. Only a single PC can pair during play. The receiver ignores input outside active gameplay, releases held keys on focus loss or timeout, and stops on backgrounding. Network addresses and packet timing are visible on the LAN. Use only your own trusted devices.
