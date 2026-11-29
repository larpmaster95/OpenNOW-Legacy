# 0.6.1 — Account request correctness
Based on the complete 0.6.0 archive. The read-only account query envelope now follows the anonymous query pattern in upstream `native/opennow-core/src/account_connections.rs`, with a smaller set of requested fields. Explicit GraphQL authorization refusals (including HTTP 200 responses) stop launch. Structured provider errors survive allocation error wrapping. No changes to allocation request fields or account eligibility.

Linux: `bash scripts/test.sh` passes all 20 test groups. Apple SDK compilation and live service authorization are not tested. This is not a verified remedy for 8A91000C.

Extract over the existing repository, commit and push, then run a new workflow. The complete archive includes all previous source files and WebRTC. Artifact: OpenNOWLegacy-v0.6.1-unsigned.
