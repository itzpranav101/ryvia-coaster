#!/bin/sh
set -e
cd "$(dirname "$0")"
OUT="$(mktemp -d "${TMPDIR:-/tmp}/coaster-host.XXXXXX")"
trap 'rm -rf "$OUT"' EXIT
build() { echo "== $1"; clang++ -std=$2 -O1 -g -Wall -Wextra $3 -I../stubs -fsanitize=undefined,bounds -fsanitize-trap=undefined,bounds "$1.cpp" -o "$OUT/$1"; }
build tests c++17; "$OUT/tests"
sh run_light.sh --check
sh run_net.sh
build net_run_tests c++20; "$OUT/net_run_tests"
build main_tests c++20; "$OUT/main_tests"
echo "== all PC tests passed"
