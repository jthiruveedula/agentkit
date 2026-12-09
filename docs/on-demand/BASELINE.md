# On-demand skills: Scope 0 baseline

Measured at `1b4a8d9` (v0.31.0, released 2026-11-23) on branch
`feat/on-demand-skills`. Scope 0 is measurement and audit only. It adds the
harness [`scripts/measure_startup_tokens.py`](../../scripts/measure_startup_tokens.py),
its JSON output [`baseline.json`](baseline.json), this file, and the root
[`BUILD-CHECKLIST.md`](../../BUILD-CHECKLIST.md). No skill, subagent,
installer, hook or workflow changed.

Re-run on any revision:

```bash
python3 scripts/measure_startup_tokens.py --rev "$(git rev-parse --short HEAD)"
python3 scripts/measure_startup_tokens.py --json --rev "$(git rev-parse --short HEAD)" > docs/on-demand/baseline.json
```

## Headline

- In Claude Code, every prompt carries **3,338 tokens** of AgentKit text
  before any skill loads, "hi" included: the skill listing (46 skills, 2,666
  tokens) plus the subagent listing (12 subagents, 671 tokens).
- The ≥95% target for simple prompts (G0/G1) leaves at most **166 tokens**.
  The 90% release floor leaves 333. The ≥80% startup target leaves 667.
- An always-on index at the brief's ≤50 tokens per skill costs 2,300 tokens,
  about 14× the 166 budget. Even as the only always-on text it would cut
  startup by just 31%. The subagent listing on its own (671) is already over
  the 80% budget.
