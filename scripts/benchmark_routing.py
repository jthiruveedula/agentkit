#!/usr/bin/env python3
"""Score the on-demand skill router against a prompt set and its gates.

usage: benchmark_routing.py [--set golden|holdout] [--json] [--root DIR]

Reads docs/on-demand/<set>.jsonl, one {"id", "prompt", "expect", "kind"}
object per line, and the flat `key: value` gates in docs/on-demand/gates.yaml.
Each prompt is routed twice through router.decide (no usage log is written)
and scored by exact skill set; a greeting must also land in lane G0.

The holdout is refused unless its sha256 matches gates.yaml, and its misses
print by id only, so tuning cannot read it. Exit 0 when every gate passes,
1 when one fails, 2 on unusable input (missing file, bad row, bad manifest).
"""

import argparse
import hashlib
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "lib"))

import manifest  # noqa: E402
import router  # noqa: E402

DOCS = os.path.join("docs", "on-demand")
KINDS = ("single", "none", "multi", "greeting")
CHARS_PER_TOKEN = 4


class InputError(Exception):
    pass


def load_gates(path):
    gates = {}
    try:
        lines = open(path, encoding="utf-8").read().splitlines()
    except OSError as exc:
        raise InputError("cannot read %s: %s" % (path, exc))
    for n, line in enumerate(lines, 1):
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        key, sep, value = line.partition(":")
        key, value = key.strip(), value.strip().strip("\"'")
        if not sep or not key or not value or key in gates:
            raise InputError("%s:%d: want one `key: value` per key" % (path, n))
        gates[key] = value
    return gates


def load_rows(path):
    rows = []
    try:
        lines = open(path, encoding="utf-8").read().splitlines()
    except OSError as exc:
        raise InputError("cannot read %s: %s" % (path, exc))
    for n, line in enumerate(lines, 1):
        if not line.strip():
            continue
        try:
            row = json.loads(line)
        except ValueError:
            raise InputError("%s:%d: not JSON" % (path, n))
        ok = (
            isinstance(row, dict)
            and isinstance(row.get("id"), str)
            and isinstance(row.get("prompt"), str)
            and isinstance(row.get("expect"), list)
            and row.get("kind") in KINDS
        )
        if not ok:
            raise InputError("%s:%d: want id, prompt, expect list, kind" % (path, n))
        rows.append(row)
    if not rows:
        raise InputError("%s: no prompts" % path)
    return rows


def score(rows, entries, root):
    loader = lambda _root: entries  # noqa: E731 - one verified load for the run
    known = {e["name"] for e in entries}
    results = []
    for row in rows:
        unknown = sorted(set(row["expect"]) - known)
        if unknown:
            raise InputError("%s expects unknown skill %s" % (row["id"], unknown))
        d = router.decide(row["prompt"], root, loader=loader)
        again = router.decide(row["prompt"], root, loader=loader)
        got, want = sorted(d["skills"]), sorted(row["expect"])
        ok = got == want and (row["kind"] != "greeting" or d["lane"] == "G0")
        results.append(
            {
                "id": row["id"],
                "kind": row["kind"],
                "prompt": row["prompt"],
                "expect": want,
                "got": got,
                "lane": d["lane"],
                "reason": d["reason"],
                "tokens": d["tokens_est"],
                "ok": ok,
                "false_load": bool(set(got) - set(want)),
                "stable": d == again,
            }
        )
    return results


def summarize(results, entries, gates, name):
    n = len(results)
    by_kind = {}
    for kind in KINDS:
        rs = [r for r in results if r["kind"] == kind]
        if rs:
            hit = sum(r["ok"] for r in rs)
            by_kind[kind] = {"n": len(rs), "ok": hit, "accuracy": hit / len(rs)}
    greet = [r for r in results if r["kind"] == "greeting"]
    loaded = [r["tokens"] for r in results]
    gateway = len(router.gateway_text()) // CHARS_PER_TOKEN
    full = sum(e["tokens_est"] for e in entries)
    got = {
        "accuracy": sum(r["ok"] for r in results) / n,
        "false_load_rate": sum(r["false_load"] for r in results) / n,
        "full_set_loads": sum(len(r["got"]) >= len(entries) for r in results),
        "max_skills": max(len(r["got"]) for r in results),
        "greeting_g0_rate": (
            sum(r["lane"] == "G0" and not r["got"] for r in greet) / len(greet)
            if greet
            else 1.0
        ),
        "unstable": sum(not r["stable"] for r in results),
    }
    wants = (  # gate key, measured key, pass test
        ("%s_min_accuracy" % name, "accuracy", lambda g, w: g >= w),
        ("max_false_load_rate", "false_load_rate", lambda g, w: g <= w),
        ("max_full_set_loads", "full_set_loads", lambda g, w: g <= w),
        ("max_skills_per_task", "max_skills", lambda g, w: g <= w),
        ("greeting_g0_rate", "greeting_g0_rate", lambda g, w: g >= w),
    )
    checks = {}
    for key, measured, test in wants:
        if key not in gates:
            raise InputError("gates.yaml lacks %s" % key)
        want = float(gates[key])
        checks[key] = {
            "want": want,
            "got": got[measured],
            "pass": test(got[measured], want),
        }
    checks["deterministic"] = {
        "want": 0,
        "got": got["unstable"],
        "pass": not got["unstable"],
    }
    return {
        "set": name,
        "prompts": n,
        "by_kind": by_kind,
        "measured": got,
        "tokens": {
            "gateway": gateway,
            "mean_loaded": round(sum(loaded) / n, 1),
            "max_loaded": max(loaded),
            "full_set": full,
            "baseline_startup": int(gates.get("baseline_tokens", 0)),
        },
        "gates": checks,
        "pass": all(c["pass"] for c in checks.values()),
    }


