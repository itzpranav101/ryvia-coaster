#!/bin/sh
set -e
cd "$(dirname "$0")"
CORE="${FIRMWARE_CORE:-../../../coaster-hw-revE/firmware/src/core}"
OUT="$(mktemp -d "${TMPDIR:-/tmp}/coaster-bytes.XXXXXX")"
trap 'rm -rf "$OUT"' EXIT
clang++ -std=c++17 -Wall -Wextra -iquote "$CORE" make.cpp -o "$OUT/make"
"$OUT/make" > "$OUT/FirmwareBytes.swift"
if [ "$1" = "--check" ]; then
  cmp "$OUT/FirmwareBytes.swift" ../CoasterKitTests/FirmwareBytes.swift && echo "FirmwareBytes.swift matches the firmware"
else
  cp "$OUT/FirmwareBytes.swift" ../CoasterKitTests/FirmwareBytes.swift && echo "wrote FirmwareBytes.swift"
fi
