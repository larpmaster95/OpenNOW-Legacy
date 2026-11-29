# V0.7.2 — NVST startup and no-frame diagnostics

Based on V0.7.1 plus the Opus nonnull-pointer hotfix. Full iOS 12 target retained. Auth, catalog, entitlement and CloudMatch allocation code is unchanged.

- The dedicated video socket now attempts its first authenticated STUN hole-punch on its own serial queue before RTSP PLAY can be sent. This eliminates a scheduling race, but does not guarantee a successful network path.
- Upstream immediate PLI feedback is restored, with the current accepted video SSRC when available. The existing periodic IDR/PLI retry remains bounded.
- Ensure DTLS completion notifies the SCTP/audio layer before delivering application records, even if completion follows a pending-record drain.
- Show live DTLS, control, feedback, UDP and video counters. On failure, Copy error contains a redacted stage report including RTSP result, both UDP paths, SRTP/parse/replay counts, frame assembly, VideoToolbox OSStatus and audio. No IP addresses, token values, SDP, keys or packet payloads are exported.
- Local tests add encrypted video packet-to-frame fixtures for four supported GCM video profiles and stage-diagnosis tests. They do not demonstrate end-to-end live streaming.

Build using the existing GitHub Actions workflow. Use the full source archive or apply the cumulative V0.7.2 patch over V0.7.1. Select a supported H.264 720p/30 stream for the first retest. If a failure occurs use Copy error; the new report identifies the furthest observed media stage. If there is still an active seat, close it normally before retrying.

## Validation limits
Linux host regression tests, Opus decode tests and Swift parsing were run. Apple SDK type checking, iOS device network/VideoToolbox behavior, SCTP on iOS, and actual NVIDIA streaming are not verified. This is a startup correction and diagnostic build, not a guaranteed playback fix.
