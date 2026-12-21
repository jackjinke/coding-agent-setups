#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/setup-privacy.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" CODING_AGENT_SETUPS_HOME="$tmp/state" GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_CONFIG_GLOBAL CODING_AGENT_SETUPS_FLAG_FILE
mkdir -p "$tmp/repo" "$HOME/.omp/agent" "$CODING_AGENT_SETUPS_HOME"
cd "$tmp/repo"
cp -R "$root/scripts" "$root/.githooks" "$root/.gitignore" .
git init -q
git config user.name 'Setup test'
git config user.email 'setup@example.org'
mkdir -p files/.omp/agent
config=files/.omp/agent/config.yml
printf 'public: https://github.com/example\nloopback: http://127.0.0.1:8317\n' > "$config"
printf 'n\n' | bash scripts/setup.sh >/dev/null
git add .
git commit -qm 'Initial public settings'

blocked() {
  local rule="$1" marker="$2"
  shift 2
  if "$@" >"$tmp/result" 2>&1; then
    echo "Expected rejection: $rule" >&2
    exit 1
  fi
  grep -Fq "$rule" "$tmp/result" || { echo "Missing diagnostic: $rule" >&2; exit 1; }
  if grep -Fq "$marker" "$tmp/result"; then
    echo 'Private content appeared in a diagnostic.' >&2
    exit 1
  fi
}

# Construct synthetic identifiers at runtime; the checks also scan this file.
host=tenant
host+='.unlisted'
prefix=/home
mac=/Users
addr=192.168
addr+='.24.18'
key=sk-
key+=987654321012345678901234
printf 'safe\napi: %s%s:8317/v1\n' 'https://' "$host" > "$config"
git add "$config"
printf 'gateway: https://example.org\n' > "$config"
blocked "$config:2: unapproved host" "$host" git commit -qm 'Must check the index'
git add "$config"
printf 'path: %s/uniqueowner/Projects\n' "$prefix" > "$config"
git commit -qm 'Only the staged content is public'
blocked "$config:1: absolute home path" uniqueowner scripts/check-public-safe.sh
blocked 'absolute home path' uniqueowner git commit --allow-empty -qm "$mac/uniqueowner/project"
blocked 'unapproved host' "$host" git commit --allow-empty -qm "Move gateway to $host:8317"
blocked 'private network address' "$addr" git commit --allow-empty -qm "endpoint $addr"
blocked 'possible credential' "$key" git commit --allow-empty -qm "token: $key"
printf '%s\n' "$host" > "$CODING_AGENT_SETUPS_HOME/privacy.deny"
blocked 'local privacy rule' "$host" git commit --allow-empty -qm "bare subdomain: api.$host"
git commit --allow-empty -qm "Contact owner@$host"
printf 'no credentials here\n' > .env
git add -f .env
blocked 'local-only file' 'no credentials' git commit -qm 'Accidental forced add'
git rm -q --cached .env

printf 'local-only\n' > "$HOME/.omp/agent/private.json"
printf 'local-only\n' > "$HOME/.omp/agent/models.yml"
printf 'public: yes\n' > "$HOME/.omp/agent/config.yml"
bash scripts/sync.sh publish --yes </dev/null > "$tmp/publish.log"
cmp "$config" "$HOME/.omp/agent/config.yml"
test ! -e files/.omp/agent/private.json
test ! -e files/.omp/agent/models.yml
printf 'password: %s\n' "$key" > "$HOME/.omp/agent/config.yml"
blocked 'possible credential' "$key" bash scripts/sync.sh publish --yes </dev/null
printf 'PASS: tracked-only publish, staged content, commit messages, local rules and redaction\n'
