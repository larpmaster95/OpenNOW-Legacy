# OpenNOW Legacy 0.7.0 — NVST control-plane preview

This is a partial native NVST backport, not a playable NVST release. The iOS 12 deployment target, WebRTC path, authentication and CloudMatch allocation payload are retained from 0.6.2 with its iOS 12 build hotfix. No account identity, entitlement checks or requested launch profile were changed.

## Implemented

- Native RTSP endpoint discovery and port preservation using the supplied OpenNOW iOS source. Native routes are no longer converted to WebRTC port 443.
- Native TLS connection using iOS 12 Network.framework; default certificate trust remains enabled. WebSocket GET /rtsp upgrade, accept validation and masked client frames.
- OPTIONS and DESCRIBE exchange using the upstream wire format, with bounded timeouts and cancellation, incremental receive parsing, ping/pong handling, and redacted progress reporting. It closes after validating DESCRIBE. Existing CloudMatch cleanup then attempts to release the allocated seat.
- Ported MIT-licensed SDP/ANNOUNCE structures, media handoff parser, Mjolnir RTP parser and Annex-B access-unit reassembly. These are available as building blocks but are not yet connected to a live media transport. ANNOUNCE is not sent by this preview.
- CryptoKit is not required by the ported control code: the WebSocket handshake uses CommonCrypto on Apple platforms, with a portable fixture-test implementation elsewhere.

## Not implemented yet

- SETUP, ANNOUNCE, PLAY and ongoing RTSP control lifecycle with real media sockets.
- iOS 12 builds of OpenSSL/usrsctp and their integration; DTLS/SCTP bundle, authenticated SRTP decryption, live native audio, VideoToolbox decode/render connection and native input activation.
- Device or live NVIDIA validation. Xcode cannot be run in the Linux test environment. Some Apple-specific source may still need SDK compatibility corrections.

The existing WebRTC path remains available when the provider returns a WebRTC seat. If the provider returns a native seat, this preview will attempt the control handshake and display a report, then attempt to release it. **Do not install this expecting playable NVST yet.** Only use this preview for an intentional native control test; there is no need to wait through the queue again for normal gameplay testing. The report does not include raw SDP, session IDs, passwords, ICE credentials or encryption keys.

## Build

Use the existing GitHub Actions workflow, artifact `OpenNOWLegacy-v0.7.0-unsigned`. Extract the complete source into a clean copy of the repository, retain the known-good v0.6.2 commit, and create a new workflow run. Sign with your normal authorized signing setup. The app still targets iOS 12.0 and ARM64.

## Validation

`bash scripts/test.sh` — 27 groups passed on Linux Swift 6.2.1 in Swift 5 mode (including the 23 previous groups). The four new groups cover native route preservation, WebSocket handshake/OPTIONS/DESCRIBE with synthetic fixtures, refusal/error/fragmentation handling and plaintext Mjolnir frame reassembly with loss rejection. `swiftc -frontend -parse -swift-version 5 Sources/*.swift Sources/NVST/*.swift` passed. Neither is an Apple SDK type check or a live streaming test.

## Provenance

`Sources/NVST` contains the portable modules from the user-supplied OpenNOW iOS branch, with iOS 12-oriented changes to WebSocket SHA-1, frame handling and IPv6 URI handling. `LegacyNvstControlExchange.swift`, `LegacyNvstControlProbe.swift`, and `LegacyWebSocketSHA1.swift` are new adaptation code. `ThirdParty/NVST/` contains the original license and provenance notes (the upstream manifest describes more files than the subset included here). The original upstream control negotiator is the reference for OPTIONS/DESCRIBE. No provider authorization restrictions are altered.
