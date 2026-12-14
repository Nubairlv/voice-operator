#!/bin/bash
# Builds the standalone whisper.cpp server (Metal, static, ~9 MB) into Resources/whisper/. Needs git + cmake + Xcode tools.
set -e; cd "$(dirname "$0")/.."
T=$(mktemp -d); git clone --depth 1 -q https://github.com/ggml-org/whisper.cpp.git "$T/w"
cmake -S "$T/w" -B "$T/w/build" -DBUILD_SHARED_LIBS=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DWHISPER_BUILD_TESTS=OFF -DCMAKE_BUILD_TYPE=Release >/dev/null
cmake --build "$T/w/build" -j 8 --target whisper-server >/dev/null
mkdir -p Resources/whisper && cp "$T/w/build/bin/whisper-server" Resources/whisper/ && rm -rf "$T"
echo "built Resources/whisper/whisper-server"
