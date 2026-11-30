# V0.7.4 dedicated video NATT routing

Read [README-0.7.4.md](README-0.7.4.md) for the current update.

# V0.7.3 NVST video route correction

**Read [README-0.7.3.md](README-0.7.3.md) first.**

# V0.7.2 native NVST startup and diagnostics

**Read [README-0.7.2.md](README-0.7.2.md) first.**

# V0.7.1 native NVST candidate

**Read [README-0.7.1.md](README-0.7.1.md) first for the current implementation, build requirements and unverified areas.** Older notes below are retained as project history.

# V0.7.0 NVST control-plane preview

See [README-0.7.0.md](README-0.7.0.md) for current scope, tests and build instructions. **Native media playback is not implemented yet.** The following is the historical development README.

# OpenNOW Legacy 0.6.2 — Auth expiry and WebRTC signaling parity

Use this complete source archive (including Frameworks and .github), replacing the previous version's tracked project files. Run `iOS legacy build` and download `OpenNOWLegacy-v0.6.2-unsigned`; sign using your normal supported workflow. See README-0.6.2.md for details.

# OpenNOW Legacy 0.6.1 — Account request correctness

See README-0.6.1.md for current changes and limitations.

# OpenNOW Legacy 0.6.0 — Session lifecycle update

Apply this patch over 0.5.2, or use the complete source archive. Use the same GitHub Actions workflow (`iOS legacy build`) and sign the unsigned IPA through your normal supported workflow. The artifact is `OpenNOWLegacy-v0.6.0-unsigned`.

## Reference and scope

Reviewed the uploaded Kasumi-main snapshot (commit 9cddf9d9c03fa06a96d8299a58f259afc2e0b628), particularly `source/gfn_client.c` (`gfn_session_tick`, session response parsing and control routing), `docs/HOW-KASUMI-WORKS.md` sections 4–6, and OpenNOW Vita `src/gfn/cloudmatch.rs` (`poll_session`). New Swift logic is an independent implementation of the observed behavior, not a direct copy of their C or Rust code. No new guessed CloudMatch payload fields are introduced.

- Accept queued session state 0; prefer provider root queue position, then seat, then session. A reported zero is not displayed as a stale positive position.
- Poll existing allocated sessions every 2 seconds. On transient network/HTTP failures, back off 2, 4, 8, then 15 seconds, with up to 12 consecutive retries. Successful polling resets the budget. Do not retry an initial allocation POST or explicit authorization failures. HTTP 429 is not retried automatically in this release. No unbounded patching wait is implemented.
- Accept server-directed control hostname migrations only on the existing trusted CloudMatch DNS suffixes. Raw IP addresses, arbitrary URLs and non-provider hostnames are not accepted. Polling and deletion stay on the last validated endpoint. Unexpected session IDs are rejected.
- Target 60 Hz virtual-controller state refresh (actual cadence depends on device performance). Existing controller wire protocol and media engines are preserved.
- Preserve the previous account, entitlement, device identification and ad checks. Required ad playback, client-token exchange, existing-session takeover, and NVST are not implemented here.

## Validation and known limitation

Linux: all 19 reported Swift test groups passed, including the new queue/retry policy and mocked routing migration. Swift syntax parse of all source files passed. No Apple SDK build or live NVIDIA request performed. These changes fix session lifecycle bugs **after** successful allocation. They do not solve the HTTP 403 / 8A91000C rejection on the initial POST. The reason for that specific denial is still unknown. Use a supported NVIDIA client and contact NVIDIA for account/client eligibility clarification. No false age, entitlement, or advertising completion is reported.

---

## Previous release documentation

# OpenNOW Legacy 0.5.2 — Native WebRTC laboratory

This release keeps the existing NVIDIA request and entitlement logic from 0.5.1 intact (other than version labels). The new lab is independent of NVIDIA: no login, game session, screen capture, or cloud service is involved. It does not fix the HTTP 403 entitlement failure or make iOS 12 officially supported.

## Build

Use the existing GitHub Actions workflow **iOS legacy build**. Choose `hosted` as before, or `legacy-mac` for a compatible self-hosted Xcode 15.4 machine. Download `OpenNOWLegacy-v0.5.2-unsigned`; sign and provision the IPA for your device as before. For updates from 0.5.0 or 0.5.1, the cumulative patch can be extracted over the matching repo. Full source is available separately.

