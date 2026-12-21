# Coding Agent Setups

Public-safe source files for my coding agent setup.

This repo tracks generic shared skills/setup and OMP configuration. It does not
track OAuth files, API keys, histories, caches, logs, local databases, browser
profiles, or other machine-specific runtime state.

## Bootstrap

Setup from anywhere:

```bash
bash -c "$(curl -fsSL https://github.com/jackjinke/coding-agent-setups/raw/main/scripts/setup.sh)"
```

Setup is interactive and installs the `coding-agent-setups` shell command.
Machine-local state is written to:

```text
~/.coding-agent-setups/sync.env
```

The repo checkout lives under:

```text
~/.coding-agent-setups/source
```

Backups and managed upstream checkouts also stay under `~/.coding-agent-setups/`.

If shell commands are enabled, setup installs:

```text
coding-agent-setups
```

## Use

Sync skills, OMP configuration and the CLIProxyAPI provider plugin to this machine:

```bash
coding-agent-setups sync
```

Sync only checked-in config files, skipping dependency and upstream installers:

```bash
coding-agent-setups sync --config-only # or -c
```

When `omp` is on `PATH`, a full sync installs
[`omp-cliproxyapi-provider`](https://github.com/jackjinke/omp-cliproxyapi-provider)
from GitHub. Later syncs run `omp plugin upgrade omp-cliproxyapi-provider`,
preserving its enabled state. If OMP is missing, install it and rerun `sync`.
`--config-only` and `CODING_AGENT_SETUPS_SKIP_MANAGED_SOURCES=1` skip plugin changes.

Set `CLIPROXYAPI_API_KEY` in `~/.omp/agent/.env` and, for gateways other than
`http://127.0.0.1:8317`, set `CLIPROXYAPI_BASE_URL` to the gateway root.
Restart OMP after setup. Avoid overlapping provider entries in `models.yml`.
Sync and publish leave `.env`, `models.yml` and `cliproxyapi.yml` local to the machine.

Generic / shared installs reusable skills into `~/.agents/skills`; compatible
harnesses discover them there. If the Impeccable installer fails, sync warns and
keeps any existing install.

OMP syncs `~/.omp/agent/` including `~/.omp/agent/extensions/impeccable.ts`,
which runs Impeccable's design hook after OMP `edit`/`write` calls and at
session stop. It applies to every project; turn it off for one project by
running `~/.agents/skills/impeccable/scripts/impeccable hooks off` there, or
everywhere with `IMPECCABLE_HOOK_DISABLED=1`. Hook state lives under
`~/.impeccable/hook-state` instead of each project.

Publish local OMP configuration changes back into the repo:

```bash
coding-agent-setups publish
```

Re-run setup:

```bash
coding-agent-setups setup
```

Restore from a sync backup:

```bash
coding-agent-setups restore
```

If shell commands were not enabled, use the repo-local entrypoint:

```bash
bash ~/.coding-agent-setups/source/scripts/coding-agent-setups.sh sync
```

## Notes

- `coding-agent-setups sync` and `coding-agent-setups publish` fetch
  `origin/main` and hard-reset the source checkout before running, so commands
  use the latest tracked scripts.
- Before syncing, `sync` saves existing targets (including managed skills on
  full sync) and common config files under `~/.agents`, `~/.pi/agent` and
  `~/.omp/agent`. This includes YAML, JSON, CFG, TOML, Markdown and `.env`
  files, but not `~/.local/bin`, caches or session data. Keep these archives
  private. The latest three backups stay in `~/.coding-agent-setups/backups/`.
- `restore` overwrites archived paths only. It does not remove newly created
  files or clear directories, including when restoring older backups.
- `publish` runs the secret check, lists changed files, and can commit/push.
- API keys stay in local env files. Tracked config should reference env vars.

Before pushing manually:

```bash
bash scripts/check-public-safe.sh
```
