#!/bin/sh
set -e
cd "$(dirname "$0")"
echo "== light_tests"; OUT="$(mktemp -d "${TMPDIR:-/tmp}/coaster-light.XXXXXX")"
trap 'rm -rf "$OUT"' EXIT
clang++ -std=c++17 -O1 -g -Wall -Wextra -fsanitize=undefined,bounds -fsanitize-trap=undefined,bounds light_tests.cpp -o "$OUT/light_tests"
"$OUT/light_tests"
"$OUT/light_tests" --vectors > "$OUT/vectors.json"
if [ "$1" = "--check" ]; then cmp "$OUT/vectors.json" light_vectors.json && echo "light_vectors.json matches plan.h"
else cp "$OUT/vectors.json" light_vectors.json && echo "wrote light_vectors.json"; fi