## Live WebRTC lab (Windows PC and iPad)

1. Install Python 3 on the PC if needed. Open CMD in the project folder and run `py -3 tools\rtc-lab\server.py` (or `python tools/rtc-lab/server.py`).
2. Open the automatically launched page at http://127.0.0.1:8765/ on the PC using recent Chrome or Edge. Press **Start test**. It creates a standard WebRTC H.264/Opus offer with a moving synthetic pattern and low-volume tone. No microphone or screen capture is used. Wait until the page says Offer ready.
3. On the PC, run `ipconfig` in a second CMD. Find the private IPv4 address of the network adapter that shares the iPad's Wi-Fi/LAN (for example 192.168.1.10). If prompted by Windows Firewall, allow this local test on private networks only. Do not forward the port or disable the firewall. Keep both devices on a trusted LAN.
4. In the iPad app, open **Settings → Live WebRTC lab**. Enter the PC IPv4 address and port (example `192.168.1.10:8765`), and the 16-character code displayed in the PC browser. Tap Connect.
5. Look for ICE OK, a growing decoded frame count, a moving image and audible quiet tone. Touch several virtual gamepad controls; the sent/echoed counts should increase. The echo count is only incremented for matching binary payloads. It is a test of the transport and encoder, not of NVIDIA's interpretation of those bytes.
6. Tap End on the iPad, Stop on the browser, then Ctrl+C in the PC server window. Restart the browser test before reconnecting. If connection fails, report the status text. Do not share the pairing code or network addresses publicly.

The test uses private IPv4 addresses only, in-memory offer/answer exchange, no redirects from the app, and no external STUN/TURN servers. The pairing code is randomly generated for each server run. Signaling is plain HTTP on a trusted LAN; it is not suitable for public-network use. WebRTC media and data use its standard encrypted transport. Client isolation, mDNS/ICE behavior, firewall restrictions, or an unavailable browser H.264 encoder can prevent the test from connecting. This is not a general-purpose remote gaming server.

## Validation

- 16 existing Swift regression suites plus the new LAN endpoint validation passed in Linux.
- Swift syntax parse for all source files passed; Apple SDK type checking and iPad playback not performed.
- Three Python HTTP integration tests passed; JavaScript syntax check passed. Actual browser WebRTC negotiation and iOS playback remain unverified.
- NVIDIA authorization remains unchanged. The lab measures compatibility only. Provider eligibility restrictions must be respected.

---

## Previous release documentation

# OpenNOW Legacy 0.5.1 — read-only authorization diagnostics

Apply over 0.5.0. This update does not resolve or bypass 403 / 8A91000C. It adds explicit GraphQL operation names and variables, bounded error-code reporting, safer read-only fallback, membership state parsing, and more complete entitled mode display. Session entitlement and truthful provider age are unchanged. Both upstream desktop and iOS sources use a hardcoded adult age; this is not copied. The source comparison cannot establish the exact reason for NVIDIA’s denial. No live service test or Apple SDK build is available here. Use NVIDIA support for the entitlement error and verify device/account eligibility.

Run `bash scripts/test.sh` and the existing GitHub Actions build.

---

# OpenNOW Legacy 0.5.0 — authentication, readiness and local media diagnostics

## Update and test
- Full source includes the original WebRTC framework. The cumulative patch can be extracted over V0.4.8 or V0.4.9 (repository root, including `.github`).
- Commit and push the changes, then start a new `iOS legacy build` workflow. Download `OpenNOWLegacy-v0.5.0-unsigned`, and sign with your existing legitimate signing workflow.
- Sign out and sign in once to allow NVIDIA to issue a refresh credential if supported; older saved tokens decode normally but do not contain one.
- In Settings > Local media and controls test, look for the moving color pattern, listen for the quiet tone, and move both sticks / press buttons. This plays a bundled synthetic H.264/AAC clip via AVPlayer; it does not test remote WebRTC/Opus or RemoteIO, and does not prove hardware decoding. The controller state and packet size are local only.
- Open Account > Account & entitlement diagnostics. The report includes a bounded, in-memory HTTP category/status/timing trace; no token values, request payloads, private account IDs or session URLs. Check the refresh credential is reported if issued. Review the report before sharing.
- Launch the same game/store variant you verified in the official client. Queue positions are displayed only when returned by the provider. The app never automatically retries allocation after a rejection.

