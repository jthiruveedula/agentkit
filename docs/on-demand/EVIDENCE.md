# On-demand skills: evidence (Scopes 4 and 5)

Scope 4 measured at `ff5f9bd` on `feat/on-demand-skills`, which was `de4965d`
before the commit-message rewrite of
[decision 43](../../BUILD-CHECKLIST.md#decisions); the tree is unchanged.
`holdout.json` keeps `de4965d`, the hash it was scored at, and was not
scored again. Scope 5 re-measured `startup.json` and `golden.json` at
`eda16c9`, after on-demand became the default install. The `/context`
cross-check was taken at `ff5f9bd`. Gate values come from
[`gates.yaml`](gates.yaml). Tokens are chars // 4 of the text AgentKit puts
in front of the model ([decision 1](../../BUILD-CHECKLIST.md#decisions));
[BASELINE.md](BASELINE.md) defines the method and the 3,338-token baseline.

## Headline

| Measure | Result | Gate | File |
|---|---|---|---|
| Startup tokens, default on-demand install, Claude Code (G0) | 139, a 95.8% cut from 3,338 | target <= 166, floor <= 333 | [startup.json](evidence/startup.json) |
| Startup tokens, Copilot / Cursor / Antigravity gateway rule (G0) | 141 / 142 / 142; no measured baseline, so no cut claimed | target <= 166, floor <= 333 | [startup.json](evidence/startup.json) |
| Startup tokens, `--full` install | 2,544, a 23.8% cut | none | [startup.json](evidence/startup.json) |
| Golden routing accuracy, 161 prompts | 98.8% | >= 95% | [golden.json](evidence/golden.json) |
| Sealed holdout accuracy, 62 prompts, scored once | 96.8% | >= 90% | [holdout.json](evidence/holdout.json) |
| Greetings that load zero skills | golden 5/5, holdout 4/4, installed hooks 5/5 | 100%, release-blocking | all three |
| False loads | golden 0%, holdout 1.6% | <= 5% | golden, holdout |
| Full-set loads | 0 | 0 | golden, holdout |
| Most skills loaded for one prompt | 2 | <= 2 | golden, holdout |
| Mean tokens loaded per routed prompt | golden 538.5 (full set 26,552), holdout 507 (full set 26,535 at `de4965d`) | none | golden, holdout |
| `/context` cross-check | 209 vs 4,247, a 95.1% cut | not a gate | [context_crosscheck.json](evidence/context_crosscheck.json) |

## Misses, reported as measured

- Golden: `g151` and `g154`, both two-skill prompts where one of the two
  skills was not loaded. Multi-skill accuracy is 4/6; single is 138/138 and
  none is 12/12.
- Holdout: one no-skill prompt loaded a skill (the 1.6% false-load rate) and
  one two-skill prompt did not get its expected pair. The holdout file stays
  sealed: it was scored once and its rows were not read or tuned against.
  Its sha256 is pinned in `gates.yaml`.

## Greeting rule, end to end

`hi`, `hello`, `thanks`, `good morning` and `ok` load no skill and each is
logged:

- The router never reads the manifest for a G0 greeting.
- `measure_startup_tokens.py --ondemand` installs into a throwaway HOME, runs
  the installed hooks, and requires 0 bytes of output plus a `via=hook`,
  `lane=G0`, `skills=[]` log record for each greeting.
- Claude Code 2.1.296 ran the installed hooks for a real `hi` and logged
  `G0`, `skills=[]`. A routed review prompt logged `G2`, `pr-review`.

## `/context` cross-check

Claude Code's `/context` estimate runs about 1.25 times chars // 4 on skill
and agent listings, and 1.5 times on the on-demand SessionStart text. The cut
holds under both measures:

| Install | `/context` | chars // 4 |
|---|---|---|
| Baseline `1b4a8d9`, full | 4,247 | 3,338 |
| `ff5f9bd`, `--full` | 3,177 (25.2% cut) | 2,544 (23.8% cut) |
| `ff5f9bd`, `--ondemand` | 209 (95.1% cut) | 139 (95.8% cut) |

Limits: `/context` ran locally with no API call, so these are Claude Code's
estimates, not API token counts. Live API counts were not taken because the
CLI's OAuth session had expired; re-login is an owner action. With the
on-demand install, Claude Code's init event lists only its own 19 skills and
7 agents, the same as an empty project.

## Scope 5: default install and upgrade

- A flagless `./install.sh` on a git clone with no saved mode installs on
  demand: 0 skills and 0 agents linked, the two Claude Code hooks, and one
  `agentkit-gateway` rule each for Copilot, Cursor and Antigravity. G0 per
  host: Claude Code 139, Copilot 141, Cursor 142, Antigravity 142 tokens
  (gateway rules of 566, 570 and 571 characters). The three hook-less
  hosts had no measured baseline ([BASELINE.md](BASELINE.md) puts each
  between 0 and 6,184 tokens, unverified), so no cut is claimed for them.
  `hi`, `hello`, `thanks`, `good morning` and `ok` each ran the hook, took
  lane G0 and loaded no skill ([startup.json](evidence/startup.json)).
- Upgrade from a full install of `1b4a8d9` (release 0.31.0) to `eda16c9`,
  default mode, in a throwaway HOME, with the `context-budget` hooks and
  the `session-insights` nudge hook registered from `~/.claude/skills` as
  the README then said. The installer backed global config up under
  `~/.local/state/agentkit/backups/`, installed the three gateway rules,
  repointed the 3 `context-budget` hook commands and the 1 nudge hook
  command to the same files in the clone, then removed 210 stale entries.
  Every hook command named a file that exists and exited 0, before (4
  commands) and after (6, with the router's two) the upgrade.
- Round trip on the same HOME: `--full` removed 5 stale entries, and the
  `context-budget` installer, run again from a full-mode link, wrote the
  realpath in the clone. `--ondemand` then removed 235 stale entries and
  installed the three gateway rules again; no repoint was needed. The
  final check passed on all 6 commands.
- The golden set routed the same at `eda16c9` as at `de4965d`. Only the
  token totals moved: the full set from 26,535 to 26,552 and the mean
  loaded from 538.2 to 538.5, because `session-insights/SKILL.md` grew by
  17 tokens (its cron example no longer assumes `~/.claude/skills`). The
  holdout was not scored again.

## Reproduce

```bash
python scripts/benchmark_routing.py --set golden --json
python scripts/measure_startup_tokens.py --ondemand --json
```

The holdout run (`--set holdout`) is for release scoring only; do not tune
against it.
