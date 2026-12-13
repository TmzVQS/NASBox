#!/bin/bash
# Installs NASBox.app into /Applications.
set -euo pipefail
cd "$(dirname "$0")"

./build.sh

echo "▸ Installation dans /Applications…"
rm -rf "/Applications/NASBox.app"
cp -R dist/NASBox.app "/Applications/NASBox.app"

echo "✓ Installé. Ouvrez-le depuis le Launchpad ou :"
echo "  open /Applications/NASBox.app"
