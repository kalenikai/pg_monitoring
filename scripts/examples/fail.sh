#!/usr/bin/env bash
# Demo failure path: exits non-zero unless FORCE_OK=1.
set -euo pipefail

if [[ "${FORCE_OK:-0}" == "1" ]]; then
  echo "ok"
  exit 0
fi

echo "intentional failure" >&2
exit 2
