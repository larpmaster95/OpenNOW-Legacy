# OpenNOW Legacy 0.7.4 — Dedicated video NATT routing

## Observed in 0.7.3
PLAY 200, authenticated DTLS, working SCTP and audio, no incoming datagrams on the dedicated video socket. The shared/unified route was not offered. This rules out the decoder as the immediate cause; it does not establish why the peer never sent traffic to the socket.

## Changes
- Remove independent RTT probes on the dedicated Mjolnir socket: they used the bundle ICE username instead of the SETUP ping payload. Every video NATT request now uses the dedicated video identity; RTT is calculated from the same video requests. Limit pending transactions to 32 and require matching authenticated responses using the remote ICE password.
- Correct STUN MESSAGE-INTEGRITY verification: HMAC covers bytes before MESSAGE-INTEGRITY with the length adjusted through that attribute. The previous verifier incorrectly included the HMAC itself. This follows the existing desktop `valid_stun_message_integrity` implementation and RFC 5389.
- Prefer the advertised bundle username derived from DESCRIBE ufrag + decimal serverBundlePort when present, following desktop `bundle_natt_username` and `resolve_remote_ufrag`. Retain existing fallback when absent. Diagnostics report whether video/bundle routing names differ without exposing them.
- ANNOUNCE includes clientPorts.useReserved:1 and clientPorts.fallbackDynamic:1 on the native cloud path, matching desktop `nvst_rtsp.rs`. H.264 8-bit 4:2:0 is announced as native chroma flag 0, matching `nvst_rtsp_color.rs` (not H.264 chroma_format_idc).
- Add authenticated video NATT response count to error report. STUN OK is a raw packet-classification count, not proof of authentication. No account, token, CloudMatch or queue behavior changed. No shared socket implementation added because this report explicitly negotiated a dedicated route.

## Testing
The Linux host core, native protocol, and Opus test scripts pass. Native protocol tests include an independently calculated STUN HMAC/CRC byte fixture, distinct route names, wrong-key/wrong-transaction/tamper rejection, mock RTSP ordering and ANNOUNCE flags, local DTLS and SRTP/video packet tests. Swift parse validation passes. These tests do not exercise the Darwin socket receiver on a real iPad or a live NVIDIA server. Xcode compilation remains unverified here. No live video fix can yet be claimed.

## Installation
Apply the patch directly over 0.7.3, or use the complete source archive (contains Frameworks and build workflow). Commit and push the changed files, run a new iOS legacy build, and install the signed IPA with your normal workflow. Artifact: OpenNOWLegacy-v0.7.4-unsigned. Test at 720p30 H.264 on the same network. If still silent, copy the new report. A comparison on a different trusted network can distinguish network-specific UDP filtering from negotiation. Do not disable firewall protections or share credentials.
