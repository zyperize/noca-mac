#!/bin/bash
# Build, put NOCA Mac in /Applications and leave a shortcut on the Desktop.
# Set NOCA_SIGN to a signing identity so macOS permissions survive rebuilds.
set -eu
cd "$(dirname "$0")/.."
bash mac-local/Swift/build.sh
rm -rf "/Applications/NOCA Mac.app"
ditto "NOCA Mac.app" "/Applications/NOCA Mac.app"
ln -sfn "/Applications/NOCA Mac.app" "$HOME/Desktop/NOCA Mac"
rm -rf "NOCA Mac.app"
echo "Installed: /Applications/NOCA Mac.app (shortcut on your Desktop)"
