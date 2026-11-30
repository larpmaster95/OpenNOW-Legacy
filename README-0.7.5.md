# OpenNOW Legacy 0.7.5 — keyboard and login input

Based on the user-confirmed working 0.7.4 video and gamepad release. No changes to authentication, allocation, media transport, video decoding or audio decoding.

During a stream, use **Controls** to hide the touch gamepad, then tap the remote video to left-click a field (native NVST only). Tap **Keyboard** to open the iOS keyboard; the accessory bar provides Esc, Tab, Enter and Hide. Printable US ASCII uses actual key transitions including Shift, not just Unicode injection. Other printable characters use the upstream Unicode packet path. WebRTC keyboard framing is also supported; WebRTC tap-to-click is not included. The keyboard is enabled when the negotiated input path is ready. Input is sent directly to the current remote session; no local text buffer, clipboard use or entered-text logs are introduced. The custom secure-input traits suppress autocorrection and suggestions where supported by UIKit. Do not share passwords in diagnostic reports.

Host tests: scripts/test.sh, scripts/test-nvst.sh (including ASCII and packet framing), scripts/test-opus.sh, and Swift parsing all passed on Linux. Xcode build, keyboard appearance, remote input and tap positioning on iOS 12 remain unverified. The Genshin launch issue needs its exact error; no speculative game-specific allocation changes are included.
