#!/bin/bash
# One-command install for NOCA Mac. Apple Silicon + macOS 14+ required.
set -eu
cd "$(dirname "$0")"

[ "$(uname -m)" = arm64 ] || { echo "NOCA Mac needs an Apple Silicon Mac (M1 or newer)."; exit 1; }
command -v swiftc >/dev/null || { echo "Install Xcode Command Line Tools first:  xcode-select --install"; exit 1; }
PY=$(command -v python3.13 || command -v python3.12) || { echo "Python 3.12+ is required (brew install python@3.12)."; exit 1; }

echo "1/5 Fetching NVIDIA NOCA controllers (Apache-2.0)…"
[ -d upstream ] || NOCA_SHA=532a0fc983640b6540d47e6d6e0007792c27620c   # pinned: reviewed controllers
git clone https://github.com/NVIDIA/NOCA.git upstream && git -C upstream checkout -q "$NOCA_SHA"
[ -e controllers ] || ln -s upstream/controllers controllers

echo "2/5 Creating Python environment…"
"$PY" -m venv mac-local/.venv
mac-local/.venv/bin/pip install -q --upgrade pip
mac-local/.venv/bin/pip install -q -r mac-local/requirements.lock

echo "3/5 Downloading models (about 1.2 GB, once)…"
HF_HUB_OFFLINE=0 mac-local/.venv/bin/python - <<'PYEOF'
from huggingface_hub import snapshot_download
snapshot_download("mlx-community/Qwen3-1.7B-4bit")  # ponytail: unpinned revision; pin a commit hash for reproducible installs
snapshot_download("Systran/faster-whisper-tiny.en")
PYEOF

echo "4/5 Building the app…"
bash mac-local/Swift/build.sh

echo "5/5 Checking the model is alive…"
mac-local/.venv/bin/python mac-local/assistant.py --health

echo
echo "Done. Open it with:  open \"NOCA Mac.app\""
echo "A short walkthrough appears on first launch."
