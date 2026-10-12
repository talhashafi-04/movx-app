#!/usr/bin/env bash
# Assemble a ready-to-push Hugging Face Space (Docker) in $1 (default ./space):
# server code + the app's models + the Flutter web build.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
app=$here/../movx_app
out=${1:-$here/space}
(cd "$app" && flutter build web --release --no-web-resources-cdn)
rm -rf "$out" && mkdir -p "$out"
cp "$here"/{server.py,movx_pipeline.py,requirements.txt,Dockerfile} "$out"/
cp "$here"/space_README.md "$out"/README.md
cp -r "$app"/android/app/src/main/assets/models "$out"/models
cp -r "$app"/build/web "$out"/web
printf '*.tflite filter=lfs diff=lfs merge=lfs -text\n*.bin filter=lfs diff=lfs merge=lfs -text\n*.wasm filter=lfs diff=lfs merge=lfs -text\n' > "$out"/.gitattributes
echo "Space ready in $out"
