#!/usr/bin/env python3
"""Measure AgentKit's startup token cost per host from the repo's own files.

Scope 0 baseline harness for docs/on-demand/BASELINE.md. Stdlib only: no
network, no API key, no subprocess. Character counts are exact; tokens are
estimated as chars // 4, the heuristic skills/token-saver/scripts/estimate.py
uses. Only text AgentKit itself puts in front of the model is counted: each
host's own system prompt, tool schemas and listing headers are excluded.
Counts come from skills/*/SKILL.md and dist/, never from a hard-coded number.

    python3 scripts/measure_startup_tokens.py [--json] [--rev LABEL]
"""

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts" / "lib"))
from frontmatter import load  # noqa: E402

DIST = ROOT / "dist"
CHARS_PER_TOKEN = 4  # same heuristic as skills/token-saver/scripts/estimate.py
LISTING_CAP = 1536  # Claude Code truncates each listed skill description here
INDEX_TARGET = 50  # brief target: index tokens per skill


def tok(chars):
    return chars // CHARS_PER_TOKEN


def entry(path, with_tools=False):
    """Chars of one listing line: '- name: description[ (Tools: ...)]'."""
    meta, _ = load(path)
    name = meta.get("name") or path.name.split(".")[0]
    line = "- %s: %s" % (name, str(meta.get("description", ""))[:LISTING_CAP])
    tools = meta.get("tools") if with_tools else None
    if tools:
        line += " (Tools: %s)" % (
            ", ".join(tools) if isinstance(tools, list) else tools
        )
    return len(line) + 1


def files(*patterns):
    return sorted(p for pat in patterns for p in DIST.glob(pat) if p.is_file())


def tier2_bytes(skill_dir):
    """Bytes a skill can load on demand: everything but SKILL.md and tests."""
    return sum(
        p.stat().st_size
        for p in skill_dir.rglob("*")
        if p.is_file()
        and p.name != "SKILL.md"
        and not {"tests", "__pycache__"} & set(p.relative_to(skill_dir).parts)
    )


def preload(path, body_tokens):
    """Skill bodies Claude Code injects in full when it spawns this subagent."""
    names = load(path)[0].get("skills") or []
    return {"skills": names, "tokens": sum(body_tokens[n] for n in names)}


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--json", action="store_true", help="print the full JSON report")
    ap.add_argument("--rev", default="worktree", help="label of the measured revision")
    args = ap.parse_args(argv)

    names = sorted(p.parent.name for p in (ROOT / "skills").glob("*/SKILL.md"))
    skills = files("claude/skills/*/SKILL.md")
    if [p.parent.name for p in skills] != names:
        sys.exit("dist/ is stale against skills/: run python3 scripts/build.py")
    agents = files("claude/agents/*.md")
    chars = {
        "claude.skill_listing": sum(entry(p) for p in skills),
        "claude.agent_listing": sum(entry(p, with_tools=True) for p in agents),
        "agents_md": len((ROOT / "AGENTS.md").read_text(encoding="utf-8")),
        "copilot.instruction_index": sum(
            entry(p) for p in files("copilot/instructions/*.instructions.md")
        ),
        "cursor.rule_index": sum(entry(p) for p in files("cursor/rules/*.mdc")),
        "antigravity.index": sum(
            entry(p)
            for p in files("antigravity/rules/*.md", "antigravity/workflows/*.md")
        ),
    }
    floor = chars["claude.skill_listing"] + chars["claude.agent_listing"]
    hosts = {  # (low, high, status): low counts only confirmed load paths
        "claude-code": (
            floor,
            floor + chars["agents_md"],
            "low confirmed; AGENTS.md conditional",
        ),
        "copilot": (
            0,
            chars["agents_md"] + chars["copilot.instruction_index"],
            "unverified",
        ),
        "cursor": (0, chars["agents_md"] + chars["cursor.rule_index"], "unverified"),
        "antigravity": (0, chars["antigravity.index"], "install path likely unread"),
    }
    rows = [
        {
            "name": p.parent.name,
            "listing_tokens": tok(entry(p)),
            "body_tokens": tok(len(load(p)[1])),
            "tier2_bytes": tier2_bytes(p.parent),
        }
        for p in skills
    ]
    bodies = {r["name"]: r["body_tokens"] for r in rows}
    g0 = tok(floor)
    report = {
        "rev": args.rev,
        "method": "chars // %d, AgentKit-injected text only" % CHARS_PER_TOKEN,
        "counts": {
            "skills": len(names),
            "skills_ext": sum(n.startswith("ext-") for n in names),
            "agents": len(agents),
        },
        "components_tokens": {k: tok(v) for k, v in chars.items()},
        "hosts_tokens": {
            h: {"low": tok(lo), "high": tok(hi), "status": s}
            for h, (lo, hi, s) in hosts.items()
        },
        "targets": {
            "g0_tokens_today": g0,
            "g0_budget_after_95pct_cut": g0 * 5 // 100,
            "g0_budget_after_90pct_floor": g0 * 10 // 100,
            "startup_budget_after_80pct_cut": g0 * 20 // 100,
            "index_tokens_at_target": len(names) * INDEX_TARGET,
            "skills_over_index_target": sum(
                r["listing_tokens"] > INDEX_TARGET for r in rows
            ),
        },
        "skills": rows,
        "agents": [
            {
                "name": p.stem,
                "listing_tokens": tok(entry(p, with_tools=True)),
                "preload": preload(p, bodies),
            }
            for p in agents
        ],
    }
    if args.json:
        print(json.dumps(report, indent=2))
        return 0
    c, t = report["counts"], report["targets"]
    print("AgentKit startup tokens @ %s (%s)" % (args.rev, report["method"]))
    print(
        "skills %d (ext-* %d), agents %d" % (c["skills"], c["skills_ext"], c["agents"])
    )
    for h, v in report["hosts_tokens"].items():
        print("%-12s low %6d  high %6d  %s" % (h, v["low"], v["high"], v["status"]))
    print(
        "G0 today %(g0_tokens_today)d; 95%% cut leaves <= %(g0_budget_after_95pct_cut)d; "
        "90%% floor leaves <= %(g0_budget_after_90pct_floor)d; "
        "80%% cut leaves <= %(startup_budget_after_80pct_cut)d; full index at target "
        "%(index_tokens_at_target)d" % t
    )
    pre = [a["preload"]["tokens"] for a in report["agents"]]
    print(
        "subagent spawn preloads skill bodies: %d of %d agents, max %d tokens"
        % (sum(x > 0 for x in pre), len(pre), max(pre + [0]))
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
