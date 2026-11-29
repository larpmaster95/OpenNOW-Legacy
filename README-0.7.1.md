# OpenNOW Legacy 0.7.1 — integrated NVST backport candidate

This is the first candidate with a connected native NVST media path, rather than a control-only probe. It is **not a verified playable release**. The Apple SDK, arm64 native dependency build, real NVIDIA RTSP server, and iOS 12 hardware were not available for local testing.

## Scope

* Retains the 0.6.2 working authentication and CloudMatch allocation logic, including the iOS 12 clock header fix. The existing WebRTC path is retained.
* Ports upstream OPTIONS/DESCRIBE/SETUP/ANNOUNCE/PLAY/TEARDOWN, with a serial worker in place of Swift concurrency. Default TLS certificate trust remains enabled. Explicit authorization denials stop the negotiation.
* Uses upstream Mjolnir UDP reception, encrypted RTP, replay protection, FEC, reassembly, RTCP and control feedback. OpenSSL EVP replaces CryptoKit for AES and HMAC.
* Uses upstream DTLS and usrsctp association, DCEP channels, native input activation and gamepad encoding. The peer certificate fingerprint must match the server's SDP.
* Connects H.264 access units to VideoToolbox, with the decoded pixel buffers forwarded to the existing video surface. Supports stereo Opus receive through libopus, the upstream jitter buffer and RemoteIO. Touch input is forwarded on the native data channel.
* Builds OpenSSL 3.5.8 and the upstream-pinned usrsctp 0.9.5.0 revision from source on the Mac runner; libopus 1.5.2 comes from the checksum-verified Xiph release archive. The build script requests ARM64 iOS 12.0 and checks the Mach-O minimum OS metadata. These are not precompiled dependencies in this ZIP. The existing WebRTC framework is included.

## Build

Use the complete ZIP rather than layering incremental patches. Back up the working 0.6.2 hotfix commit. Extract into the repository root and replace the previous files. Use the existing `iOS legacy build` workflow. The unsigned output is `OpenNOWLegacy-v0.7.1-unsigned`. The first build includes compiling three native libraries; it has a 90-minute CI timeout (not a predicted duration). Sign the output using your normal authorized signing setup.

The CI runs the regression tests and native crypto/RTSP/Opus host tests before generating the Xcode project. On Linux the corresponding local commands are `bash scripts/test.sh`, `bash scripts/test-nvst.sh`, and `bash scripts/test-opus.sh`. `swiftc -frontend -parse -swift-version 5 $(find Sources -name '*.swift')` checks syntax only, not Apple availability or linkage.

## Local validation

27 previous groups pass. The new host tests pass for an AES-GCM known-answer vector, roundtrip and rejection of tampered packets across eight SRTP profiles, an in-process OpenSSL DTLS handshake and matching SRTP exporter material, wrong certificate fingerprint rejection, a full **mocked** RTSP negotiation through PLAY and TEARDOWN, rejection of denied PLAY, and actual 5 ms Opus decoding against the host libopus. The portable media protocol source is compiled with the host tests. The native iOS UDP/SCTP/VideoToolbox/RemoteIO integration was syntax-checked but not executed on a device. Neither the dependency download/build nor Xcode linking is verified locally.

## Limitations

H.264/8-bit SDR and stereo audio only; no native microphone, HEVC, HDR, AV1, physical controller or recording support promised. The existing provider advertisement handling is unchanged and stops when genuine ad playback is required. No provider eligibility checks are overridden. Native seats using a different unsupported negotiation may fail. No actual NVIDIA NVST playback has been observed. Treat the GitHub Actions compile and device test as distinct release gates. Keep raw session data, SDP, tokens, keys and account details private; the UI reports sanitized stages/errors instead.

## References

Original OpenNOW iOS branch (user-provided archive), MIT notice in ThirdParty/NVST. Original pinned dependency build script adapted for iOS 12; Xiph libopus 1.5.2 release: https://opus-codec.org/release/stable/2024/04/12/libopus-1_5_2.html .
