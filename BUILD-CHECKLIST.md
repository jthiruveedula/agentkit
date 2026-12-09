# Build checklist: on-demand skills

Tracks the on-demand skills build (gateway tiers G0–G4, tiered skill loading)
scope by scope. Baseline numbers and the audit are in
[docs/on-demand/BASELINE.md](docs/on-demand/BASELINE.md).

No scope is done without a push. Each scope reports its head commit, the
gates run and their results, the tokens measured, what is next, and any
blocker.

## Scopes

| Scope | Title | Status | Evidence or notes |
|---|---|---|---|
| 0 | Baseline + audit | Done, pushed | Harness `56e7287`; `docs/on-demand/baseline.json` and `BASELINE.md` `df43257`. See the [Scope 0 record](#scope-0-record) |
| 1 | Manifest + generator + CI staleness check | Done, pushed | `fd00276` (manifest module and generator), `83ec380` (frontmatter spec, decisions 12–19), `462d48c` (CI verify step, attest job). See the [Scope 1 record](#scope-1-record) |
| 2 | Router + tier loading | Done, pushed | `e2518b1` (router, hook, usage log, one-preload cap, CI selftest step), `e7b9e44` (threshold calibration); decisions 20–27. See the [Scope 2 record](#scope-2-record) |
| 3 | Installer + setup guardian | Done, pushed | `2230207` (guardian checks), `6ec2664` (installer `--ondemand`, manifest gate, `attest`, leak migration), `6ddfdcd` (`install.ps1` parity, Windows CI smoke), `fdde5e2` (wheel installer sync), `72edbfd` (smoke ShellCheck fix). See the [Scope 3 record](#scope-3-record) |
| 4 | Migrate every skill + benchmark | Done, pushed | `33364b3` (Scope 3 merged), `4c317e7` (hooks on install), `2298e60` (G0 measured from a real install), `6ba7222` (golden set and sealed holdout), `e4379eb` (benchmark, gates, short-question promotion), `10d5c65` (46 skills migrated), `ff5f9bd` (CI gates), `5fb4b1a` (evidence pack, `/context` cross-check), `91932b2` (benchmark and router under coverage); decisions 34–43. See the [Scope 4 record](#scope-4-record) |
| 5 | Docs + release | Done, pushed | `f8dfd97` (on-demand default, gateway rules for Copilot, Cursor and Antigravity), `28ff1da` (CI smoke tests), `266d416` (doctor and per-host G0), `eda16c9` (hook repoint on upgrade) and `3cfefcc` (README section, evidence and this record); decisions 44–45. Pull request [#164](https://github.com/jthiruveedula/agentkit/pull/164) merges the branch; its body logs every admin action, the merge, the release and the clean-machine check. See the [Scope 5 record](#scope-5-record) |

## Targets

Budgets come from the Scope 0 baseline (G0 today: 3,338 tokens). Each one is
re-measured with the harness, never asserted.

- [x] G0/G1 startup ≤166 tokens (≥95% cut): 139 tokens on an `--ondemand`
      install, a 95.8% cut (`/context` cross-check: 209 against 4,247, a
      95.1% cut)
- [x] Release floor ≤333 tokens (90% cut): 90–94% releases with an honest
      report; below 90% does not release. Met: 139
- [x] Startup ≤667 tokens (≥80% cut): 139 on the on-demand install, the
      default since `f8dfd97` (decision 44). `--full` reads 2,544 (a 23.8%
      cut)
- [x] Index ≤~50 tokens per skill, loaded on demand for G2 and above, never
      at startup (decision 2; a full index is 2,300 tokens): each skill's
      index line is at most 47 tokens (mean 40.2; all 46 total 1,872). The
      gateway lists no skill; the router reads `skills/manifest.json` in
      code and names at most two SKILL.md files
- [x] At most 1–2 full skills loaded per task, subagent preloads included
      (decision 9): at most 2 per prompt on the golden set and the holdout;
      8 of 12 subagents preload one skill each (max 787 tokens), the
      `validate.py` cap (decision 26)
- [x] G0 prompts load zero skills, and the decision is logged: golden 5/5,
      holdout 4/4, and the installed hooks 5/5 with one log line each
- [x] Routing accuracy ≥95%: golden 98.8% (161 prompts), sealed holdout
      96.8% (62 prompts, scored once)
- [x] Zero full-set loads: 0 on the golden set and the holdout
- [x] Zero golden-set regression: the golden set is new in Scope 4, and
      every CI test cell fails below 95%. Its two misses (`g151`, `g154`,
      multi-skill prompts that load one of their two skills) are in the
      evidence pack

## Gates on every scope's head

- `tsc`
- `vitest`
- Both pytest suites: root (with the CI coverage floor) and prompt-analytics
- Dashboard bundle ≤507,904 B gzip
- Secrets scan (`scripts/validate.py`)
- gitleaks
- CodeQL
- npm audit
- commitlint (no admin exemption)

gitleaks and CodeQL run in the CI workflow, which runs on push only for
`main`. On this branch it is dispatched by hand:
`gh workflow run ci.yml --ref feat/on-demand-skills`. The commitlint job runs
on pull requests only, so until the Scope 5 PR each commit message is checked
by hand against the `@commitlint/config-conventional` rules.

Scope 3 works on `feat/on-demand-installer` and dispatches CI with
`gh workflow run ci.yml --ref feat/on-demand-installer`.

## Scope 0 record

- Commits: `56e7287` (harness) and `df43257` (baseline, audit and this
  checklist). A commit cannot name its own hash, so the hash of the commit
  that closes Scope 0, and the gates run on it, are in the Scope 0 report.
- Tokens (chars // 4, AgentKit-injected text only): G0 is 3,338, the skill
  listing (2,666) plus the subagent listing (671), each rounded down on its
  own. Budgets: ≤166 (95% cut), ≤333 (90% floor), ≤667 (80% cut). A full
  index at 50 tokens per skill is 2,300.
- Admin actions: none.

Gates on `df43257`:

| Gate | Result |
|---|---|
| `scripts/validate.py` (46 skills; includes the secrets scan) | Clean |
| Secrets and PII scan of the diff | Clean |
| `scripts/build.py --check` | 526 files match |
| Root pytest | 357 passed; coverage 74.53% (floor 74%) |
| prompt-analytics pytest | 122 passed, 2 skipped |
| Viz pytest | 17 passed, 1 skipped |
| `tsc` | Pass |
| `vitest` | 468 of 468 passed |
| Dashboard bundle | 490,197 B gzip (limit 507,904) |
| npm audit (root and dashboard) | 0 vulnerabilities |
| ruff check and format | Clean |
| Smoke install and `check_site` | Pass |
| `classify --selftest` | 31 of 31 golden intent cases passed |
| commitlint rules (both commits) | Pass |
| gitleaks, CodeQL | Run in CI on the closing commit; see the Scope 0 report |

## Scope 1 record

- Commits: `fd00276` (manifest module, generator and the committed manifest),
  `83ec380` (frontmatter spec and decisions 12–19) and `462d48c` (CI verify
  step and attest job). The hash of the commit that closes Scope 1, and the
  CI run on it, are in the Scope 1 report.
- Manifest: `skills/manifest.json` lists the 46 skills found at build time.
  Their `tokens_est` values sum to 26,400, the cost of loading every body,
  which the router never does. The whole file is 5,943 tokens; its Tier 0
  fields (name, description, triggers) average 56.7 tokens per skill (max
  78), above the ~50 target until Scope 4 shortens the descriptions.
- Tokens: G0 measured at `462d48c` is 3,338, unchanged from Scope 0. The
  manifest loads on demand and is never injected at startup (decision 2), so
  the cuts land in Scopes 2 and 4.
- Coverage: 74.42% at `462d48c`, 0.11 points below Scope 0. The new module's
  refusal branches are checked by hand (the 32 checks below), not by the
  suite. Headroom over the 74% floor is 0.42 points.
- Packaging: `npm pack` ships `scripts/lib/manifest.py` but not
  `skills/manifest.json`, because `skills/` is not in the package's `files`.
  Whether packages ship the manifest is a Scope 3 call (decision 12).
- Admin actions: see the [admin-action log](#admin-action-log).

Gates on `462d48c`:

| Gate | Result |
|---|---|
| `scripts/validate.py` (46 skills; includes the secrets scan) | Clean |
| Secrets and PII scan of the diff | Clean |
| `scripts/build.py --check` | 527 files match (526 plus the manifest) |
| `scripts/build.py --verify-manifest` | 46 skills verified, also on Python 3.8 |
| Fail-closed and `tokens_est` parity checks (run by hand, not committed) | 32 of 32 passed |
| Root pytest | 357 passed; coverage 74.42% (floor 74%) |
| prompt-analytics pytest | 122 passed, 2 skipped |
| Viz pytest | 17 passed, 1 skipped |
| `tsc` | Pass |
| `vitest` | 468 of 468 passed |
| Dashboard bundle | 490,197 B gzip (limit 507,904) |
| npm audit (root and dashboard) | 0 vulnerabilities |
| ruff check and format | Clean |
| zizmor | No low, medium or high findings; one informational finding in `publish.yml`, also present at the base |
| Smoke install and `check_site` | Pass |
| `classify --selftest` | 31 of 31 golden intent cases passed |
| commitlint rules (all three commits) | Pass |
| CI run 47953848445 (dispatched on `462d48c`) | Pass: lint, the test matrix (Ubuntu, Windows and macOS, Python 3.10–3.13), gitleaks, CodeQL (Python and JavaScript/TypeScript), npm audit, prompt-analytics, packaging and workflow lint. Branch name, commitlint and dependency review run on pull requests only, so they were skipped |
| `attest-manifest` and `gh attestation verify` | Run 47953848445 signed the manifest (SLSA provenance v1, GitHub-hosted runner). It verifies against `refs/heads/feat/on-demand-skills` and is rejected against `refs/heads/main`, as designed |

## Scope 2 record

- Commits: `e2518b1` (router, hook, usage log, one-preload cap and CI
  selftest step) and `e7b9e44` (higher load thresholds and two task verbs).
  The hash of the commit that closes Scope 2, and the CI run on it, are in
  the Scope 2 report.
- Router: `scripts/lib/router.py` (decisions 20–27). Its `hook` command is
  the Claude Code entry point and `gateway` prints the always-on text.
  Wiring both into a machine's config is Scope 3's job.
- Tokens: G0 at `e7b9e44` is 3,338, unchanged from Scope 1. It is the skill
  listing (2,666) plus the subagent listing (671); each part is rounded
  down on its own, so the parts sum to 3,337. Both stay in G0 until the
  Scope 3 installer changes what is injected. The gateway text is 113
  tokens as a template and 138 with the path filled in on the build
  machine (cap 166). The hook adds nothing for G0, G1 or a G2 that matches
  no skill. On the build machine a G2 note naming one skill adds 47 tokens
  and points to a ~442-token body, and a G4 note (the factory line and one
  skill) adds 106. Both carry absolute paths, so their size varies by
  machine.
- Calibration: on 20 tasks that need no skill, thresholds of 4 and 6 loaded
  a skill for 7; 6 and 8 load one for 4. 29 of 48 probe prompts load a
  skill under both. The remaining false loads (scores 6.27–7.66) overlap the
  weakest correct matches (6.05–7.66), and no entry has triggers yet, so
  Scope 4's triggers and golden set settle them. The probes are scratch
  inputs, not the golden set; no accuracy figure is claimed.
- Scope 4 inputs: "remember I prefer pnpm" matches nothing; "Snowflake or
  BigQuery" and "reverse engineer electron bundle" route to G1; "diagram
  architecture of repo" loads `ext-diagrams` where `ext-archify` fits
  better; "use pr-review and chart-design and humanizer" loads two and
  leaves `humanizer` unnamed, because an explicit name needs a slash,
  backticks, a hyphen or an adjacent "skill". 39 skills are over the
  ~50-token index target.
- Preloads: 8 of 12 subagents preload one skill, at most 787 tokens, against
  9 of 12 at 407–2,158 in the baseline.
- Coverage: 74.41% at `e7b9e44`, 0.01 points below Scope 1. Headroom over
  the 74% floor is 0.41 points.
- Admin actions: see the [admin-action log](#admin-action-log).

Hook latency at `e7b9e44`, whole process (Python start-up included), 40
runs per prompt on the build machine. The selftest bounds the in-process
p95 at 40 ms; these whole-process figures are recorded, not gated:

| Lane | Prompt | p95 | Median | Context added |
|---|---|---|---|---|
| G0 | "hi" | 22.5 ms | 21.6 ms | None |
| G0 | "good morning" | 23.2 ms | 21.8 ms | None |
| G1 | "what is RAG?" | 22.3 ms | 21.6 ms | None |
| G2 | A dbt model task | 32.1 ms | 27.0 ms | 47-token note naming a ~442-token body |
| G4 | An orchestration task | 38.2 ms | 27.7 ms | 106-token note |

Gates on `e7b9e44`:

| Gate | Result |
|---|---|
| `scripts/validate.py` (46 skills; includes the secrets scan and the one-preload cap) | Clean |
| Secrets and PII scan of the diff | Clean |
| `scripts/build.py --check` | 527 files match |
| `scripts/build.py --verify-manifest` | 46 skills verified, also on Python 3.8 |
| `scripts/lib/router.py --selftest` | 50 of 50 checks passed, also on Python 3.8; in-process p95 G0 0.00 ms, G2 2.62 ms (bound 40 ms) |
| Hook p95, whole process (measured, not a gate) | 22.3–38.2 ms |
| Root pytest | 357 passed; coverage 74.41% (floor 74%) |
| prompt-analytics pytest | 122 passed, 2 skipped |
| Viz pytest | 17 passed, 1 skipped |
| `tsc` | Pass |
| `vitest` | 468 of 468 passed |
| Dashboard bundle | 490,197 B gzip (limit 507,904) |
| npm audit (root and dashboard) | 0 vulnerabilities |
| ruff check and format | Clean |
| zizmor | No findings (one ignored, 18 suppressed) |
| Smoke install and `check_site` | Pass |
| `classify --selftest` | 31 of 31 golden intent cases passed |
| commitlint rules (both commits) | Pass |
| CI run 48135201470 (dispatched on `e7b9e44`) | Pass on attempt 2: lint, the test matrix (Ubuntu, Windows and macOS, Python 3.10–3.13, each running the router selftest), gitleaks, CodeQL (Python and JavaScript/TypeScript), npm audit, prompt-analytics, packaging and workflow lint. In attempt 1 no hosted runner picked up the macOS Python 3.10 cell (GitHub flagged macOS arm64 capacity limits), so only that cell and the jobs that depend on it were re-run. Branch name, commitlint and dependency review run on pull requests only, so they were skipped |
| `attest-manifest` | Run 48135201470 signed the manifest again; it is unchanged since Scope 1 |

## Scope 3 record

- Commits: `2230207` (setup-guardian checks), `6ec2664` (installer
  `--ondemand`, manifest gate, `attest` and leak migration), `6ddfdcd`
  (`install.ps1` parity and the Windows CI smoke), `fdde5e2` (the wheel's
  `install.sh` kept in sync) and `72edbfd` (ShellCheck fix in the smoke
  test). The hash of the commit that closes Scope 3, and the CI run on it,
  are in the Scope 3 report.
- Mode: `--full` stays the default until Scope 5. `--ondemand` links Tier 0
  only (`on_demand: false`; no skill sets it until Scope 2's gateway), no
  agents and no Antigravity workflows, and writes `index.json` and `home` to
  the state dir (decision 28).
- Tokens: the harness at `72edbfd` reads G0 3,338 for a default full
  install, unchanged. Its per-host bounds (low–high): Claude Code
  3,338–6,855, Copilot and Cursor 0–6,184, Antigravity 0–3,178. An
  on-demand install leaves 0 always-on tokens on every host, and
  `startup_budget` passes. A full install warns against the 667 budget:
  Claude Code 3,338, Copilot 2,666, Cursor 2,666, Antigravity 3,178. The
  owner's machine (an existing full install) reads 3,022 for Claude Code.
  Subagent preloads (9 of 12 agents, max 2,158) belong to Scope 2.
- Speed and network, measured at `72edbfd` with a throwaway HOME and all
  four hosts: `--full` 6.15 s, `--ondemand` 2.19 s, and `--ondemand` under
  `sandbox-exec` with all network denied 2.23 s (exit 0). PATH shims for
  `curl`, `wget`, `gh`, `nc`, `ssh`, `scp`, `pip`, `npm`, `npx` and git's
  network subcommands logged no call.
- Links: a full install makes 46 Claude Code skills and 12 agents, 73
  Copilot entries (46 instructions plus 27 `_<name>/` Tier-2 dirs), 46
  Cursor rules, 46 Antigravity rules and 12 Antigravity workflows. An
  on-demand install makes none until a skill sets `on_demand: false`.
- Coverage: 75.32% at `72edbfd` (floor 74%).
- Packaging: decision 12 is closed. The npm and PyPI packages ship no
  manifest and refuse `--ondemand`; a test keeps the wheel's `install.sh`
  byte-identical to the root one.
- Tests: only existing tests were extended: the smoke install (now with a
  repeat `--ondemand` run), the uninstall test (8 of 8) and the
  setup-guardian suite (27).
- CI: run 47983916981 on `fdde5e2` failed ShellCheck SC2012 in the smoke
  test; `72edbfd` fixed it and run 47984506572 passed.
- Host status (decision 4): Claude Code is confirmed. Copilot's
  `~/.copilot/instructions` is documented for the Copilot CLI, but its
  runtime loading is unverified. Cursor's `~/.cursor/rules` is unverified.
  Antigravity's `~/.gemini/config/rules` is documented;
  `~/.gemini/antigravity/global_workflows` is unverified. Tier 2 is reached
  beside each skill on Claude Code, through the `_<name>/` dirs on Copilot,
  and through the checkout path in `home` on Cursor and Antigravity
  (decision 31). `install.ps1` is verified on Windows in CI only.
- Next: Scope 2 ships the gateway (`on_demand: false`) and the router hook;
  until then an on-demand install links no skill. Scope 4 binds the dist
  and Tier-2 hashes. Scope 5 flips the default and opens the PR.
- Open: `gh attestation verify` against `main` has not run, since no
  main-signed manifest exists yet. The Copilot, Cursor and Antigravity
  runtime paths are unverified. Scope 2 also appends decisions here, so a
  merge conflict in this file is expected; it is resolved at Scope 5.
- Admin actions: see the [admin-action log](#admin-action-log).

Gates on `72edbfd`:

| Gate | Result |
|---|---|
| `scripts/validate.py` (46 skills; includes the secrets scan) | Clean |
| Secrets and PII scan of the branch diff | Clean |
| `scripts/build.py --check` | 527 files match |
| `scripts/build.py --verify-manifest` | 46 skills verified |
| Root pytest | 357 passed; coverage 75.32% (floor 74%) |
| prompt-analytics pytest | 123 passed, 1 skipped |
| Viz pytest | 17 passed, 1 skipped |
| `tsc` | Pass |
| `vitest` | 468 of 468 passed |
| Dashboard bundle | 490,197 B gzip (limit 507,904) |
| npm audit (root and dashboard) | 0 vulnerabilities |
| `npm pack` | Pass |
| ruff check and format | Clean |
| zizmor | No findings (1 ignored, 18 suppressed) |
| Smoke install (POSIX, with a repeat `--ondemand` run) and `check_site` | Pass |
| Install time, all four hosts | `--full` 6.15 s, `--ondemand` 2.19 s, `--ondemand` with network denied 2.23 s (limit 10 s) |
| Network calls on `--ondemand` | 0 |
| Setup guardian on a throwaway HOME | Full install: `startup_budget` warns, the other two pass. On-demand: all pass |
| `classify --selftest` | 31 of 31 golden intent cases passed |
| commitlint rules (all five commits) | Pass |
| CI run 47984506572 (dispatched on `72edbfd`) | Pass: lint (ShellCheck, PowerShell syntax, Markdown links), the test matrix (Ubuntu, Windows and macOS, Python 3.10–3.13) with the Windows on-demand smoke, packaging, npm audit, gitleaks, CodeQL (Python and JavaScript/TypeScript), workflow lint, prompt-analytics and attest. Branch name, commitlint and dependency review run on pull requests only, so they were skipped |

## Scope 4 record

- Commits: `33364b3` (Scope 3 merged in), `4c317e7` (`--ondemand`
  registers the gateway and router hooks, decision 34), `2298e60` (G0 and
  greeting routing measured from a real install), `6ba7222` (golden set and
  sealed holdout), `e4379eb` (benchmark, `gates.yaml`, short-question
  promotion), `10d5c65` (all 46 skills migrated to short descriptions and
  triggers), `ff5f9bd` (CI gates), `5fb4b1a` (evidence pack and `/context`
  cross-check) and `91932b2` (benchmark and router selftest under
  coverage). Two commit bodies were rewrapped for commitlint (decision 43),
  so these hashes replace `9af15f9`, `6d026ad`, `584829c`, `3f16a5b`,
  `64b743f`, `a588c11`, `de4965d`, `39d3f10` and `1b06565`; every tree is
  unchanged. The hash of the commit that closes Scope 4 is in the Scope 4
  report.
- Skills: 46 skills and 12 subagents, counted at run time (decision 3).
  Every description is 25 words or fewer and every on-demand skill has
  triggers; `validate.py` fails either (decision 36). All 46 are
  `on_demand`.
- Tokens: an `--ondemand` install reads G0 139 tokens (the 556-character
  gateway; 0 skills and 0 agents listed) against the 3,338 baseline, a
  95.8% cut: the 95% target (≤166) and the 90% floor (≤333) are both met.
  `--full` reads 2,544 (23.8%). The `/context` cross-check, run with Claude
  Code 2.1.296 and no API call, reads 209 against 4,247 at `1b4a8d9`, a
  95.1% cut; `--full` reads 3,177 (25.2%) (decisions 8 and 41).
- Greetings (release-blocking): "hi", "hello", "thanks", "good morning" and
  "ok" load zero skills and log G0: golden 5/5, holdout 4/4, and the
  installed hooks 5/5 with one log line per prompt.
- Routing: golden 161 prompts, 98.8% (single 138/138, none 12/12, multi
  4/6, greetings 5/5; misses `g151` and `g154`). Sealed holdout, 62
  prompts scored once: 96.8%. False loads: golden 0%, holdout 1.6%.
  Full-set loads: 0. At most 2 skills per prompt. Mean tokens loaded per
  routed prompt: golden 538, holdout 507, against 26,535 for the full set.
  Every prompt routes the same way twice.
- Subagent preloads: 8 of 12 agents, max 787 tokens (decision 26 cap).
- Router latency, p95 in-process: G0 0.00 ms, G2 5.75 ms (limit 40 ms).
- Coverage: 75.93% (floor 74%), with no new test file or test function
  (decision 42).
- Evidence: `docs/on-demand/EVIDENCE.md` and `docs/on-demand/evidence/`.
- Open: the Copilot, Cursor and Antigravity runtime paths are unverified
  (they have no prompt hook; decision 34). Live `/context` counts through
  the API need the owner to sign the CLI in again. `gh attestation verify`
  against `main` has not run. `g151` and `g154` are multi-skill prompts
  that load one of their two skills.
- Admin actions: see the [admin-action log](#admin-action-log).

Gates on `91932b2`:

| Gate | Result |
|---|---|
| `scripts/validate.py` (includes the secrets scan) | 46 skills clean |
| Secrets and PII scan of the branch diff | Clean (the only matches are the public repo slug) |
| `scripts/build.py --check` | `dist/` matches source (527 files) |
| `scripts/build.py --verify-manifest` | 46 skills verified |
| Root pytest | 357 passed; coverage 75.93% (floor 74%) |
| prompt-analytics pytest | 123 passed, 1 skipped |
| Viz pytest | 17 passed, 1 skipped |
| `tsc` | Pass |
| `vitest` | 468 of 468 passed (49 files) |
| Dashboard contrast check | Pass |
| Dashboard bundle | 490,197 B gzip (limit 507,904) |
| npm audit (root and dashboard) | 0 vulnerabilities |
| `npm pack` | Pass |
| ruff check and format | Clean (255 files formatted) |
| zizmor | No findings (1 ignored, 18 suppressed) |
| ShellCheck | Clean |
| `router.py --selftest` | 61 checks passed |
| `benchmark_routing.py --set golden` | 98.8% of 161; every golden gate in `gates.yaml` and the determinism check pass |
| `measure_startup_tokens.py --ondemand` | 139 tokens, a 95.8% cut; greetings 5/5 G0 with 5 log lines |
| Python 3.10: compile, router selftest, benchmark and validate | Pass |
| Smoke install (POSIX, on-demand hooks added and removed) and `check_site` | Pass |
| `classify --selftest` | 31 of 31 golden intent cases passed |
| Conventional-commit rules, hand-checked on all 25 branch commits (config-conventional) | Pass after the decision 43 rewrite |
| CI run 48207906526 (dispatched on `1b06565`, the same tree as `91932b2`) | Pass: lint, workflow lint, the test matrix (Ubuntu, Windows and macOS, Python 3.10–3.13) with the golden benchmark in every cell and the G0 measure on the POSIX cells, packaging, npm audit, gitleaks, CodeQL (Python and JavaScript/TypeScript), prompt-analytics and attest. Branch name, commitlint and dependency review run on pull requests only, so they were skipped |

## Scope 5 record

Commits on `feat/on-demand-skills` after `f17eb1c`:

- `f8dfd97`: on demand becomes the default when the copy can run it, and
  Copilot, Cursor and Antigravity get one `agentkit-gateway` rule each,
  rendered by `router.py gateway --out` (decision 44).
- `28ff1da`: the POSIX and Windows smoke tests cover the gateway rules and
  the flagless default; the nightly install passes `--full`.
- `266d416`: `doctor` counts the gateway rules toward the startup budget,
  and the G0 measure reports each host.
- `eda16c9`: hook commands that ran files inside removed skill links are
  repointed into the clone before an upgrade removes the links
  (decision 45).
- `3cfefcc`: the README section "How skills load (on demand)" with
  the measured tables, the Scope 5 part of
  [EVIDENCE.md](docs/on-demand/EVIDENCE.md) and this record.

Measured at `eda16c9`, with the harness output in
[startup.json](docs/on-demand/evidence/startup.json) and
[golden.json](docs/on-demand/evidence/golden.json):

- A flagless `./install.sh` on a git clone installs on demand. G0 per host:
  Claude Code 139 tokens (a 95.8% cut from 3,338), Copilot 141, Cursor
  142, Antigravity 142. The three hook-less hosts had no measured baseline
  ([BASELINE.md](docs/on-demand/BASELINE.md): 0 to 6,184 tokens,
  unverified), so no cut is claimed for them; each is under the 166-token
  target.
- The five greetings take lane G0, load no skill and are logged.
- The golden set routes as it did at `de4965d` (98.8% of 161). The mean
  tokens loaded moved from 538.2 to 538.5 because `session-insights`
  `SKILL.md` grew by 17 tokens. The sealed holdout was not scored again.
- `router.py --selftest`: 66 checks passed.
- Upgrade from a full install of `1b4a8d9` (release 0.31.0) in a
  throwaway HOME, with the `context-budget` and `session-insights` hooks
  registered from `~/.claude/skills`: global config backed up, three
  gateway rules installed, four hook commands repointed into the clone and
  210 stale entries removed. Every hook command named a file that exists
  and exited 0, before and after the upgrade, and again after a `--full`
  and `--ondemand` round trip.
- CI run 48239588713, dispatched on `28ff1da`, passed, Windows smoke
  included.

Open, reported rather than fixed:

- Copilot, Cursor and Antigravity are not verified to follow the gateway
  rule in a live session; the rule text and its token cost are measured,
  and these hosts log no greeting.
- The `/context` cross-check was taken at `ff5f9bd`; a new one needs the
  owner's CLI sign-in.
- A copy that is not a git clone (npm, PyPI, a zip) installs `--full`
  unless it is checked with `./install.sh attest`.
- The hooks run files from the clone, so moving or deleting the clone
  without `./install.sh uninstall` breaks them.

Gates on `3cfefcc`. The next commit edits only this file; pull request #164
runs CI on the final head.

| Gate | Result |
|---|---|
| `scripts/validate.py` (includes the secrets scan) | 46 skills clean |
| Secrets and PII scan of the branch diff | Clean (the only matches are the public repo slug) |
| `scripts/build.py --check` | `dist/` matches source (527 files) |
| `scripts/build.py --verify-manifest` | 46 skills verified |
| Root pytest | 357 passed; coverage 74.71% (floor 74%) |
| prompt-analytics pytest | 123 passed, 1 skipped |
| Viz pytest | 17 passed, 1 skipped |
| `tsc` | Pass |
| `vitest` | 468 of 468 passed (49 files) |
| Dashboard contrast check | Pass |
| Dashboard bundle | 490,197 B gzip (limit 507,904) |
| npm audit (root and dashboard) | 0 vulnerabilities |
| `npm pack` | Pass |
| ruff check and format | Clean (255 files formatted) |
| zizmor | No findings (1 ignored, 18 suppressed) |
| ShellCheck | Clean |
| `router.py --selftest` | 66 checks passed |
| `benchmark_routing.py --set golden` | 98.8% of 161; every golden gate in `gates.yaml` and the determinism check pass |
| `measure_startup_tokens.py --ondemand` | Claude Code 139 tokens, a 95.8% cut; Copilot 141, Cursor 142 and Antigravity 142, with no cut claimed; greetings 5/5 G0 with 5 log lines |
| Python 3.10: compile, router selftest, benchmark and validate | Pass |
| POSIX smoke install (flagless default, on-demand hooks added and removed, uninstall) and `check_site` | Pass |
| `classify --selftest` | 31 of 31 golden intent cases passed |
| Conventional-commit rules, hand-checked on all 31 branch commits up to `3cfefcc` | Pass; no `!` and no `BREAKING CHANGE` |
| CI run 48247825278 (dispatched on `3cfefcc`) | Pass: lint, workflow lint, the test matrix (Ubuntu, Windows and macOS, Python 3.10–3.13) with the golden benchmark in every cell, packaging, npm audit, gitleaks, CodeQL (Python and JavaScript/TypeScript), prompt-analytics and attest. Branch name, commitlint and dependency review run on pull requests only |

## Review panel

An eight-persona review panel (AI platform, developer experience, security,
product, OSS architecture, evals, performance, docs) is held in the owner's
goal workspace, outside this repo. Its gating fixes feed Scopes 1–5. Security
and evals fixes gate the release. Performance budgets are measured with the
harness, never asserted.

## Admin-action log

Admin actions are logged in the Scope 5 PR body. Scope 0: none. Dispatching
CI needs write access, not admin.

Scope 1, under the owner's delegation. The brief stops for the owner on any
workflow or permission change; the owner delegated that call, so it was not
held:

- `ci.yml`: every test cell runs `build.py --verify-manifest`. A new
  `attest-manifest` job holds `id-token: write` and `attestations: write`,
  scoped to that job alone. It skips runs on release-please branches, and
  `ci-success` needs it.
- `actions/attest` is pinned by commit SHA (v4.2.2).
- `.gitignore`: the `manifest.json` ignore sits with the secret-file
  patterns. A `!skills/manifest.json` exception lets the generated index be
  committed; gitleaks scans it in CI.
- CI was dispatched by hand on `feat/on-demand-skills`, and that run signed
  the branch's manifest. The attestation is public in the Sigstore
  transparency log and bound to the branch ref, so the `refs/heads/main`
  verify command rejects it.

Scope 2, under the same delegation:

- `ci.yml`: a "Router selftest" step runs `scripts/lib/router.py
  --selftest` in every test cell, after the golden intent tests. It adds
  no job, permission, secret or action.
- CI was dispatched by hand on `feat/on-demand-skills` for `e7b9e44` (run
  48135201470, re-run once for a macOS runner that never started) and for
  the commit that closes Scope 2. Each dispatched run signs the branch's
  manifest again, as in Scope 1.

Scope 3, under the same delegation. No admin-only action was needed:

- `ci.yml`: the Windows smoke runs `install.ps1 -OnDemand` twice, then
  `-Full` and `-Uninstall`, with every `*_HOME` in a temp profile. It adds
  no permission, action, secret or expression; zizmor is clean.
- CI was dispatched by hand on `feat/on-demand-installer` (runs 47983916981
  and 47984506572, plus the run on the closing commit). Pushing and
  dispatching need write access, not admin.

Scope 4, under the same delegation. No admin-only action was needed:

- `ci.yml` (`ff5f9bd`): every test cell runs `scripts/benchmark_routing.py
  --set golden`, and the POSIX cells run
  `scripts/measure_startup_tokens.py --ondemand`. It adds two steps to the
  existing test job and no job, permission, secret or action; zizmor is
  clean.
- The branch history was rewritten with `git filter-branch --msg-filter`
  to wrap two commit bodies that broke commitlint's
  `body-max-line-length` (decision 43); every tree is unchanged.
  `feat/on-demand-skills` was force-pushed with `--force-with-lease`
  before any pull request was open.
- CI was dispatched by hand on `feat/on-demand-skills` (run 48207906526 on
  `1b06565`, the same tree as `91932b2`). Pushing, force-pushing a feature
  branch and dispatching need write access, not admin.

Scope 5, under the same delegation:

- `ci.yml` (`28ff1da`): the Windows smoke runs `install.ps1 -Full -Tools`,
  checks that `-OnDemand` writes the three gateway rules and that `-Full`
  and `-Uninstall` remove them, and checks that a flagless run picks on
  demand; `tests/smoke_install.sh` does the same on POSIX. It adds no job,
  permission, secret or action; zizmor is clean.
- `nightly.yml` (`28ff1da`): the nightly install passes `--full`, so it
  keeps covering every linked skill now that on demand is the default.
- CI was dispatched by hand on `feat/on-demand-skills` (runs 48239588713
  on `28ff1da` and 48247825278 on `3cfefcc`). No force-push was needed in
  Scope 5. Pull request
  [#164](https://github.com/jthiruveedula/agentkit/pull/164), its merge
  and the release are logged in the pull request body.

## Decisions

The owner delegated these calls at the close of Scope 0. Each one replaces an
open item from the baseline and gives its reason.

1. **Token metric.** chars // 4 over AgentKit-injected text is the gate
   metric. The targets are ratios on the same metric, so a uniform
   calibration error cancels out. `/context` is a cross-check, not a gate
   (decision 8).
2. **Tier 0 rule.** The always-on set is one gateway entry of at most 166
   tokens. The per-skill index (Scope 1's manifest) loads on demand for G2 and
   above. Per-skill entries and the subagent listing leave the always-on set.
   This replaces the brief's always-on index: a full index is 2,300 tokens,
   which would cut startup by only 31% against a 95% target. Scope 2 picks
   the mechanism.
3. **Skill count.** "28" in the brief means every skill in `skills/`, counted
   at run time (46 skills and 12 subagents at `1b4a8d9`).
4. **Non-Claude hosts.** Scope 3 verifies, host by host, whether Copilot and
   Cursor read their files (inventory rows 8 and 9) and whether Tier-2 files
   are reachable (row 11). Until then both are reported as unverified.
5. **Leak paths.** The Scope 3 installer closes them: the legacy `CLAUDE.md`
   link, `~/AGENTS.md` reaching Claude Code, and the Antigravity install path
   (inventory rows 6, 7 and 10).
6. **Checkpoint bleed.** Handled as a separate bug outside this build. It
   fires only on compact, clear or resume, so it does not change the startup
   baseline.
7. **Coverage.** The CI floor (74%) is never lowered. Headroom at `df43257`
   is 0.53 points (74.53%). Each scope reports coverage at its head, and a
   scope below the floor is not done.
8. **`/context` calibration.** Done in Scope 4 against a live session, as a
   cross-check of decision 1. It ran locally with Claude Code 2.1.296 and no
   API call, since the CLI's sign-in had expired: 209 tokens on-demand
   against 4,247 at `1b4a8d9` (decision 41).
9. **Subagent preloads.** They count against the 1–2 full skills per task,
   per context window (the main session or one spawned subagent). Scope 2
   caps each subagent at one preloaded skill; the rest load on demand.
   Scope 4 measures tokens per spawn.
10. **Plugin marketplace.** Scope 3 keeps one install path per host and
    verifies that no skill is listed twice (inventory row 12).
11. **Listing-budget overflow.** Resolved by decision 2: one entry sits far
    below the cap. Scope 4 checks it live.

Decisions 12–19 were made in Scope 1 under the same delegation.

12. **Manifest schema.** `skills/manifest.json` has one entry per skill with
    the brief's fields (`name`, `description`, `triggers`, `path`,
    `tokens_est`, `version`) plus `on_demand` and the SKILL.md's `sha256`,
    under a `schema` number, a `digest` and a do-not-edit notice. It is
    canonical JSON (sorted keys, two-space indent, UTF-8, a trailing newline,
    no timestamps), so the same sources always give the same bytes. It sits
    at the root of `skills/`, never in `dist/`, so no installer copies it
    into a host's skill folder. Whether packages ship it is a Scope 3 call.
13. **Frontmatter defaults.** `on_demand` defaults to `true` and `triggers`
    to an empty list, so every skill builds without edits. A value of the
    wrong type fails the build. The 25-word trigger-focused description is
    enforced in Scope 4, which migrates every skill's frontmatter; until
    then `validate.py` keeps its 40–500 character rule. Field rules are in
    [docs/on-demand/FRONTMATTER.md](docs/on-demand/FRONTMATTER.md).
14. **`tokens_est`.** chars // 4 of the SKILL.md body, the text that loads
    when the skill is invoked. It equals the harness's `body_tokens` for the
    same skill (decision 1), checked skill by skill on the Scope 1 head.
15. **Staleness.** `build.py` renders the manifest with the rest of the
    generated tree, so the existing `build.py --check` CI step fails when a
    SKILL.md changed without a rebuild. Each entry carries its SKILL.md's
    sha256, so a body edit is caught as well as a frontmatter edit. The skill
    count is never written by hand: it comes from `skills/*/SKILL.md` at
    build time.
16. **Fail closed.** `build.py --verify-manifest`, and `manifest.load()` for
    the Scope 2 router, refuse a manifest that is missing, is not valid JSON,
    has an unknown schema, fails its digest, has a malformed or duplicate
    entry, resolves outside `skills/`, disagrees with a SKILL.md's sha256, or
    lists a different set of skills from the one on disk. The CLI then prints
    the repair command and exits 1. Nothing falls back to loading every
    skill: a refused manifest loads zero skills. The build checks its own
    output the same way, and CI runs the check on every OS in the test
    matrix.
17. **Signed index.** The digest shows the file is intact, not who made it:
    anyone who can edit the file can recompute it. Authenticity comes from a
    Sigstore keyless GitHub artifact attestation. A new `attest-manifest` CI
    job runs after the test job passes and signs `skills/manifest.json` with
    `actions/attest`, pinned by commit SHA. It runs on pushes to `main` and
    on manual dispatches, never on pull requests, so only merged or
    dispatched code is signed. It holds no keys or secrets. Consumers verify
    with `gh attestation verify`, pinning the signing workflow and
    `refs/heads/main`. Runs that `release.yml` dispatches on the
    release-please branch skip the job: that copy is never signed, and a
    failed signature there cannot block the release merge.
18. **Copies from elsewhere.** The Scope 3 installer refuses a manifest from
    outside the local checkout unless its attestation verifies. There is no
    unsigned fallback. A local checkout is checked with `--verify-manifest`
    alone, since its owner can edit the sources anyway.
19. **Router architecture** (the brief's Scope 1 design sign-off; built in
    Scope 2):
    - The gateway classifies the lane on the raw message before any read.
      G0 and G1 load nothing: no manifest, no skill.
    - G2 and above read the manifest through `manifest.load()`. If it is
      refused, the router loads zero skills, says why and prints the repair
      command.
    - Matching reads Tier 0 fields only (name, triggers, description), in
      the brief's order: an explicit name, then the top trigger match, then
      two strong matches (a third only when the user asks). No match loads
      nothing.
    - Candidates rank by score, then by name, so the same message and
      manifest always give the same result.
    - A skill never loads another skill. Cross-skill needs go back through
      the router.
    - Each decision appends one line to a local JSONL usage log: lane,
      skills loaded, their summed `tokens_est`, and a sha256 hash of the
      task. Raw prompt text is never logged.

Decisions 20–27 were made in Scope 2 under the same delegation.

20. **Router module.** `scripts/lib/router.py` is stdlib-only Python 3.8+:
    no model call, no embeddings. It imports `manifest` only for G2 and
    above, so G0 and G1 read no manifest and no skill. Its commands are
    `route "<message>"`, `need "<need>"`, `hook`, `gateway` and
    `--selftest`.
21. **Lanes.** The lane is picked on the raw message, cheapest first:
    - G0: six words or fewer, every one an acknowledgement, with no letters
      left once they are removed. An empty or emoji-only message is G0.
    - G1: nine words or fewer, not shaped like a task and with no task
      verb. A backtick, a `/name`, a hyphenated word or "skill(s)" shapes a
      message.
    - G4: a factory phrase, such as "orchestrate", "fan out", "scope 3",
      "full release" or "whole repo".
    - G2: anything else. A G2 that picks two skills is reported as G3.
    - A message over 16,384 characters routes on its first and last 8,192.
22. **Matching and thresholds.**
    - An explicit name wins first: a `/name`, a backticked name, a
      hyphenated word, or a word next to "skill(s)" that names a skill. At
      most two load (one for `need`), sorted by name; the rest go in an
      "Also named" note.
    - A leading `/command` goes to the host and is never ranked. If it names
      a skill, the hook adds no note, since the host loads that skill
      itself, and the log records the skill. Any other leading command
      loads no skill.
    - Otherwise each skill scores 10 per trigger hit plus an IDF-weighted
      word overlap: name words weigh 2 (`ext`, single letters and stopwords
      skipped), description words 1.
    - The top skill loads at a score of 6 or more. A second loads at 8 or
      more and at least 0.6 of the top score. A third strong match is only
      named, and loading it needs the user's yes.
    - Scores round to six places and ties break by name, so the same message
      and manifest always give the same result.
    - `e7b9e44` raised the thresholds from 4 and 6 and added "remember" and
      "turn" to the task verbs. False loads on 20 tasks that need no skill
      fell from 7 to 4, and the rest overlap the weakest correct matches.
      With no triggers yet, Scope 4 settles them; no accuracy is claimed.
23. **Hook.** `hook` is a `UserPromptSubmit` hook: JSON in on stdin, JSON
    out.
    - It adds nothing for G0, G1, a leading `/name` that names a skill, or
      a G2 message that matches no skill or starts with another host
      command.
    - A G2 or G3 note names the first skill's SKILL.md "before you start"
      and the second "when the task reaches its part", each with its token
      estimate.
    - A G4 note opens with a factory line, even when no skill matches: plan
      first, and give each subagent only its task, its lane context and at
      most one skill, picked with `need`.
    - A refused manifest fails closed in any lane from G2 up: zero skills,
      only a note that says no skill is loaded and names the repair command
      for the user, and a `systemMessage` for the user with the reason (at
      most 200 characters) and the repair command.
    - Any other error prints one line on stderr and exits 0, so a broken
      router never blocks a prompt.
24. **Usage log.** Each decision appends one JSONL line with eight fields:
    `ts`, `v`, `via` (hook, route or need), `lane`, `skills`, `tokens_est`,
    `task_sha256` and `reason`.
    - Path: `AGENTKIT_USAGE_LOG`, else `$AGENTKIT_DATA_DIR/usage.jsonl`,
      else `~/.agentkit/usage.jsonl`.
    - The folder is created 0700 and the file 0600, opened with
      `O_NOFOLLOW` where the OS has it, one write per line. A failed write
      prints a warning and routing goes on.
    - The hash is unsalted, so Scope 4 can join log lines to golden prompts
      and the owner can show that "hi" ran as G0. Short prompts can be
      guessed from it, so the log stays local and owner-only.
25. **Gateway text.** `gateway` prints the one always-on entry (decision 2):
    skills load on demand and none are listed, and a code router reads each
    prompt first; G0 and G1 load no skill, and a bare greeting with nothing
    pending gets a reply of 20 words or fewer with no tools; G2–G4 read only
    the SKILL.md files the router's note names (at most two), once, and no
    note means no skill; a skill never loads another, and mid-task needs go
    through `need`; a third skill needs the user's yes. It is 113 tokens as
    a template and 138 with the path filled in on the build machine (cap
    166). Installing it is Scope 3's job.
26. **Preload cap.** `validate.py` fails any subagent that preloads more
    than one skill (decision 9). `frontend-engineer` keeps
    `frontend-motion-3d` and loads `ext-hallmark` and `ext-seo` on demand;
    `reviewer` keeps `pr-review` and loads `ext-security-audit` on demand;
    `ml-engineer` preloads none and loads `ml-lifecycle` or
    `genai-engineering`, one at a time, when the task needs it. 8 of 12
    subagents now preload one skill each, at most 787 tokens, against 9 of
    12 at 407–2,158 in the baseline.
27. **CI.** Every test cell runs `router.py --selftest` between the golden
    intent tests and the unit tests: 50 checks covering the lanes, ties,
    explicit names, the factory note, fail-closed refusals, hook silence,
    the log's fields, privacy and file mode, the gateway cap, the real
    manifest, and in-process p95 for G0 and G2 (each at most 40 ms). It
    adds no job, permission or secret; the change is in the admin-action
    log.

Decisions 28–33 were made in Scope 3 under the same delegation.


28. **Install mode.** `--ondemand` (`-OnDemand` in `install.ps1`) is opt-in;
    `--full` stays the default until Scope 5. The mode is stored in the
    state dir and reapplied by `upgrade`. On-demand links Tier 0 only
    (`on_demand: false`), with no agents and no Antigravity workflows. It
    copies the verified manifest to `index.json` and writes a `home` file
    holding the checkout path for the router. It makes no network call and
    refuses `--with-external` and `--with-boost`. Superseded in Scope 5 by
    decision 44: on demand is now the default when the copy can run it.
29. **Manifest gate.** In a git checkout the installer runs the
    `--verify-manifest` checks through `python3 -I`. Elsewhere,
    `attested.sha256` must match the manifest's sha256. Only `attest` writes
    that file, after `gh attestation verify` passes with the signing
    workflow, `--source-ref refs/heads/main` and
    `--deny-self-hosted-runners` pinned. There is no unsigned fallback. The
    npm and PyPI packages ship no manifest and refuse `--ondemand`, which
    closes decision 12.
30. **Leak paths and migration.** No mode links `~/AGENTS.md` or the Copilot
    catalog `copilot-instructions.md`. A legacy `CLAUDE.md` link is removed
    and the newest `.bak` restored. Copilot installs to
    `~/.copilot/instructions`, Cursor to `~/.cursor/rules` and Antigravity
    to `~/.gemini/config/rules`, plus
    `~/.gemini/antigravity/global_workflows` in full mode. Migration first
    backs up state files, global config files and stale entries to
    `backups/<UTC time>/`. It removes only recorded entries it still owns,
    keeps edited copies with a warning, and a second run changes nothing.
31. **Tier-2 reachability.** Copilot gets `_<name>/` dirs for the 27 skills
    with Tier-2 files, which its `*.instructions.md` glob cannot match.
    Cursor and Antigravity get none, because nested Markdown might load as
    rules; the router reaches Tier 2 there through `home`.
32. **Plugin and links.** If Claude Code settings enable an `agentkit@*`
    plugin, the installer skips the Claude Code skill links and warns
    (decision 10). The guardian's `double_listing` check catches the rest.
33. **Guardian.** Three report-only checks: `global_config` (the catalog or
    skill bodies in global config), `startup_budget` (always-on tokens per
    host over 667) and `double_listing`. They never rewrite files, and
    `--fix` leaves them alone.

Decisions 34 onward were made in Scope 4 under the same delegation.

34. **Hook wiring.** On-demand Claude Code lists no skills, so `--ondemand`
    (`-OnDemand`) registers two hooks in `~/.claude/settings.json`:
    `SessionStart` runs `router.py gateway` (no matcher, so startup, resume,
    clear and compact all get Tier 0) and `UserPromptSubmit` runs
    `router.py hook`. `router.py hooks add|remove|check` owns the edit: it is
    idempotent, writes atomically, backs a changed file up to
    `backups/<UTC time>/` and refuses a file it cannot parse. The gate runs
    `check` before anything is linked. An entry is agentkit's when its
    command runs `scripts/lib/router.py gateway|hook`, so a moved clone's
    entries are replaced, not duplicated. `--full` and uninstall remove
    them; a settings file the installer created is left as `{}` rather than
    deleted. POSIX hooks run `python3`; Windows pins the absolute python the
    gate verified. Copilot, Cursor and Antigravity have no prompt hook:
    giving them a route is a Scope 5 prerequisite before on-demand becomes
    the default.
35. **Name weight.** A skill-name word scores 1.5, not 2.0, so a lone name
    word such as "setup" or "loop" no longer loads a skill; a trigger phrase
    (10.0) still does.
36. **Short frontmatter.** `validate.py` fails a description over 25 words
    and an `on_demand` skill with no triggers; `FRONTMATTER.md` documents
    both. All 46 skills were rewritten to pass.
37. **Short-question promotion.** A G1 prompt loads one skill only on a
    trigger-phrase match; a manifest refusal loads nothing.
38. **Benchmark.** `golden.jsonl` holds 161 prompts (138 single-skill, 12
    no-skill, 6 multi-skill, 5 greetings). `holdout.jsonl` holds 62 prompts
    sealed by sha256: scored once, never read or tuned against. Every
    prompt routes twice to prove determinism. `gates.yaml` sets golden
    ≥95%, holdout ≥90%, false loads ≤5%, zero full-set loads, ≤2 skills per
    task and every greeting G0.
39. **Variant B rejected.** Variant B counted a second skill with its own
    trigger hit as strong, so a multi-skill prompt would load both. It
    regressed the single-skill rows `g014`, `g056` and `g122`, so it was
    dropped and multi-skill stays at 4 of 6.
40. **CI gates.** Every test cell runs the golden benchmark. The G0 measure
    installs `--ondemand` into a throwaway HOME with bash, so only the POSIX
    cells run it.
41. **`/context` run.** It ran locally with Claude Code 2.1.296 and no API
    call because the CLI's sign-in had expired. Signing in again is the
    owner's action, so live API counts stay open.
42. **Coverage.** The router and benchmark pulled root coverage under the
    74% floor. The existing golden wrapper test now also scores the golden
    set and runs the router selftest in-process (75.93%). No test file or
    test function was added, and the floor is unchanged.
43. **Commit-message rewrite.** `3f16a5b` and `9af15f9` had one-line bodies
    of 175 and 163 characters, over commitlint's 100-character
    `body-max-line-length`, which CI checks only on pull requests.
    `git filter-branch --msg-filter` rewrapped them at 72 columns before any
    pull request was open. Every tree is unchanged; the nine Scope 4 hashes
    changed: `9af15f9` → `33364b3`, `6d026ad` → `4c317e7`, `584829c` →
    `2298e60`, `3f16a5b` → `6ba7222`, `64b743f` → `e4379eb`, `a588c11` →
    `10d5c65`, `de4965d` → `ff5f9bd`, `39d3f10` → `5fb4b1a` and `1b06565` →
    `91932b2`. The evidence JSON files keep `de4965d`, the hash they were
    measured at.

Decisions 44 onward were made in Scope 5 under the same delegation.

44. **Default and gateway rules.** With no flag and no saved mode,
    `install.sh` and `install.ps1` pick on demand when the copy can run it:
    a git clone or an attested copy, Python, a manifest that verifies, and
    no `--with-external` or `--with-boost`. Otherwise they fall back to
    `--full` with a warning that says why; an explicit `--ondemand` still
    exits 1. Copilot, Cursor and Antigravity have no prompt hook, so on
    demand writes one always-on `agentkit-gateway` rule per host, rendered
    by `router.py gateway --out`. It tells the model to run
    `router.py need "<task>"` and read at most the two `SKILL.md` files it
    names. Uninstall and mode switches treat the rule as AgentKit's only
    when it matches a fresh render. `doctor` counts the rule toward the
    startup budget, and the G0 measure reports each host. This supersedes
    the opt-in default of decision 28.
45. **Hook paths on upgrade.** A full install linked skills into
    `~/.claude/skills`, and the README registered the `context-budget`
    hooks from there. The on-demand upgrade removed those links, so the
    hooks exited 2 and `UserPromptSubmit` blocked every prompt.
    `router.py hooks repoint SETTINGS OLD NEW` rewrites hook and
    `statusLine` commands that run a file under OLD (or its `~` and `$HOME`
    forms) to NEW, with a backup; it refuses relative paths and quote
    conflicts. Both installers repoint before they remove a stale link, and
    keep the link with a warning if the repoint fails. The `context-budget`
    and `session-insights` hook installers write real paths, and Windows
    path comparison ignores case. The `session-insights` cron example no
    longer assumes `~/.claude/skills`.
