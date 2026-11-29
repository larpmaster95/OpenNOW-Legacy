# OpenNOW Legacy 0.3.2 — experimental native streaming preview

Independent, unofficial iOS 12 ARM64 project, adapted from the supplied OpenNOW iOS branch (see UPSTREAM-LICENSE). Not affiliated with NVIDIA. Use your own permitted account and supported region, and follow the provider's terms and age, membership, game ownership and parental controls.

## 0.3.2 session allocation hotfix

- Aligns session headers and platform fields with the upstream iOS WebRTC desktop-compatible protocol, with Origin/Referer on creation and physical resolution and stream signature metadata. No fabricated age, linked-account status or ownership; no connected controller asserted. The provider must authorize all sessions normally.
- Shows bounded provider status/error codes, coarse error categories, selected launch app ID and requested resolution when session creation fails. Never includes raw server bodies or account tokens. Does not automatically retry an allocation POST.
- Catalog behavior unchanged. The default NVIDIA endpoint is still used; region selection, provider advertisements, input and native-only transport remain unsupported. Real allocation and streaming are not verified. If the same error persists, test Balanced (720p/30) and check the same game/account on the official client; provide the new diagnostic text.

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
- No gameplay control packets yet: data channels are negotiated but no touch or MFi input is sent. This is a playback experiment, not a playable release. Audio receive is via WebRTC default audio handling; actual output is not verified. ICE connected is not proof of decoded frames. The session is ended when exiting, although a failed network cleanup may require ending it in the official client.
- ARM64 WebRTC binary is from your source ZIP. Its declared minimum OS is 12.0; runtime dependencies and actual iOS 12 behavior still need testing.

## Compile from Windows with GitHub Actions

1. Extract this ZIP. Create a new empty private repository on GitHub. Do not add a README or .gitignore on the website if using the commands below.
2. Install Git for Windows if needed. Open CMD in the extracted `OpenNOW-Legacy-v0.3.2` folder (the one containing `project.yml`). Run these commands, changing YOUR-NAME and REPO to your actual repository name:

```cmd
git init
git add .
git commit -m "OpenNOW Legacy 0.3.2"
git branch -M main
git remote add origin https://github.com/YOUR-NAME/REPO.git
git push -u origin main
```

If Git asks for your author name/email, configure them locally; authenticate through Git Credential Manager. Do not put credentials or NVIDIA tokens in the repo.
3. On GitHub: Actions > iOS legacy build > Run workflow > choose `hosted` > Run workflow. Actions must be enabled. The workflow uses `macos-15` and Xcode 16.4, which Apple does NOT officially support for iOS 12 deployment. This hosted mode is experimental and can fail at compilation, linking or on-device launch. It must not silently increase the deployment target.
4. Open the workflow run. If it succeeds, download `OpenNOWLegacy-v0.3.2-unsigned` under Artifacts. Extract the artifact ZIP to get `OpenNOWLegacy-unsigned.ipa`. GitHub does not sign it. You need valid Apple code signing and provisioning for your device before installing. Do not treat an unsigned archive as an installable app.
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

On Linux: Foundation source type-check and fixture tests passed for public catalog, OAuth parser, authenticated catalog, pagination, variant IDs, readiness/ads, signaling URL and SDP bitrate. All Swift source files passed parsing. No macOS SDK is available in the development environment; UIKit/WebRTC/Starscream type-check, Xcode project generation, actual IPA build, login, streaming, audio, and device testing are pending. No credentials were used. This is not a verified functional stream.
