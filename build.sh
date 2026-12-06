#!/bin/bash
# Build dist/<id>-<version>.plasmoid (a zip of package/) for the KDE Store / GitHub releases.
set -euo pipefail
cd "$(dirname "$0")"
id=$(python3 -c 'import json;print(json.load(open("package/metadata.json"))["KPlugin"]["Id"])')
ver=$(python3 -c 'import json;print(json.load(open("package/metadata.json"))["KPlugin"]["Version"])')
mkdir -p dist
out="dist/$id-$ver.plasmoid"
rm -f "$out"
(cd package && zip -qr "../$out" . -x '*.swp' '*~')
echo "$out"
