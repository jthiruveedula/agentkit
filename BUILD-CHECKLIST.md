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
| 1 | Manifest + generator + CI staleness check | Not started | Unblocked by decision 2: the manifest is the on-demand index, never an always-on listing |
| 2 | Router + tier loading | Not started | Decisions 2 and 9: one always-on gateway entry; at most one preloaded skill per subagent |
| 3 | Installer + setup guardian | Not started | Decisions 4, 5 and 10: leak paths, host checks and Tier-2 reachability (baseline inventory rows 6–12); one install path per host |
| 4 | Migrate every skill + benchmark | Not started | Every skill in `skills/`, counted at run time (decision 3; 46 skills and 12 subagents at `1b4a8d9`), plus the `/context` cross-check (decision 8). G0 acceptance is release-blocking: "hi", "hello", "thanks", "good morning" and "ok" load zero skills and are logged |
| 5 | Docs + release | Not started | The PR opens here and logs every admin action |

## Targets

Budgets come from the Scope 0 baseline (G0 today: 3,338 tokens). Each one is
re-measured with the harness, never asserted.

- [ ] G0/G1 startup ≤166 tokens (≥95% cut)
- [ ] Release floor ≤333 tokens (90% cut): 90–94% releases with an honest
      report; below 90% does not release
- [ ] Startup ≤667 tokens (≥80% cut)
- [ ] Index ≤~50 tokens per skill, loaded on demand for G2 and above, never
      at startup (decision 2; a full index is 2,300 tokens)
- [ ] At most 1–2 full skills loaded per task, subagent preloads included
      (decision 9)
- [ ] G0 prompts load zero skills, and the decision is logged
- [ ] Routing accuracy ≥95%
- [ ] Zero full-set loads
- [ ] Zero golden-set regression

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

## Review panel

An eight-persona review panel (AI platform, developer experience, security,
product, OSS architecture, evals, performance, docs) is held in the owner's
goal workspace, outside this repo. Its gating fixes feed Scopes 1–5. Security
and evals fixes gate the release. Performance budgets are measured with the
harness, never asserted.

## Admin-action log

Admin actions are logged in the Scope 5 PR body. Scope 0: none. Dispatching
CI needs write access, not admin.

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
   cross-check of decision 1.
9. **Subagent preloads.** They count against the 1–2 full skills per task,
   per context window (the main session or one spawned subagent). Scope 2
   caps each subagent at one preloaded skill; the rest load on demand.
   Scope 4 measures tokens per spawn.
10. **Plugin marketplace.** Scope 3 keeps one install path per host and
    verifies that no skill is listed twice (inventory row 12).
11. **Listing-budget overflow.** Resolved by decision 2: one entry sits far
    below the cap. Scope 4 checks it live.
