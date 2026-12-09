# On-demand skills: Scope 4 evidence

Measured at `ff5f9bd` on `feat/on-demand-skills`, which was `de4965d` before
the commit-message rewrite of [decision 43](../../BUILD-CHECKLIST.md#decisions).
The tree is unchanged; the JSON files in `evidence/` keep `de4965d`, the
hash they were measured at. Gate values come from
[`gates.yaml`](gates.yaml). Tokens are chars // 4 of the text AgentKit puts
in front of the model ([decision 1](../../BUILD-CHECKLIST.md#decisions));
[BASELINE.md](BASELINE.md) defines the method and the 3,338-token baseline.

## Headline

| Measure | Result | Gate | File |
|---|---|---|---|
| Startup tokens, `--ondemand` install (G0) | 139, a 95.8% cut from 3,338 | target <= 166, floor <= 333 | [startup.json](evidence/startup.json) |
| Startup tokens, `--full` install | 2,544, a 23.8% cut | none | [startup.json](evidence/startup.json) |
| Golden routing accuracy, 161 prompts | 98.8% | >= 95% | [golden.json](evidence/golden.json) |
| Sealed holdout accuracy, 62 prompts, scored once | 96.8% | >= 90% | [holdout.json](evidence/holdout.json) |
| Greetings that load zero skills | golden 5/5, holdout 4/4, installed hooks 5/5 | 100%, release-blocking | all three |
| False loads | golden 0%, holdout 1.6% | <= 5% | golden, holdout |
| Full-set loads | 0 | 0 | golden, holdout |
| Most skills loaded for one prompt | 2 | <= 2 | golden, holdout |
| Mean tokens loaded per routed prompt | golden 538, holdout 507 (full set: 26,535) | none | golden, holdout |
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

## Reproduce

```bash
python scripts/benchmark_routing.py --set golden --json
python scripts/measure_startup_tokens.py --ondemand --json
```

The holdout run (`--set holdout`) is for release scoring only; do not tune
against it.
