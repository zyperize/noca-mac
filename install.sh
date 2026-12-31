#!/bin/bash
# One-command install for NOCA Mac. Apple Silicon + macOS 15+ required.
set -eu
cd "$(dirname "$0")"

[ "$(uname -m)" = arm64 ] || { echo "NOCA Mac needs an Apple Silicon Mac (M1 or newer)."; exit 1; }
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || { echo "NOCA Mac needs macOS 15 or newer."; exit 1; }
command -v swiftc >/dev/null || { echo "Install Xcode Command Line Tools first:  xcode-select --install"; exit 1; }
PY=$(command -v python3.13 || command -v python3.12) || { echo "Python 3.12 or 3.13 is required (brew install python@3.12)."; exit 1; }

echo "1/4 Fetching NVIDIA NOCA controllers (Apache-2.0)…"
NOCA_SHA=532a0fc983640b6540d47e6d6e0007792c27620c   # pinned: reviewed controllers
[ -d upstream ] || git clone https://github.com/NVIDIA/NOCA.git upstream
# The pinned commit is no longer on an upstream branch, so ask for it by name before checking it out.
git -C upstream cat-file -e "$NOCA_SHA^{commit}" 2>/dev/null || git -C upstream fetch -q origin "$NOCA_SHA"
git -C upstream checkout -q "$NOCA_SHA"
[ -e controllers ] || ln -s upstream/controllers controllers

echo "2/4 Creating Python environment…"
"$PY" -m venv mac-local/.venv
mac-local/.venv/bin/pip install -q --disable-pip-version-check --require-hashes --only-binary :all: -r mac-local/requirements.lock

echo "3/4 Downloading models (about 1.2 GB, once)…"
mac-local/.venv/bin/python mac-local/assistant.py --download   # pinned revisions; also proves the model runs

echo "4/4 Building the app…"
bash mac-local/Swift/build.sh

echo
echo "Done. Open it with:  open \"NOCA Mac.app\""
echo "A short walkthrough appears on first launch."
