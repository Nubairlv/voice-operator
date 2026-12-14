#!/bin/bash
# Builds build/VoiceOperator.app (release), bundles llama-server (+ only the dylibs it needs), signs with a fixed identity.
set -e; cd "$(dirname "$0")"
swift build -c release 2>&1 | grep -E "error|warning: unre" || true
APP=build/VoiceOperator.app; rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/llama"
cp .build/release/VoiceOperator "$APP/Contents/MacOS/"; cp Resources/Info.plist "$APP/Contents/"; cp Resources/AppIcon.icns "$APP/Contents/Resources/"
SRC=${LLAMA_BIN:-$HOME/.unsloth/llama.cpp/build/bin}
if [ -x "$SRC/llama-server" ]; then
  cp "$SRC/llama-server" "$APP/Contents/Resources/llama/"
  for l in libggml-base.1 libggml-blas.1 libggml-cpu.1 libggml-metal.1 libggml-rpc.1 libggml.1 libllama-common.1 libllama-server-impl libllama.1 libmtmd.1; do cp -L "$SRC/$l.dylib" "$APP/Contents/Resources/llama/" 2>/dev/null || true; done
  install_name_tool -add_rpath @loader_path "$APP/Contents/Resources/llama/llama-server" 2>/dev/null || true
fi
mkdir -p "$APP/Contents/Resources/packs"; cp Resources/packs/*.json "$APP/Contents/Resources/packs/"
mkdir -p "$APP/Contents/Resources/whisper"
[ -x Resources/whisper/whisper-server ] && cp Resources/whisper/whisper-server "$APP/Contents/Resources/whisper/" || echo "note: run scripts/build-whisper.sh first to bundle the speech engine"
ID=${SIGN_ID:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')}
codesign --force --deep --sign "${ID:--}" "$APP/Contents/Resources/llama/"* "$APP/Contents/Resources/whisper/"* 2>/dev/null || true
codesign --force --deep --sign "${ID:--}" "$APP"
echo "built $APP signed as: ${ID:-ad-hoc}"; du -sh "$APP"
