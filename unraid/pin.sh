#!/usr/bin/env bash
# Points the Unraid files at one exact image. Usage: unraid/pin.sh 0.1.1 sha256:<64 characters>
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$2" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "usage: pin.sh <version> <digest>"; exit 1; }
sed -i -E "s/notenest@sha256:[0-9a-f]{64}/notenest@$2/" notenest-unraid.xml unraid/compose.yaml unraid/manifest.json
sed -i -E "s/^# NoteNest [0-9.]+[0-9]\./# NoteNest $1./" unraid/compose.yaml
sed -i -E "s/(\"version\": \")[0-9.]+\"/\1$1\"/" unraid/manifest.json
