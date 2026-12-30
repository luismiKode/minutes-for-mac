#!/usr/bin/env bash
# moss.sh   Deja en build/minutes-speakers el que distingue quién habla: la línea de comandos de transcribe.cpp (MIT), con Metal
# dentro, para Apple Silicon. Y sus licencias en build/minutes-speakers-licenses. Si ya está el de este commit, no hace nada.
# Hace falta git, cmake y las herramientas de Xcode. Baja unos 60 MB; el modelo no lo baja nadie (ver README, «Speakers»).
set -euo pipefail
D="$(cd "$(dirname "$0")" && pwd)"
REPO=https://github.com/handy-computer/transcribe.cpp
COMMIT=fcdf11ce393741db1bf7a84c9d3b6d74c6684866
BIN="$D/build/minutes-speakers"; LIC="$D/build/minutes-speakers-licenses"
if [ -x "$BIN" ] && [ "$(cat "$LIC/COMMIT" 2>/dev/null)" = "$COMMIT" ]; then exit 0; fi

T="$(mktemp -d "${TMPDIR:-/tmp}/moss.XXXXXX")"; trap 'rm -rf "$T"' EXIT
git init -q "$T/src"
git -C "$T/src" fetch -q --depth 1 "$REPO" "$COMMIT"
git -C "$T/src" checkout -q FETCH_HEAD
git -C "$T/src" submodule update -q --init --recursive --depth 1
[ "$(git -C "$T/src" rev-parse HEAD)" = "$COMMIT" ]

cmake -S "$T/src" -B "$T/b" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=14.2 \
    -DBUILD_SHARED_LIBS=OFF -DTRANSCRIBE_BUILD_SHARED=OFF -DTRANSCRIBE_BUILD_TESTS=OFF -DTRANSCRIBE_BUILD_TOOLS=OFF \
    -DTRANSCRIBE_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_NATIVE=OFF >/dev/null
cmake --build "$T/b" --target transcribe-cli --parallel "$(sysctl -n hw.ncpu)" >/dev/null

mkdir -p "$D/build"; rm -rf "$LIC"; mkdir "$LIC"
cp "$T/b/bin/transcribe-cli" "$BIN"; strip -x "$BIN"
cp "$T/src/LICENSE" "$LIC/transcribe.cpp.txt"
cp "$T/src/ggml/LICENSE" "$LIC/ggml.txt"
for f in "$T"/src/src/third_party/*/LICENSE*; do cp "$f" "$LIC/$(basename "$(dirname "$f")").txt"; done
echo "$COMMIT" > "$LIC/COMMIT"
echo "$BIN"
