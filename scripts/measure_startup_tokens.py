#!/usr/bin/env python3
"""Measure AgentKit's startup token cost per host from the repo's own files.

Scope 0 baseline harness for docs/on-demand/BASELINE.md. Stdlib only: no
network, no API key. Character counts are exact; tokens are estimated as
chars // 4, the heuristic skills/token-saver/scripts/estimate.py uses. Only
text AgentKit itself puts in front of the model is counted: each host's own
system prompt, tool schemas and listing headers are excluded. Counts come
from skills/*/SKILL.md and dist/, never from a hard-coded number.

The default report reads files only. --ondemand measures a real install:
it runs install.sh with no flags (the default: every host, mode not chosen)
into a throwaway HOME and reads back the mode it recorded. It counts what
that install puts in front of the model at session start: for Claude Code
the linked skill and agent listings plus the output of the registered
SessionStart hooks; for Copilot, Cursor and Antigravity, which have no
prompt hooks, the full text of the always-on gateway rule plus a listing
line for any other installed rule. It then pipes each prompt in GREETINGS
through the registered UserPromptSubmit hooks and reads the usage log they
write. It exits 1 unless the recorded mode is on-demand, every host has its
gateway, each host's G0 is within the 90% floor of the baseline in
docs/on-demand/baseline.json, and every greeting loads no skill and is
logged exactly once.

    python3 scripts/measure_startup_tokens.py [--json] [--rev LABEL] [--ondemand]
"""

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts" / "lib"))
from frontmatter import load  # noqa: E402

DIST = ROOT / "dist"
CHARS_PER_TOKEN = 4  # same heuristic as skills/token-saver/scripts/estimate.py
LISTING_CAP = 1536  # Claude Code truncates each listed skill description here
INDEX_TARGET = 50  # brief target: index tokens per skill
BASELINE = ROOT / "docs" / "on-demand" / "baseline.json"
# Release-blocking G0 set: each must load zero skills and be logged.
GREETINGS = ("hi", "hello", "thanks", "good morning", "ok")
GATEWAY_CMD_RE = re.compile(r'"([^"]*router\.py)"\s+gateway\s*$')
# Always-on rule files per hook-less host, relative to HOME. The gateway rule
# is in context in full; any other rule counts as its listing line.
GATEWAY_RULE = "agentkit-gateway"
HOST_RULES = {
    "copilot": (".copilot/instructions/*.instructions.md",),
    "cursor": (".cursor/rules/*.mdc",),
    "antigravity": (
        ".gemini/config/rules/*.md",
        ".gemini/antigravity/global_workflows/*.md",
    ),
}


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


def hook_commands(settings):
    """{event: [command, ...]} for each command hook in a Claude settings.json."""
    try:
        hooks = json.loads(Path(settings).read_text(encoding="utf-8")).get("hooks")
    except (OSError, ValueError, AttributeError):
        return {}
    out = {}
    for event, groups in hooks.items() if isinstance(hooks, dict) else ():
        for group in groups if isinstance(groups, list) else ():
            handlers = group.get("hooks") if isinstance(group, dict) else None
            for h in handlers if isinstance(handlers, list) else ():
                if isinstance(h, dict) and h.get("type") == "command":
                    out.setdefault(event, []).append(str(h.get("command", "")))
    return out


def gateway_chars(settings):
    """Chars the registered AgentKit SessionStart gateway prints; 0 if none.

    Static: rebuilds the text from router.GATEWAY and the registered router
    path rather than running the hook, so report-only callers run nothing.
    """
    import router  # scripts/lib is on sys.path (top of this file)

    total = 0
    for command in hook_commands(settings).get("SessionStart", []):
        m = GATEWAY_CMD_RE.search(command)
        if m and router.OURS_RE.search(command):
            total += len(router.GATEWAY.replace("{router}", m.group(1))) + 1
    return total


def run_hook(command, env, stdin=""):
    """Run one registered hook command through a shell, as Claude Code does."""
    return subprocess.run(
        ["sh", "-c", command],
        input=stdin,
        env=env,
        capture_output=True,
        text=True,
        timeout=30,
        check=True,
    ).stdout


def rule_hosts(home, target, floor):
    """G0 per hook-less host: the gateway rule in full plus other rule listings."""
    out = {}
    for host, patterns in HOST_RULES.items():
        paths = sorted(p for pat in patterns for p in home.glob(pat))
        gateway = [p for p in paths if p.name.startswith(GATEWAY_RULE)]
        gateway_chars = sum(len(p.read_text(encoding="utf-8")) for p in gateway)
        rule_chars = sum(entry(p) for p in paths if p not in gateway)
        g0 = tok(gateway_chars + rule_chars)
        out[host] = {
            "files": len(paths),
            "gateway_chars": gateway_chars,
            "rule_chars": rule_chars,
            "g0_tokens": g0,
            "meets_target": g0 <= target,
            "meets_floor": g0 <= floor,
        }
    return out