def report(summary, results, sealed):
    out = []
    m, t = summary["measured"], summary["tokens"]
    out.append(
        "%s: %d prompts, accuracy %.1f%%, false loads %.1f%%, full-set loads %d,"
        " max %d skills/task, greetings G0 %.0f%%"
        % (
            summary["set"],
            summary["prompts"],
            100 * m["accuracy"],
            100 * m["false_load_rate"],
            m["full_set_loads"],
            m["max_skills"],
            100 * m["greeting_g0_rate"],
        )
    )
    for kind, k in summary["by_kind"].items():
        out.append(
            "  %-8s %3d/%-3d %.1f%%" % (kind, k["ok"], k["n"], 100 * k["accuracy"])
        )
    out.append(
        "  tokens: gateway %d, loaded per task mean %s max %d, full skill set %d,"
        " old startup catalog %d"
        % (
            t["gateway"],
            t["mean_loaded"],
            t["max_loaded"],
            t["full_set"],
            t["baseline_startup"],
        )
    )
    for r in results:
        if r["ok"]:
            continue
        if sealed:
            out.append("  miss %s" % r["id"])
        else:
            out.append(
                "  miss %s [%s] want %s got %s (%s, %s): %s"
                % (
                    r["id"],
                    r["kind"],
                    r["expect"],
                    r["got"],
                    r["lane"],
                    r["reason"],
                    r["prompt"],
                )
            )
    for key, c in summary["gates"].items():
        out.append(
            "  gate %-24s want %-8s got %-8s %s"
            % (key, _fmt(c["want"]), _fmt(c["got"]), "pass" if c["pass"] else "FAIL")
        )
    out.append("RESULT: %s" % ("pass" if summary["pass"] else "FAIL"))
    return "\n".join(out)


def _fmt(v):
    return ("%.4f" % v).rstrip("0").rstrip(".") if isinstance(v, float) else str(v)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--set", default="golden", choices=("golden", "holdout"))
    ap.add_argument("--json", action="store_true", help="print the summary as JSON")
    ap.add_argument("--root", default=os.path.dirname(HERE), help="repo root")
    args = ap.parse_args(argv)
    root = os.path.abspath(args.root)
    sealed = args.set == "holdout"
    try:
        gates = load_gates(os.path.join(root, DOCS, "gates.yaml"))
        path = os.path.join(root, DOCS, "%s.jsonl" % args.set)
        if sealed:
            try:
                digest = hashlib.sha256(open(path, "rb").read()).hexdigest()
            except OSError as exc:
                raise InputError("cannot read %s: %s" % (path, exc))
            if digest != gates.get("holdout_sha256"):
                raise InputError(
                    "holdout sha256 %s does not match gates.yaml; refused" % digest
                )
        rows = load_rows(path)
        try:
            entries = manifest.load(root)
        except Exception as exc:  # fail closed, like the router
            raise InputError("manifest refused: %s" % exc)
        results = score(rows, entries, root)
        summary = summarize(results, entries, gates, args.set)
    except InputError as exc:
        print("benchmark_routing: %s" % exc, file=sys.stderr)
        return 2
    if args.json:
        if not sealed:
            summary["misses"] = [r for r in results if not r["ok"]]
        else:
            summary["misses"] = [r["id"] for r in results if not r["ok"]]
        print(json.dumps(summary, indent=2, sort_keys=True))
    else:
        print(report(summary, results, sealed))
    return 0 if summary["pass"] else 1


if __name__ == "__main__":
    sys.exit(main())