## Implemented
- Standard OAuth refresh-token grant using only a provider-issued refresh credential; Keychain persistence, rotation, single-flight refresh, cancellation and old-token migration. No retry of HTTP 403, no account or entitlement overrides.
- Catalog query requests library playStatus, as in desktop upstream; preserves the existing basic catalog fallback. Store-link metadata no longer infers linked from a null record.
- Extracted launch readiness, refresh lifecycle and redacted protocol trace into separate modules. Session polling cancellation and queue display; no existing-session recovery yet.
- Offline AVPlayer H.264/AAC playback and touch-controller packet preview. Existing cloud transport retained unchanged.

## Limits
The local Foundation tests and Swift syntax parse passed on Linux. Apple SDK compilation, real authentication refresh, store queries, entitlement approval, WebRTC/Opus playback and remote controller input are not tested here. This is not a confirmed fix for HTTP 403 / 8A91000C. Provider client-token lifecycle and existing-session recovery remain pending. NVIDIA may not support the native iOS 12 profile; use the official client for account, storefront and eligibility decisions. No new third-party clients were imported in this release; the provided desktop/iOS source archives were the implementation references.

---

## Earlier development notes (historical)

# V0.4.9 launch readiness review

Adds selected-variant metadata and explicit provider denial checks, and reports missing subscription fields. Does not modify the session request identity, account information, or transport, and does not resolve or bypass HTTP 403. The existing build workflow remains in use. Live provider access and Apple SDK compilation are untested.

# V0.4.8 storefront read-only hotfix

Adds GraphQL Origin/Referer and Accept headers while retaining the iOS device identity. Requests fewer private account fields and falls back once to a minimal read-only query on HTTP 400 or GraphQL errors. Does not retry a denied session or alter session allocation, account age, membership, ownership, device identity or provider authorization. HTTP 403 remains unresolved. Local tests use simulated responses, not a live NVIDIA session.

# OpenNOW Legacy 0.4.8 — Entitlement diagnostics

V0.4.6 reached HTTP 403 / provider status 18 / 8A91000C. The provider still controls session authorization. This version is not a confirmed fix for that error and does not bypass any eligibility check.

- Account → Account & entitlement diagnostics → Refresh queries NVIDIA userinfo, account GraphQL, server discovery and membership (`mes.geforcenow.com/v4/subscriptions`). Shows provider membership, gameplay permission, available playtime, entitled video modes and storefront connection records, or explicit unavailability. The membership request uses the provider-returned account subject and VPC, never a guessed account or region. Copy exports the displayed report, not tokens, raw JSON, account identifiers or actual age. Check the report before sharing it.
- Authentication scopes match the upstream desktop `SCOPES` constant; newly issued tokens retain the scope response if provided. Existing Keychain data remains compatible. Sign out and in only if you want to refresh expired credentials or inspect a new token response. Missing scope response does not prove missing authorization.
- Catalog variants now request provider library status and game playability/minimum tier. If the expanded GraphQL schema returns an error, the previous minimal query is retried. Explicit non-playable game states prevent allocation. Numeric launch IDs must be present in the selected game. The game detail alert displays launch IDs and status.
- Upstream sets `accountLinked` from game variant library status, not storefront connection. This version forwards true/false only for recognized library states; unknown is omitted. A store record with null linking details is reported as present, not assumed unlinked. Neither field is proof of game ownership or entitlement.
- Native iOS allocation profile, video/audio/control engines, bundle ID and iOS 12 target are unchanged apart from version labels. The new diagnostics are read-only and manually refreshed, not an automatic membership-grant or launch retry. If gameplay is denied or the provider returns HTTP 403, use the supported official client and check eligibility with NVIDIA.
- Eleven local test suites and full Swift syntax parsing passed on Linux. Apple SDK type checking, IPA build, actual NVIDIA responses and streaming on iPad remain unverified. The existing GitHub workflow now names its artifact `OpenNOWLegacy-v0.4.8-unsigned`.

