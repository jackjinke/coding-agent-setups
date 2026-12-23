#!/usr/bin/env bash
set -euo pipefail

if ! command -v omp >/dev/null 2>&1; then
  echo "SKIP: omp CLI not found on PATH"
  exit 0
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/omp-config-sync.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT

export HOME="$tmp/home"
export CODING_AGENT_SETUPS_HOME="$tmp/state"
export XDG_CONFIG_HOME="$tmp/config"
export GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_CONFIG_GLOBAL CODING_AGENT_SETUPS_FLAG_FILE
mkdir -p "$tmp/repo/files/.omp/agent" "$HOME/.omp/agent" "$CODING_AGENT_SETUPS_HOME" "$XDG_CONFIG_HOME"
printf 'INSTALL_SHELL_COMMANDS=0\n' > "$CODING_AGENT_SETUPS_HOME/sync.env"

cd "$tmp/repo"
cp -R "$root/scripts" "$root/.githooks" "$root/.gitignore" .
git init -q
git config user.name 'OMP config test'
git config user.email 'omp-config@example.org'

repo_config="$tmp/repo/files/.omp/agent/config.yml"
home_config="$HOME/.omp/agent/config.yml"
script="$tmp/repo/scripts/sync.sh"

printf 'setupVersion: 3\ntheme:\n  dark: dark-copper\n' > "$repo_config"
git add .
git commit -qm 'Initial test setup'

read_global_json() {
  local file="$1"
  local probe="$tmp/probe"
  rm -rf "$probe"
  mkdir -p "$probe"
  cp "$file" "$probe/config.yml"
  env -u OMP_PROFILE -u PI_PROFILE PI_CODING_AGENT_DIR="$probe" omp config list --scope global --json
}

assert_config() {
  local label="$1"
  local file="$2"
  local check_py="$3"
  local json
  json="$(read_global_json "$file")"
  if ! printf '%s' "$json" | python3 -c "$check_py"; then
    echo "FAIL: $label" >&2
    echo "--- config ---" >&2
    cat "$file" >&2
    echo "--- json ---" >&2
    printf '%s\n' "$json" >&2
    exit 1
  fi
  echo "PASS: $label"
}

run_sync() {
  bash "$script" sync -c >/dev/null
}

run_publish() {
  bash "$script" publish --yes </dev/null >/dev/null
}

# 1. sync preserves local modelRoles + modelPreset while updating modelPresets and all other keys
cat > "$repo_config" <<'EOF'
setupVersion: 3
modelPreset: repo-preset
modelRoles:
  default: repo/default-model
defaultThinkingLevel: medium
enabledModels:
  - "google/*"
disabledProviders:
  - ollama
modelPresets:
  shared:
    modelRoles:
      default: google/gemini-4-neon:high
      smol: deepseek/deepseek-flash:high
    defaultThinkingLevel: high
theme:
  dark: dark-copper
EOF

cat > "$home_config" <<'EOF'
setupVersion: 3
defaultThinkingLevel: low
enabledModels:
  - "anthropic/*"
disabledProviders:
  - claude
modelPreset: "-local preset"
modelRoles:
  default: anthropic/claude-opus-5-6:high
  commit: "@smol"
  designer: null
modelPresets:
  stale:
    modelRoles:
      default: old/model
theme:
  dark: old-theme
EOF

PI_SMOL_MODEL=env/override OMP_PROFILE=nonexistent run_sync
assert_config "sync preserves local modelRoles/modelPreset and syncs everything else" "$home_config" '
import json, sys
d = json.load(sys.stdin)
assert d["modelPreset"]["value"] == "-local preset", d.get("modelPreset")
assert d["modelRoles"]["value"] == {
    "default": "anthropic/claude-opus-5-6:high",
    "commit": "@smol",
    "designer": None,
}, d.get("modelRoles")
assert d["defaultThinkingLevel"]["value"] == "medium"
assert d["enabledModels"]["value"] == ["google/*"]
assert d["disabledProviders"]["value"] == ["ollama"]
assert d["theme.dark"]["value"] == "dark-copper"
assert list(d["modelPresets"]["value"].keys()) == ["shared"]
assert d["modelPresets"]["value"]["shared"]["modelRoles"]["default"] == "google/gemini-4-neon:high"
'

# 2. sync preserves absence of modelPreset when local has only modelRoles
cat > "$home_config" <<'EOF'
setupVersion: 3
modelRoles:
  default: local/only-roles
EOF
run_sync
assert_config "sync keeps modelPreset unset when local only sets modelRoles" "$home_config" '
import json, sys
d = json.load(sys.stdin)
assert "modelPreset" not in d, d.get("modelPreset")
assert d["modelRoles"]["value"] == {"default": "local/only-roles"}
assert list(d["modelPresets"]["value"].keys()) == ["shared"]
'

# 3. sync preserves only modelPreset when local has no modelRoles
cat > "$home_config" <<'EOF'
setupVersion: 3
modelPreset: shared
EOF
run_sync
assert_config "sync keeps modelRoles unset when local only sets modelPreset" "$home_config" '
import json, sys
d = json.load(sys.stdin)
assert d["modelPreset"]["value"] == "shared"
assert "modelRoles" not in d, d.get("modelRoles")
'

# 4. sync on a fresh machine copies repo config.yml as-is (seeding initial modelRoles/modelPreset)
rm -f "$home_config"
run_sync
cmp "$repo_config" "$home_config"
echo "PASS: sync on fresh machine copies repo config.yml as-is"

# 5. publish copies home config.yml as-is without polluting files/.omp/agent
cat > "$home_config" <<'EOF'
setupVersion: 3
modelPreset: re
modelRoles:
  default: local/active-model
  smol: deepseek/deepseek-flash:high
defaultThinkingLevel: high
modelPresets:
  re:
    modelRoles:
      default: deepseek/deepseek-flash:max
      smol: deepseek/deepseek-flash:high
    defaultThinkingLevel: high
theme:
  dark: dark-copper
EOF
run_publish
cmp "$home_config" "$repo_config"
test ! -e "$tmp/repo/files/.omp/agent/agent.db"
test ! -e "$tmp/repo/files/.omp/agent/config.yml.lock"
echo "PASS: publish copies config.yml as-is and leaves no side-effect files"

# 6. without omp on PATH, sync falls back cleanly to plain rsync copy
no_omp_bin="$tmp/no-omp-bin"
mkdir -p "$no_omp_bin"
for cmd in bash env rsync tar mktemp mkdir cp mv rm cat dirname tr awk sed wc grep find git; do
  if cmd_path="$(command -v "$cmd" 2>/dev/null)"; then
    ln -sf "$cmd_path" "$no_omp_bin/$cmd"
  fi
done
cat > "$repo_config" <<'EOF'
setupVersion: 3
theme:
  dark: fallback-theme
EOF
cat > "$home_config" <<'EOF'
setupVersion: 3
modelPreset: local-only
EOF
PATH="$no_omp_bin" bash "$script" sync -c >/dev/null
cmp "$repo_config" "$home_config"
echo "PASS: sync without omp CLI skips local-key merge and falls back to rsync"

echo "PASS: all OMP config sync/publish tests"
