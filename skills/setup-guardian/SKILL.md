---
name: setup-guardian
description: Static health checks for this repo (stale dist, install targets, skill counts, SHA pins, CI gate). Use when changing skills, install, build or workflows.
triggers: [health check, health checks, repo health, dist stale, stale dist, dist fresh, sha pins, pinned shas, action shas, install targets, skill counts, ci gate, setup guardian, guardian]
on_demand: true
version: 0.1.0
allowed-tools: Bash(python3 ${CLAUDE_SKILL_DIR}/scripts/doctor.py *), Bash(python3 scripts/doctor.py *), Bash(python3 skills/setup-guardian/scripts/doctor.py *), Bash(make build), Bash(make validate), Read
---

# Setup Guardian

Cheap static checks for mistake classes that already hit this repo
(whole-`needs` CI gate, typo'd action SHA, bare subprocess `env=` dropping
Windows vars, hand-written skill counts). `reference/lessons.md` is the
registry; `scripts/doctor.py` is the enforcement. Run after any change to
skills, `install.sh`, `scripts/`, or `.github/workflows/`.

## Procedure

1. **Run the doctor and read the report.**

   ```
   python3 skills/setup-guardian/scripts/doctor.py
   ```

   Human lines per check: `[PASS|WARN|FAIL] <name>: <message>`, with a
   `-> <remediation>` hint under each failure. Exit 1 if anything
   fails, 0 otherwise. Use `--check <name>` to run a single check
   (e.g. `--check pinned_shas` after touching a workflow).

2. **Use `--fix` for the safe auto-fixes only.** The doctor rebuilds
   `dist/`, rewrites the README skill count, and regenerates the site
   catalog — the three generated artifacts that must never be
   hand-edited. Everything else (bad SHA pins, broken install targets,
   a wrong CI gate, lock drift, bare `env=`) gets a remediation, not a
   fix, because each needs a human decision.

   ```
   python3 skills/setup-guardian/scripts/doctor.py --fix
   ```

   After a fix run, re-run the doctor and confirm `fixed=True` paths
   are clean before pushing.

3. **`--watch` for scheduled runs.** Prints exactly one JSON object to
   stdout — `{"ok", "failures", "warnings", "checks": [...]}` — and
   exits non-zero on any failure. Nothing else goes to stdout, so it
   is safe to pipe into logs. Example cron entry (adjust the path to
   your checkout):

   ```
   0 9 * * * /usr/bin/python3 /path/to/agentkit/skills/setup-guardian/scripts/doctor.py --watch >> /var/log/agentkit-doctor.log 2>&1
   ```

4. **Stale third-party pins (report only).**

   ```
   python3 scripts/check-external-updates.py
   ```

   Lists pinned external sources with newer upstream commits. Never
   auto-bump: review upstream changes, then update `external/skills.lock.json`
   via `scripts/sync-external.sh` as a deliberate change.

## Check catalog

| Check | What it guards | Auto-fix |
|---|---|---|
| `dist_freshness` | `dist/` matches generated sources (`scripts/build.py --check` clean) | yes — rebuilds via `scripts/build.py` |
| `install_targets` | `install.sh` symlinks exist and point at `dist/`; no stale manifest entries | no — re-run `./install.sh` |
| `skill_count` | README count, `site/assets/skills.json`, and the AGENTS.md table all agree with `skills/` | yes — rewrites README count, regenerates catalog and `dist/` |
| `pinned_shas` | workflow action pins are full SHAs, none on the known-bad list | no — fix the pin, verify via `git ls-remote` |
| `ci_aggregator` | CI success gate compares `v.get("result")`, not whole `needs` objects | no — hand-edit `ci.yml` |
| `external_lock` | `external/skills.lock.json` schema and per-source fields; checkouts match locked SHAs | no — re-run `scripts/sync-external.sh` |
| `subprocess_env` | no bare `env={...}` dicts that drop inherited environment (Windows `SystemRoot`) | no — build from `os.environ` |
| `global_config` | global config files (CLAUDE.md, AGENTS.md, copilot-instructions.md, GEMINI.md) hold no catalog, skill bodies or repo symlinks | report only (warn) — remove pasted content; `./install.sh` migrates legacy links |
| `startup_budget` | per-host always-on tokens of installed AgentKit entries stay within 667 | report only (warn) — `./install.sh --ondemand` |
| `double_listing` | no AgentKit links in `CLAUDE_HOME` while the Claude Code plugin is enabled | report only (warn) — disable the plugin or re-run `./install.sh` |

## Rules

- **Every repeat-mistake class gets a LESSON entry in
  `reference/lessons.md` PLUS a doctor check.** The registry is the
  memory; the doctor is the enforcement. A lesson without a check is a
  hope; a check without a lesson is unexplained.
- **Never hand-write skill counts.** The README count line,
  `site/assets/skills.json`, and the AGENTS.md table are all generated
  from `skills/` — use `make build` or `doctor.py --fix`.
- **Verify new action SHA pins resolve before push.** `git ls-remote
  https://github.com/<owner>/<repo>` must list the pinned commit; add
  any caught typo'd SHAs to `KNOWN_BAD_SHAS` in `doctor.py`.
- **`doctor.py` stays stdlib-only and self-contained.** No
  `scripts.lib` import, no third-party deps — it must run on any
  machine with Python 3, including fresh CI runners.
- **Run the doctor after adding a skill or touching `install.sh`,
  `scripts/build.py`, or `.github/workflows/`.** Then run `make
  build` and `make validate` before pushing.

## Token economy

Run one check (`--check <name>`) when you only touched one area; `--json` for machine parsing; `--fix` once, then `make build` and verify, don't loop.