- No design that keeps a per-skill index or the full subagent listing always
  on can meet the targets, so the brief's Tier 0 rule (index always in
  context) has to change; see [Feasibility](#feasibility). It is replaced by
  one always-on gateway entry, with the index loaded on demand
  ([decision 2](../../BUILD-CHECKLIST.md#decisions)).
- 9 of 12 subagents preload full skill bodies when spawned, 407 to 2,158
  tokens per spawn. `frontend-engineer` preloads three skills.

## Owner corrections applied

1. **Targets.** The headline target is a ≥95% token cut for simple prompts
   (G0/G1): load only what the prompt needs, usually nothing. The overall
   startup target stays at ≥80%. Release rule: 90–94% measured releases
   anyway with an honest report; below 90% does not release.
2. **Counts.** The live repo has 46 skills (17 `ext-*` plus 29 others) and 12
   subagents, not 28. Latest release v0.31.0 (2026-11-23), main at `1b4a8d9`.
   The harness reads every count from `skills/*/SKILL.md` and `dist/`; no
   count is hard-coded.
3. **Stale "28" in the brief.** Two places still say 28: the Scope 4 title
   ("migrate all 28 skills + benchmark") and the rule that existing skills
   keep their names and paths. Both are read here as "every skill in
   `skills/`", 46 today.

## Review panel

An eight-persona review panel (AI platform, developer experience, security,
product, OSS architecture, evals, performance, docs) is held in the owner's
goal workspace, outside this repo. Its gating fixes feed Scopes 1–5. Security
and evals fixes gate the release. Performance budgets are measured with the
harness, never asserted.

## Scope 0 boundaries

- No skill, subagent, installer, hook or workflow changes. The only code is
  the read-only harness.
- No admin action was needed.
- No PR until Scope 5. Commits go to `feat/on-demand-skills`.

## Method

This is the gate metric ([decision 1](../../BUILD-CHECKLIST.md#decisions)).

- Only text AgentKit itself puts in front of the model is counted. Each
  host's own system prompt, tool schemas and listing headers are excluded.
- Character counts are exact. Tokens are estimated as chars // 4, the
  heuristic `skills/token-saver/scripts/estimate.py` uses. Ratios between
  numbers are more reliable than the absolute values. Claude Code's
  `/context` estimate runs about 1.25 times higher on listings and 1.5 times
  higher on the on-demand SessionStart text; the cut holds under both
  ([cross-check](EVIDENCE.md#context-cross-check)).
- A listing entry is modelled as `- name: description`, with the description
  cut at Claude Code's 1,536-character cap. No AgentKit entry comes near the
  cap (the longest is 79 tokens). Subagent entries add `(Tools: ...)`.
- Components are summed in characters and converted once, so per-row
  figures, each rounded down, add up to slightly less (2,651 against 2,666
  for the skill listing).
- Startup cost is everything injected before any skill loads. Body (Tier 1)
  is the `SKILL.md` text after the frontmatter. Tier 2 is every other file in
  the skill's directory except tests, in bytes.

## Startup cost per host

| Host | Low | High | Status |
|---|---:|---:|---|
| Claude Code | 3,338 | 6,855 | Low confirmed. High adds `AGENTS.md` (3,517), which loads only in some setups (inventory rows 7 and 17) |
| Copilot | 0 | 6,184 | Unverified: `AGENTS.md` installed as `copilot-instructions.md`, plus the instruction index (2,666) |
| Cursor | 0 | 6,184 | Unverified: `~/AGENTS.md` plus the rule index (2,666); no primary docs reachable |
| Antigravity | 0 | 3,178 | Likely unread: AgentKit installs to `~/.antigravity/`, while the docs list `~/.gemini/` and workspace `.agents/rules/` |

Low counts only load paths the vendor docs confirm. High counts everything
AgentKit installs for that host.

## Components

| Component | Tokens | When loaded |
|---|---:|---|
| Skill listing | 2,666 | Every prompt |
| Subagent listing | 671 | Every prompt |
| `AGENTS.md` | 3,517 | Conditional (inventory rows 6–8 and 17) |
| Copilot instruction index | 2,666 | Unverified |
| Cursor rule index | 2,666 | Unverified |
| Antigravity rules + workflows | 3,178 | Likely unread |

## Gateway tiers today (Claude Code)

| Tier | Example prompt | AgentKit tokens in context |
|---|---|---|
| G0 | "hi", "thanks" | 3,338 |
| G1 | "what does `git rebase -i` do?" | 3,338 |
| G2 | "write a spec for X" | 3,558–4,643 (one body of 220–1,305) |
| G3 | "review this PR and add tests" | 3,338 + two or more bodies + 407–2,158 per subagent spawn |
| G4 | "build the ingest pipeline end to end" | Open-ended: G3 plus Tier-2 files (up to 58,836 bytes for `chart-design`) and more spawns |

G0 and G1 pay the full floor. Both opt-in hooks (the `session-insights` nudge
and `context-budget`) stay silent on "hi", "hello", "thanks", "good morning"
and "ok", so today's G0 cost is the listing alone.

## Targets against today

| Target | Budget | Today |
|---|---|---|
| ≥95% cut for G0/G1 | ≤166 tokens | 3,338 |
| 90% release floor | ≤333 tokens | 3,338 |
| ≥80% startup cut | ≤667 tokens | 3,338 |
| ≤~50 tokens per index entry | 2,300 for the full index | 39 of 46 entries over; mean 57.6 |
| ≤1–2 full skills per task | — | Subagent spawns preload 1–3 |
| G0 loads zero skills | — | No body loads and the hooks are silent, but the full 46-skill and 12-subagent listing is present |
| Routing ≥95% | — | Not measured yet |
| 0 full-set loads | — | The full listing is sent with every prompt |
| Zero golden-set regression | — | No golden set yet |

Release rule: 90–94% measured releases anyway, reported honestly; below 90%
does not release.

## Feasibility

Today the G0 cost equals the startup cost, so the G0/G1 budget is the binding
constraint.

| Budget | Tokens | Full index (2,300) against budget | Index entries that fit (at mean 57.6 / at 50) |
|---|---:|---:|---|
| ≥95% (G0/G1) | 166 | 13.9× | 2 / 3 |
| 90% floor | 333 | 6.9× | 5 / 6 |
| ≥80% startup | 667 | 3.4× | 11 / 13 |

Design input for Scopes 1–3, not a design:

- The always-on set has to shrink to a single gateway entry of at most 166
  tokens. The index has to load on demand, for G2 and above.
- The subagent listing has to leave the always-on set (671 > 667).
- In Claude Code, `disable-model-invocation: true` keeps a skill's
  description out of context (zero listing cost), and the full skill still
  loads when invoked by name. The cost: Claude no longer invokes it on its
  own, so the gateway or router has to load it (the manifest's `path` field
  allows that). `user-invocable: false` does not help; it keeps the
  description in context.
- Subagents have no field that hides them from the listing.
  `permissions.deny` with `Agent(name)` blocks spawning, but the docs do not
  say it removes the listing entry. The mechanism is decided in Scopes 2–3.
- The brief's Tier 0 rule (index always in context) is replaced by one
  always-on gateway entry ([decision 2](../../BUILD-CHECKLIST.md#decisions)).
  The manifest schema and the router match order in the brief are unaffected.

### Listing budget

Claude Code caps the skill listing at about 1% of the context window, and the
cap covers the whole listing, so other installed skills compete for it. Over
the cap, the descriptions of the least-used skills are dropped first, names
stay, and a warning goes to the debug log. The cap is tunable with
`skillListingBudgetFraction`, `SLASH_COMMAND_TOOL_CHAR_BUDGET` and
`skillListingMaxDescChars`. On a 200k window (about 2,000 units) today's
listing is over the cap whether the unit is characters or tokens. On a 1M
window (about 10,000 units) it fits if the unit is tokens and is just over if
it is characters; the docs do not name the unit. So 2,666 is an upper bound
on what is injected, and every dropped description costs routing accuracy.

## Subagent preloads

A subagent's `skills:` frontmatter injects those skills' full bodies when it
spawns. 9 of 12 AgentKit subagents use it, at 407 to 2,158 tokens per spawn:
`frontend-engineer` preloads three skills (2,158), `reviewer` and
`ml-engineer` two each. Preloads count against the ≤1–2 skills-per-task
target, per context window, and Scope 2 caps each subagent at one preloaded
skill ([decision 9](../../BUILD-CHECKLIST.md#decisions)). See the
[per-subagent table](#per-subagent-table).

## Injection inventory

Line numbers are at `1b4a8d9`.

| # | Injection point | Tokens | Source | Status |
|---|---|---|---|---|
| 1 | Skill listing | 2,666 | `install.sh:193-196`, `install.ps1:134` | Every prompt; confirmed |
| 2 | Subagent listing | 671 | `install.sh:197-200`, `install.ps1:137` | Every prompt; confirmed |
| 3 | Skill bodies (Tier 1) | 220–1,305 each; 26,400 in total | `skills/*/SKILL.md` | On invoke; confirmed |
| 4 | Tier-2 files | 400,576 bytes; 20 skills have none | Other files under `skills/<name>/`, tests excluded | On demand |
| 5 | Subagent skill preload | 407–2,158 per spawn; 9 of 12 subagents | `skills:` in `agents/*.md` | At spawn; confirmed by the docs |
| 6 | Legacy `CLAUDE.md` link | Up to 3,517 per prompt | Removed on re-install by `install.sh:201-214` and `install.ps1:140-150` | Older installs only |
| 7 | `~/AGENTS.md` | 3,517 | Cursor target: `install.sh:242`, `install.ps1:169` | Can reach Claude Code; see below |
| 8 | Copilot `copilot-instructions.md` + instruction index | 3,517 + 2,666 | `install.sh:227-230`, `install.ps1:157-159` | Unverified |
| 9 | Cursor rules | 2,666 | `install.sh:238-240`, `install.ps1:165-167` | Unverified; no primary source |
| 10 | Antigravity rules + workflows | 3,178 | `~/.antigravity/{rules,workflows}` via `install.sh:247-256` and `install.ps1:174-179` | The docs list `~/.gemini/`; likely unread |
| 11 | Tier-2 `_<name>` directories (non-Claude hosts) | 0 at startup | `scripts/build.py:74-75`, `:89-90`, `:102-103` rewrite Tier-2 references to `_<name>/`; the installer links no such directory | Whether hosts reach them through the symlinked file is unverified |
| 12 | Plugin marketplace route | Not measured | `.claude-plugin/marketplace.json` | Possible double listing next to the symlink install |
| 13 | `session-insights` nudge hook | 0 on G0 | Opt-in UserPromptSubmit hook, `skills/session-insights/scripts/nudge_hook.py:63-64` | Silent on the five G0 phrases (checked) |
| 14 | `context-budget` hooks | 0 below budget | Opt-in, `skills/context-budget/scripts/install_hooks.py:27-41`; `budget_hook.py:122`, `:135-136`, `:155-156`, `:185-186` | Silent below budget; see [checkpoint bleed](#checkpoint-bleed) |
| 15 | Boost shell-output compression | Not measured | Opt-in `--with-boost`, pinned and version-checked, `install.sh:445-501` | — |
| 16 | External skill sources | 0 | `install.sh:431-437` runs `scripts/sync-external.sh`, which fetches pinned sources and links none | Confirmed |
| 17 | Repo `AGENTS.md` | 3,517 | The repo has no `CLAUDE.md` | Loads for contributors working in this repo; observed in a Claude Code session here |

Row 7: Claude Code reads `AGENTS.md` only when no `CLAUDE.md` exists in the
working directory or above it, and it loads instruction files from the
working directory and every directory above it. `~/AGENTS.md` sits above
every project under the home directory, so a Cursor install can add 3,517
tokens to Claude Code sessions in any such project that has no `CLAUDE.md`.
This follows from the documented rules; it has not been verified live.

## Clean-install evidence

A link-mode install of all four hosts into an empty sandbox home directory
exited 0 and created 210 symlinks.

| Host | Symlinks |
|---|---|
| Claude Code | 58 (46 skills + 12 subagents) |
| Copilot | 47 (46 instructions + `copilot-instructions.md` in the VS Code user directory) |
| Cursor | 47 (46 rules + `~/AGENTS.md`) |
| Antigravity | 58 (46 rules + 12 workflows) |

No Tier-2 `_<name>` directory and no `CLAUDE.md` link were created.

## Checkpoint bleed

`checkpoint_path()` in `skills/context-budget/scripts/budget_hook.py:66-69`
keys checkpoints by working directory, not by session. On SessionStart with
`compact`, `clear` or `resume`, the hook injects whatever checkpoint sits at
that path. Sessions that share a directory, or a session and the subagents it
spawns, therefore receive each other's checkpoints. This happened several
times during this audit. The fix is a code change outside this build, handled
as a separate bug ([decision 6](../../BUILD-CHECKLIST.md#decisions)).

## Calibration gaps

- chars // 4 is checked against `/context` estimates only. Live API token
  counts were not taken: the CLI's OAuth session had expired.
- Host wrappers (system prompt, tool schemas, listing headers) are excluded.
- Listing-budget truncation and its unit are not verified live.
- Non-Claude load paths are unverified, so their low estimate is 0.
- The plugin marketplace route is not measured.
- Tier-2 reachability on non-Claude hosts is unverified.
- Files installed by Boost are not measured.

## Sources

- Claude Code memory: <https://code.claude.com/docs/en/memory>
- Claude Code skills: <https://code.claude.com/docs/en/skills>
- Claude Code subagents: <https://code.claude.com/docs/en/sub-agents>
- VS Code Copilot custom instructions (page dated 2026-12-02):
  <https://code.visualstudio.com/docs/copilot/customization/custom-instructions>
- Antigravity rules: <https://antigravity.google/docs/rules>
- Cursor: no primary source was reachable.

## Per-skill table

| Skill | Listing tokens | Body tokens (Tier 1) | Tier-2 bytes |
|---|---:|---:|---:|
| `agentkit-audit` | 49 | 366 | 33,999 |
| `chart-design` | 74 | 977 | 58,836 |
| `context-budget` | 60 | 475 | 12,566 |
| `context-compressor` | 65 | 645 | 6,518 |
| `daily-standup` | 54 | 298 | 0 |
| `data-architect` | 65 | 677 | 9,726 |
| `data-eng-router` | 53 | 429 | 4,589 |
| `data-quality-standards` | 59 | 442 | 3,896 |
| `data-storytelling` | 74 | 1,305 | 48,270 |
| `debug-loop` | 50 | 473 | 0 |
| `doc-standards` | 60 | 409 | 4,056 |
| `ext-archify` | 71 | 883 | 0 |
| `ext-aws` | 47 | 309 | 0 |
| `ext-azure` | 53 | 322 | 0 |
| `ext-cli-ops` | 52 | 536 | 0 |
| `ext-codegraph` | 51 | 305 | 0 |
| `ext-databricks` | 54 | 290 | 0 |
| `ext-diagrams` | 54 | 271 | 0 |
| `ext-gap-discovery` | 52 | 281 | 0 |
| `ext-gcp` | 44 | 275 | 0 |
| `ext-hallmark` | 59 | 796 | 0 |
| `ext-meta-muse` | 56 | 516 | 0 |
| `ext-rea` | 64 | 519 | 594 |
| `ext-security-audit` | 64 | 497 | 0 |
| `ext-seo` | 70 | 575 | 0 |
| `ext-slides` | 66 | 877 | 0 |
| `ext-systems-design` | 57 | 388 | 0 |
| `ext-ui-ux` | 46 | 276 | 0 |
| `frontend-motion-3d` | 63 | 787 | 2,620 |
| `genai-engineering` | 56 | 581 | 4,380 |
| `humanizer` | 54 | 1,075 | 22,921 |
| `mcp-security-review` | 61 | 729 | 16,646 |
| `meeting-to-actions` | 51 | 220 | 0 |
| `memory` | 56 | 764 | 23,861 |
| `memory-sync` | 58 | 951 | 4,985 |
| `ml-lifecycle` | 63 | 536 | 1,432 |
| `orchestrate` | 58 | 759 | 6,048 |
| `pipeline-scaffold` | 53 | 407 | 6,028 |
| `pr-review` | 46 | 389 | 0 |
| `prompt-enhancer` | 52 | 439 | 16,310 |
| `session-insights` | 79 | 1,083 | 46,692 |
| `setup-guardian` | 59 | 1,067 | 34,019 |
| `skill-forge` | 49 | 278 | 3,648 |
| `smart-navigator` | 62 | 605 | 14,773 |
| `spec-writer` | 52 | 414 | 1,370 |
| `token-saver` | 56 | 904 | 11,793 |

Totals: listing 2,651 tokens summed per row (2,666 when summed in
characters), mean 57.6, range 44–79, 39 of 46 entries over the 50-token
target. Bodies 26,400 tokens, mean 573.9, from 220 (`meeting-to-actions`) to
1,305 (`data-storytelling`). Tier 2 400,576 bytes, largest 58,836
(`chart-design`), 20 skills with none. The 17 `ext-*` skills account for 960
listing tokens and 7,916 body tokens.

## Per-subagent table

| Subagent | Listing tokens | Skills preloaded at spawn | Preload tokens |
|---|---:|---|---:|
| `data-platform-architect` | 66 | `data-architect` | 677 |
| `data-quality-engineer` | 51 | `data-quality-standards` | 442 |
| `doc-writer` | 49 | none | 0 |
| `frontend-engineer` | 57 | `frontend-motion-3d`, `ext-hallmark`, `ext-seo` | 2,158 |
| `implementer` | 51 | `ext-security-audit` | 497 |
| `ml-engineer` | 51 | `ml-lifecycle`, `genai-engineering` | 1,117 |
| `orchestrator` | 98 | `orchestrate` | 759 |
| `pipeline-engineer` | 56 | `pipeline-scaffold` | 407 |
| `researcher` | 46 | `smart-navigator` | 605 |
| `reviewer` | 49 | `pr-review`, `ext-security-audit` | 886 |
| `test-writer` | 41 | none | 0 |
| `verifier` | 50 | none | 0 |