# OpenNOW Legacy 0.4.6 — Native allocation profile experiment

The desktop source explicitly keeps native CloudMatch headers when requesting WebRTC. This update uses native allocation protocol fields, the same client identifier already used by catalog requests, text/plain content type for serialized JSON, and standard launch mode 1. The request identifies the actual iOS device and app instead of falsely identifying as Windows; it is therefore not a byte-for-byte desktop request. NVIDIA may not support this native iOS profile. Genuine provider age and storefront information are preserved, unknown facts are not invented, and allocation is never automatically retried. Do not bypass provider eligibility, ownership, parental controls or ad requirements. The desktop source hardcodes an adult age; this is deliberately not copied.

Includes the 0.4.5 macOS test hotfix. End any existing session and test a permitted game with the same account, storefront and region as the desktop session, using Balanced (720p/30). If the error persists, stop changing profiles blindly; report the sanitized error to the upstream project or provider. No live provider testing or Apple SDK build has been performed.

# OpenNOW Legacy 0.4.5 — Desktop request schema alignment

The original desktop OpenNOW was reported to stream Genshin Impact with WebRTC. Compared against the supplied desktop `native/opennow-core/src/cloudmatch.rs` and `dlss.rs`. This patch serializes the catalog variant appId as an integer (not a string), uses null partnerCustomData, adds preferredController, cloudGsync, mouseMovementFlags, hidDevices and neutral DLSS fields, and removes extra non-desktop metadata. Browser headers, platform, provider authorization, genuine account facts, region selection and media code are unchanged (apart from version strings). Desktop uses different native headers; this is not a byte-for-byte desktop request or proof of live compatibility. The desktop source hardcodes adult age; we explicitly do not reproduce that. No bypass of account eligibility, ads, parental controls, or authorization.

Test Genshin Impact first with the same authorized account, store, region and resolution as the working desktop session. End the desktop session before the test. If allocation still fails, copy the sanitized error. Local tests and syntax parsing only; no live NVIDIA or Apple SDK testing.

## 0.4.4 — Allocation metadata update

The official client works with the same account, but Legacy returns HTTP 500. This update advertises the already implemented virtual gamepad and requests provider-supplied age (only an explicit numeric `age` returned by NVIDIA userinfo) and storefront link metadata (only explicit authenticated response values). Unknown facts are omitted; no hardcoded ages, link or entitlement claims. Metadata lookup HTTP 401/403 stops launch. No raw response, age value, user identifier or token is logged. The two read-only queries may not provide these fields in practice. The provider still controls eligibility, region, parental controls and allocation. No automatic allocation retries. Real HTTP 500 resolution is unverified.

Diagnostic errors now indicate whether age and link metadata were supplied, without revealing the age or user identifier. The original OpenNOW source hardcodes age; this project deliberately does not. If allocation remains rejected, use the official client and compare with a legitimate upstream desktop test; do not modify eligibility data.

## 0.4.3 — Server selection

Use Games → Server to fetch authenticated NVIDIA server locations. Select only locations offered by the official client for your account. The choice lasts until catalog refresh. Allocation, polling and deletion use the same selected endpoint. No new age, account, ownership or region claims are sent. HTTP 500 is not confirmed fixed; if discovery fails, use Automatic and test the official client.


## 0.4.2

- Default to Balanced 720p/30 on fresh settings; preserve existing explicit choices. Select Balanced manually if previously using Low data.
- Display machine status description and full 32-bit unified/session error codes when supplied, without logging raw responses or tokens.
- No changes to allocation payload, region routing or media. HTTP 500 is not confirmed fixed. Test the official client with the same permitted account and game; do not bypass eligibility restrictions.
- Local fixture tests and syntax checks only; no live NVIDIA or Apple SDK validation.

## 0.4.1

