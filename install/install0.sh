#!/usr/bin/env bash
# Backward-compatible entrypoint; delegates to top-level install.sh.
#
# Full install:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/XezXey/vim/master/install.sh)"

set -eu
SCRIPT_PATH="$0"
if [ -n "${BASH_SOURCE:-}" ]; then
  SCRIPT_PATH="${BASH_SOURCE[0]}"
fi
SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_PATH")" 2>/dev/null && pwd || true)"

if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/../install.sh" ]; then
  exec bash "$SCRIPT_DIR/../install.sh" "$@"
fi

exec bash -c "$(curl -fsSL https://raw.githubusercontent.com/XezXey/vim/refs/heads/master/install.sh)" -- "$@"
