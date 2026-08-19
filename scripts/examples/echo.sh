#!/usr/bin/env bash
# Example script for script-api. Echoes args and optional GREETING env.
set -euo pipefail

greeting="${GREETING:-hello}"
echo "${greeting} from $(hostname -s) at $(date -Is)"
if [[ $# -gt 0 ]]; then
  printf 'args:'
  printf ' %q' "$@"
  printf '\n'
fi
