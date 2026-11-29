#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [[ "$(uname -s)" == Darwin ]]; then
  prefix=$(brew --prefix opus)
  header="$prefix/include/opus/opus.h"
  lib="$prefix/lib/libopus.dylib"
else
  # Linux host fallback uses the documented C ABI with the same nonnull PCM contract as upstream.
  header="$work/opus.h"
  cat > "$header" <<'HEADERS'
#include <stdint.h>
typedef struct OpusDecoder OpusDecoder;
OpusDecoder *opus_decoder_create(int32_t Fs, int channels, int *error);
void opus_decoder_destroy(OpusDecoder *st);
int opus_decode_float(OpusDecoder *st, const unsigned char *data, int32_t len, float * _Nonnull pcm, int frame_size, int decode_fec);
HEADERS
  lib=$(ldconfig -p | awk '/libopus\.so\.0 / && !found {print $NF;found=1}')
fi
printf 'module LegacyOpus [system] { header "%s" export * }\n' "$header" > "$work/module.modulemap"
swiftc -swift-version 5 -I "$work" Sources/NVST/Engine/NvstOpusDecoder.swift Tests/Opus/main.swift "$lib" -o "$work/test"
"$work/test" Tests/NVST/opus-5ms.bin