def ondemand_report(baseline_g0):
    """Install with no flags into a throwaway HOME; measure G0 and greetings."""
    tmp = Path(tempfile.mkdtemp(prefix="agentkit-g0-"))
    try:
        env = dict(os.environ)
        for key in [k for k in env if k.startswith("AGENTKIT_")]:
            del env[key]  # the hooks must log to the throwaway HOME
        claude = tmp / ".claude"
        env.update(
            HOME=str(tmp),
            XDG_STATE_HOME=str(tmp / ".local" / "state"),
            CLAUDE_HOME=str(claude),
            COPILOT_HOME=str(tmp / ".copilot"),
            CURSOR_HOME=str(tmp / ".cursor"),
            ANTIGRAVITY_HOME=str(tmp / ".gemini"),
        )
        subprocess.run(
            ["bash", str(ROOT / "install.sh")],
            cwd=str(ROOT),
            env=env,
            check=True,
            stdout=subprocess.DEVNULL,
        )
        mode_file = tmp / ".local" / "state" / "agentkit" / "mode"
        mode = (
            mode_file.read_text(encoding="utf-8").strip() if mode_file.exists() else ""
        )
        target, floor = baseline_g0 * 5 // 100, baseline_g0 * 10 // 100
        hosts_g0 = rule_hosts(tmp, target, floor)
        hooks = hook_commands(claude / "settings.json")
        listed = sorted(claude.glob("skills/*/SKILL.md"))
        agents = sorted(claude.glob("agents/*.md"))
        gateway = "".join(run_hook(c, env) for c in hooks.get("SessionStart", []))
        chars = {
            "gateway": len(gateway),
            "skill_listing": sum(entry(p) for p in listed),
            "agent_listing": sum(entry(p, with_tools=True) for p in agents),
        }
        g0 = tok(sum(chars.values()))
        greetings = []
        for prompt in GREETINGS:
            payload = json.dumps(
                {"hook_event_name": "UserPromptSubmit", "prompt": prompt}
            )
            out = "".join(
                run_hook(c, env, payload) for c in hooks.get("UserPromptSubmit", [])
            )
            greetings.append({"prompt": prompt, "stdout_chars": len(out)})
        log = tmp / ".agentkit" / "usage.jsonl"
        lines = log.read_text(encoding="utf-8").splitlines() if log.exists() else []
        records = [json.loads(line) for line in lines if line.strip()]
        by_sha = {r.get("task_sha256"): r for r in records}
        for g in greetings:
            r = by_sha.get(hashlib.sha256(g["prompt"].encode("utf-8")).hexdigest(), {})
            g.update(via=r.get("via"), lane=r.get("lane"), skills=r.get("skills"))
            g["ok"] = g["stdout_chars"] == 0 and (
                r.get("via"),
                r.get("lane"),
                r.get("skills"),
            ) == ("hook", "G0", [])
        return {
            "install": "install.sh with no flags into a throwaway HOME",
            "mode": mode,
            "hooks": {e: len(c) for e, c in sorted(hooks.items())},
            "linked": {"skills": len(listed), "agents": len(agents)},
            "chars": chars,
            "g0_tokens": g0,
            "baseline_g0_tokens": baseline_g0,
            "cut_pct": round(100.0 * (baseline_g0 - g0) / baseline_g0, 1),
            "target_tokens": target,
            "floor_tokens": floor,
            "meets_target": g0 <= target,
            "meets_floor": g0 <= floor,
            "hosts": hosts_g0,
            "greetings": greetings,
            "greeting_log_lines": len(records),
            "pass": mode == "ondemand"
            and chars["gateway"] > 0
            and g0 <= floor
            and all(
                h["gateway_chars"] > 0 and h["meets_floor"] for h in hosts_g0.values()
            )
            and all(g["ok"] for g in greetings)
            and len(records) == len(GREETINGS),
        }
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--json", action="store_true", help="print the full JSON report")
    ap.add_argument("--rev", default="worktree", help="label of the measured revision")
    ap.add_argument(
        "--ondemand",
        action="store_true",
        help="also run a default install into a throwaway HOME and measure G0 there",
    )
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
    if args.ondemand:
        base = json.loads(BASELINE.read_text(encoding="utf-8"))["targets"]
        report["ondemand"] = ondemand_report(base["g0_tokens_today"])
    status = 0 if report.get("ondemand", {"pass": True})["pass"] else 1
    if args.json:
        print(json.dumps(report, indent=2))
        return status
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
    od = report.get("ondemand")
    if od:
        print(
            "on-demand G0 %d tokens (gateway %d chars, %d skills and %d agents "
            "listed) vs baseline %d: %.1f%% cut; 95%% target <= %d %s; "
            "90%% floor <= %d %s"
            % (
                od["g0_tokens"],
                od["chars"]["gateway"],
                od["linked"]["skills"],
                od["linked"]["agents"],
                od["baseline_g0_tokens"],
                od["cut_pct"],
                od["target_tokens"],
                "met" if od["meets_target"] else "MISSED",
                od["floor_tokens"],
                "met" if od["meets_floor"] else "MISSED",
            )
        )
        print(
            "default install mode %s; gateway rule G0: %s"
            % (
                od["mode"] or "unrecorded",
                ", ".join(
                    "%s %d tokens%s"
                    % (h, v["g0_tokens"], "" if v["meets_floor"] else " (OVER FLOOR)")
                    for h, v in od["hosts"].items()
                ),
            )
        )
        bad = [g["prompt"] for g in od["greetings"] if not g["ok"]]
        print(
            "greetings: %d/%d load 0 skills and log G0; %d log lines for %d prompts%s"
            % (
                len(GREETINGS) - len(bad),
                len(GREETINGS),
                od["greeting_log_lines"],
                len(GREETINGS),
                "; FAILED: " + ", ".join(bad) if bad else "",
            )
        )
    return status


if __name__ == "__main__":
    sys.exit(main())
