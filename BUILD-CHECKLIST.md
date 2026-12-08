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
