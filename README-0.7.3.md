# OpenNOW Legacy 0.7.3 — native video route correction

The reported 0.7.2 session reached PLAY 200, authenticated DTLS, SCTP and 12,132 audio datagrams, but received zero datagrams on the dedicated video socket. This is a transport startup issue, not evidence of a decoder failure.

Source references (supplied OpenNOW desktop ZIP):
- `docs/streamer-comparison/rtsp-negotiation.md`: wait up to 20 seconds for authenticated transport readiness after ANNOUNCE before sending PLAY.
- `native/opennow-streamer/crates/opennow-streamer-transport/src/nvst.rs`: `video_natt_targets_first_port_while_media_accepts_the_range` and the Mjolnir receive loop. NATT sends target the first advertised port, not every port in a range.
- `native/opennow-streamer/crates/opennow-streamer-core/src/nvst_rtsp.rs`: inherit the DESCRIBE ping version when the SETUP reply omits it.

Changes:
- Replace the 60 ms sleep before PLAY with a bounded, cancellation-aware, monotonic readiness gate. Socket sends alone do not establish readiness.
- Send video NATT to the primary negotiated peer port only, not the entire port range. Continue the punch while no datagrams arrive, bounded by the existing session watchdog. Reply to inbound STUN on the matching negotiated peer port.
- Preserve the ping version inherited from DESCRIBE.
- Add redacted route flags, local and remote UDP port numbers, ping payload length, pre-PLAY readiness and bundle GS-header candidate count. No ICE credentials, keys, packet contents, or host addresses are included.
- Authentication, CloudMatch allocation, queue behavior, audio decoding, and video crypto/decoder unchanged. Bundle video candidate counting does not route shared video; explicit unified-socket support remains unimplemented.

All three local test scripts passed on Linux. Tests cover the readiness policy and mocked RTSP sequencing; they do not execute Darwin sockets, Apple VideoToolbox, or a live NVIDIA seat. Swift syntax checked separately. Actual iOS compilation and streaming remain unverified.

Install: replace repository files from this full archive or overlay the patch on 0.7.2, commit, push and run the existing GitHub Actions build. If video still fails, copy the report including Video route, pre-PLAY, and bundle video candidates. Use the same game, region, and profile for comparison.
