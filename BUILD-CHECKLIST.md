# Build checklist: on-demand skills

Tracks the on-demand skills build (gateway tiers G0–G4, tiered skill loading)
scope by scope. Baseline numbers and the audit are in
[docs/on-demand/BASELINE.md](docs/on-demand/BASELINE.md).

No scope is done without a push. Each scope reports its head commit, the
gates run and their results, the tokens measured, what is next, and any
blocker.

## Scopes

| Scope | Title | Status | Evidence or blocker |
|---|---|---|---|
| 0 | Baseline + audit | Done | `scripts/measure_startup_tokens.py`, `docs/on-demand/baseline.json`, `docs/on-demand/BASELINE.md` |
| 1 | Manifest + generator + CI staleness check | Not started | Blocked on the Tier 0 decision: the brief keeps the index always in context, which cannot meet the targets |
| 2 | Router + tier loading | Not started | Also needs the subagent-preload decision |
| 3 | Installer + setup guardian | Not started | Leak paths (baseline inventory rows 6–12) and checkpoint bleed |
| 4 | Migrate every skill + benchmark | Not started | The brief says 28; the live count is read from `skills/` (46 skills and 12 subagents at `1b4a8d9`). G0 acceptance is release-blocking: "hi", "hello", "thanks", "good morning" and "ok" load zero skills and are logged |
| 5 | Docs + release | Not started | The PR opens here and logs every admin action |

## Targets

Budgets come from the Scope 0 baseline (G0 today: 3,338 tokens). Each one is
re-measured with the harness, never asserted.

- [ ] G0/G1 startup ≤166 tokens (≥95% cut)
- [ ] Release floor ≤333 tokens (90% cut): 90–94% releases with an honest
      report; below 90% does not release
- [ ] Startup ≤667 tokens (≥80% cut)
- [ ] Index ≤~50 tokens per skill (conflict: a full always-on index is 2,300
      tokens, about 14× the G0/G1 budget)
- [ ] At most 1–2 full skills loaded per task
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

## Review panel

An eight-persona review panel (AI platform, developer experience, security,
product, OSS architecture, evals, performance, docs) is held in the owner's
goal workspace, outside this repo. Its gating fixes feed Scopes 1–5. Security
and evals fixes gate the release. Performance budgets are measured with the
harness, never asserted.

## Admin-action log

Admin actions are logged in the Scope 5 PR body. Scope 0: none needed.

## Open items for the owner

- [ ] Confirm the token metric (chars // 4, AgentKit-injected text only)
- [ ] Decide the Tier 0 rule (index always in context) before Scope 1
- [ ] Confirm that "28" in the brief means every skill in `skills/`
- [ ] Tier-2 reachability on non-Claude hosts
- [ ] Leak paths: `~/AGENTS.md` into Claude Code, the legacy `CLAUDE.md`
      link, the Antigravity install path
- [ ] Checkpoint bleed: Scope 3 or a separate bug
- [ ] Coverage headroom: the harness ships without tests, so it lowers root
      coverage toward the CI floor
- [ ] `/context` calibration in Scope 4
- [ ] Subagent preloads against the ≤1–2 skills-per-task target (Scope 2)
- [ ] Possible double listing through the plugin marketplace
- [ ] Listing-budget overflow