- Applies the browser/WebRTC allocation profile used by the original iOS source in `NativeStreamNVSTConfiguration` when native NVST is disabled on the CloudMatch service. Changes session header type and streamer plus platform name, not the catalog profile.
- Shows the selected transport profile and catalog source in allocation errors; adds a Copy error button. No raw provider bodies, account tokens, or automatic allocation retries.
- No fabricated age, account linking, ownership, or eligibility claims. The service must still authorize the session. If HTTP 500 persists, compare with the official client using the same account and eligible game; send the copied error.
- Mock tests do not establish live service compatibility. Audio, video and touch controls remain experimental.

Independent, unofficial iOS 12 ARM64 project, adapted from the supplied OpenNOW iOS branch (see UPSTREAM-LICENSE). Not affiliated with NVIDIA. Use your own permitted account and supported region, and follow the provider's terms and age, membership, game ownership and parental controls.

## 0.4.0 — experimental touch and media

- Native multi-touch UIKit virtual gamepad, two analog sticks, D-pad, ABXY, shoulders, triggers and menu buttons. This is controller emulation, not native touchscreen digitizer support. Use landscape on iPad. Controls are hidden until decoded frames arrive; tap Controls to show/hide. The input protocol is adapted from the supplied upstream source, including version handshake, presence bitmap, reliable heartbeat, negotiated partially reliable gamepad framing, sequence numbers and state refresh. Release on cancellation, app deactivation and exit. Some sessions may not accept virtual controller input; no entitlement or session request changes are made.
- Output-only iOS RemoteIO audio device replaces default WebRTC audio. Pulls interleaved stereo 16-bit 48 kHz PCM from WebRTC, no microphone graph; reports setup errors and attempts recovery after interruption or media service reset. Audio toggles the remote track. Bluetooth and route behavior remain untested.
- Metal H.264 renderer retained. Independent frame probe counts decoded frames and reports source dimensions and approximate decoded FPS. ICE connected is not equivalent to receiving video. Stats toggle shows decoded video, input channel and audio output status; warns if frames stop. Frame delivery is not proof of successful display or audible output.
- Allocation request and catalog logic unchanged from 0.3.2. If HTTP 500 persists, media and controls cannot start. Ads and NVST/RTSP-only sessions remain unsupported. No microphone, native digitizer input, physical controller support or verified live stream yet.
- Local Foundation tests and Swift syntax parsing passed, including input wire fixtures. No Apple SDK in this environment; UIKit, AudioToolbox and WebRTC integration are not type-checked or device-tested. Build via the same GitHub Actions workflow and sign as before.

## 0.3.2 session allocation hotfix

- Aligns session headers and platform fields with the upstream iOS WebRTC desktop-compatible protocol, with Origin/Referer on creation and physical resolution and stream signature metadata. No fabricated age, linked-account status or ownership; no connected controller asserted. The provider must authorize all sessions normally.
- Shows bounded provider status/error codes, coarse error categories, selected launch app ID and requested resolution when session creation fails. Never includes raw server bodies or account tokens. Does not automatically retry an allocation POST.
- Catalog behavior unchanged. The default NVIDIA endpoint is still used; region selection, provider advertisements and native-only transport remain unsupported. Real allocation and streaming are not verified. If the same error persists, test Balanced (720p/30) and check the same game/account on the official client; provide the new diagnostic text.

## 0.3.1 catalog hotfix

- Uses separate upstream server-info and authenticated GraphQL header profiles; does not change session or streaming requests.
- A recoverable server-info error uses the upstream GFN-PC default. A recoverable authenticated catalog failure falls back to upstream Decky's public NVIDIA catalog without credentials. HTTP 401/403 are reported, not retried through a different authenticated path. Public browsing is labeled and is not proof of library ownership or regional availability. NVIDIA still controls session allocation and authorization.
- Error messages identify HTTP method, hostname, path and status, without printing credentials or response bodies. Search no longer clears the last catalog error.
- Local mock HTTP tests cover a server-info 400, GraphQL 400 fallback, credential-free public requests, numeric variant IDs and 403 handling. The real NVIDIA service and updated iOS build have not been tested here.
- To update an existing Git repository, copy the contents of this source folder over the old files (including .github), commit and push; rerun the same iOS legacy build workflow and sign as before. Bundle identifier and account storage are unchanged.

## What changed

