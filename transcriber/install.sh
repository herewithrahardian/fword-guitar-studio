#!/usr/bin/env bash
# Installs the transcriber into ./.venv. Usage: ./install.sh [--with-demucs]
set -euo pipefail
cd "$(dirname "$0")"
PY=${PYTHON:-python3.12}
"$PY" -m venv .venv
. .venv/bin/activate
pip install --upgrade pip
pip install -r requirements.txt
pip install --no-deps basic-pitch==0.4.0
if [[ "${1:-}" == "--with-demucs" ]]; then
  pip install torch torchaudio --index-url https://download.pytorch.org/whl/cpu
  pip install -r requirements-demucs.txt
fi
echo "Installed. Start with: .venv/bin/python -m fword_transcriber.server"
