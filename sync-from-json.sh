#!/bin/bash
set -euo pipefail

ALCHEMY_BIN="$HOME/Applications/WebApp Alchemy.app/Contents/MacOS/WebAppAlchemy"
if [[ ! -x "$ALCHEMY_BIN" ]]; then
    echo "WebApp Alchemy not installed. Run build-studio.sh first." >&2
    exit 1
fi

exec "$ALCHEMY_BIN" --sync