- UIKit catalog using authenticated NVIDIA GraphQL browse pagination, NVIDIA artwork and real numeric storefront variant IDs (not Steam IDs). Sign in first. Search and favorites are retained; signed-in catalog is not persisted offline.
- CloudMatch allocation, polling and DELETE cleanup. H.264/SDR WebRTC signaling (Starscream 4.0.8, resolved by Xcode), offer/answer, ICE, upstream NVST SDP helpers, video track rendered with RTCMTLVideoView. No Safari wrapper or fake stream.
- A session that requires ads or native NVST/RTSP is stopped rather than attempting to skip provider requirements. No fabricated age or ownership claim. The provider may reject the experimental upstream-compatible request; this has not been verified live. The default NVIDIA endpoint is used; partner-provider and region selection are not implemented.
- The session is ended when exiting, although a failed network cleanup may require ending it in the official client. See 0.4.0 notes for input and audio changes.
- ARM64 WebRTC binary is from your source ZIP. Its declared minimum OS is 12.0; runtime dependencies and actual iOS 12 behavior still need testing.

## Compile from Windows with GitHub Actions

1. Extract this ZIP. Create a new empty private repository on GitHub. Do not add a README or .gitignore on the website if using the commands below.
2. Install Git for Windows if needed. Open CMD in the extracted `OpenNOW-Legacy-v0.4.8` folder (the one containing `project.yml`). Run these commands, changing YOUR-NAME and REPO to your actual repository name:

```cmd
git init
git add .
git commit -m "OpenNOW Legacy 0.4.8"
git branch -M main
git remote add origin https://github.com/YOUR-NAME/REPO.git
git push -u origin main
```

If Git asks for your author name/email, configure them locally; authenticate through Git Credential Manager. Do not put credentials or NVIDIA tokens in the repo.
3. On GitHub: Actions > iOS legacy build > Run workflow > choose `hosted` > Run workflow. Actions must be enabled. The workflow uses `macos-15` and Xcode 16.4, which Apple does NOT officially support for iOS 12 deployment. This hosted mode is experimental and can fail at compilation, linking or on-device launch. It must not silently increase the deployment target.
4. Open the workflow run. If it succeeds, download `OpenNOWLegacy-v0.4.8-unsigned` under Artifacts. Extract the artifact ZIP to get `OpenNOWLegacy-unsigned.ipa`. GitHub does not sign it. You need valid Apple code signing and provisioning for your device before installing. Do not treat an unsigned archive as an installable app.
5. If it fails, open the red build step and copy the first relevant `error:` lines. There is no guarantee that changing Xcode flags fixes SDK incompatibility.

## Supported legacy compiler

Xcode 15.4 is the recommended compiler for iOS 12. The old GitHub macOS 14 runner was retired in November 2026. Use a Mac with a compatible macOS version and Xcode 15.4 installed (or access to a properly configured remote Mac). Install XcodeGen and run:

```bash
export DEVELOPER_DIR=/Applications/Xcode_15.4.app/Contents/Developer
brew install xcodegen
bash scripts/test.sh
bash scripts/build-ipa.sh
```

Or register a trusted self-hosted GitHub Actions macOS runner with Xcode 15.4 and select `legacy-mac`. Do not select it unless the runner is configured. The script outputs `dist/OpenNOWLegacy-unsigned.ipa`. For signed development builds open the generated Xcode project, choose your own team and a unique bundle identifier, connect your device and build with valid provisioning.

## Validation

On Linux: Foundation source type-check and fixture tests passed for public catalog, OAuth parser, authenticated catalog, pagination, variant IDs, readiness/ads, signaling URL and SDP bitrate. All Swift source files passed parsing. No macOS SDK is available in the development environment; UIKit/WebRTC/Starscream type-check, Xcode project generation, actual IPA build of this release, streaming, audio, and device testing are pending. No credentials were used. This is not a verified functional stream.

## V0.4.5 CI hotfix

The macOS URLProtocol mock may not retain `URLRequest.httpBody`. The session JSON assertions now inspect the fully serialized request immediately before URLSession dispatch, via a hook compiled only in the test executable (`LEGACY_TESTING`). The URLProtocol mock still validates headers, response handling and request counts. No production session payload, authorization, streaming behavior or version numbers changed.
