#!/usr/bin/env bash
# Backward-compatible user-space installer; delegates to top-level install.sh --user-only.

set -eu
SCRIPT_PATH="$0"
if [ -n "${BASH_SOURCE:-}" ]; then
  SCRIPT_PATH="${BASH_SOURCE[0]}"
fi
SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_PATH")" 2>/dev/null && pwd || true)"

if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/../install.sh" ]; then
  exec bash "$SCRIPT_DIR/../install.sh" --user-only "$@"
fi

exec bash "$HOME/.vim/install.sh" --user-only "$@"
