#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
nvst=()
for f in Sources/NVST/*.swift; do [[ "$f" == */LegacyNvstControlProbe.swift ]] || nvst+=("$f"); done
swiftc -swift-version 5 -D LEGACY_TESTING Sources/RTCLabEndpoint.swift Sources/LegacyGamepad.swift Sources/Catalog.swift Sources/Settings.swift Sources/DeviceAuth.swift Sources/AuthLifecycle.swift Sources/LaunchReadiness.swift Sources/ProtocolTrace.swift Sources/CloudAPI.swift Sources/AccountDiagnostics.swift Sources/SessionPollingPolicy.swift Sources/SessionConnectionPolicy.swift Sources/NativeStreamSDP.swift "${nvst[@]}" Tests/main.swift -o "$work/tests"
"$work/tests"
