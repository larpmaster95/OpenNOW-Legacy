#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [[ "$(uname -s)" == Darwin ]]; then
  prefix=$(brew --prefix openssl@3)
else
  prefix=$(pkg-config --variable=prefix openssl)
fi
cat > "$work/module.modulemap" <<'MAP'
module OpenSSL [system] { header "umbrella.h" link "ssl" link "crypto" export * }
MAP
cat > "$work/umbrella.h" <<'HEADERS'
#include <openssl/ssl.h>
#include <openssl/err.h>
#include <openssl/x509.h>
#include <openssl/rand.h>
#include <openssl/evp.h>
#include <openssl/hmac.h>
#include <openssl/sha.h>
#include <openssl/crypto.h>
HEADERS
flat=()
for f in Sources/NVST/*.swift; do [[ "$f" == */LegacyNvstControlProbe.swift ]] || flat+=("$f"); done
engine=()
for name in LegacyLock LegacyNvstCrypto SrtpCryptography NvstAudioSrtp NvstDtlsIdentity NvstDtlsHandshake NvstBundleSrtpKeys NvstStunHolePunch NvstRtspControlChannel NvstRtspNegotiationTypes NvstRtspNegotiator NvstAudioRtp NvstAudioJitterBuffer NvstAudioSurroundInfo NvstDatagram NvstBundleDatagramDemux NvstBundleNattPunch NvstDataChannel NvstElementaryStream NvstFecRecovery NvstFeedbackSender NvstFrameAck NvstFramePacingReport NvstGamepadPacket NvstHapticEvent NvstHdrModeNotification NvstHidPassthrough NvstInboundCounters NvstMediaHealth NvstInputActivation NvstQosReport NvstRedAudio NvstReedSolomon NvstRemoteCursor NvstRemoteInput LegacyRemoteKeyboard NvstRemoteInputWindowEvents NvstResultCodes NvstRtcp NvstSeatStats NvstSeatTermination NvstSrtcp NvstVideoReceiver NvstClientStatsReports GeronimoInputProtocol StreamSessionLimitUpdate NvstControlCommand; do engine+=("Sources/NVST/Engine/$name.swift"); done
swiftc -swift-version 5 -D LEGACY_HOST_TEST -I "$work" -Xcc -I"$prefix/include" -L "$prefix/lib" "${flat[@]}" "${engine[@]}" Tests/NVST/HostOnly.swift Tests/NVST/main.swift -o "$work/test"
"$work/test"
