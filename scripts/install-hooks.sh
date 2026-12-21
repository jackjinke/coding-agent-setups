#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
if ! command -v python3 >/dev/null 2>&1; then
  echo 'Python 3 is required for the privacy checks.' >&2
  exit 1
fi
for hook in pre-commit commit-msg; do
  if [[ ! -x ".githooks/$hook" ]]; then
    echo "Missing executable .githooks/$hook" >&2
    exit 1
  fi
done

# A different hooksPath or executable hooks may belong to another tool.
if existing="$(git config --get core.hooksPath)"; then
  if [[ "$existing" == .githooks ]]; then
    exit 0
  fi
  echo 'Existing core.hooksPath left intact. Integrate .githooks manually.' >&2
  exit 1
fi
for hook in "$(git rev-parse --git-path hooks)"/*; do
  if [[ -f "$hook" && -x "$hook" && "$hook" != *.sample ]]; then
    echo 'Existing Git hooks left intact. Integrate .githooks manually.' >&2
    exit 1
  fi
done
git config --local core.hooksPath .githooks
