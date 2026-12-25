#!/bin/sh
set -e
cd "$(dirname "$0")"
echo "== net_tests"; OUT="${TMPDIR:-/tmp}"; OUT="${OUT%/}/coaster_net_test_$$"
trap 'rm -rf "$OUT" "$OUT.dSYM"' EXIT
clang++ -std=c++17 -O1 -g -Wall -Wextra -Wshadow -fsanitize=undefined,bounds -fsanitize-trap=undefined,bounds net_tests.cpp -o "$OUT"
"$OUT" relay_vectors.json
