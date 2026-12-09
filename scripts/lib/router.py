#!/usr/bin/env python3
"""AgentKit router: a code gate that picks a lane and at most two skills.

Plain Python runs before the model sees a prompt: no model call and no
embeddings, so a greeting costs no skill tokens at all.

Stage 1 is the lane gate. It reads only the raw message and does no I/O:
  G0  greeting or acknowledgement ("hi", "thanks", "ok", an emoji, nothing)
  G1  short question: under 10 words, no task verb, no skill-shaped token
  G4  factory run: orchestrate, fan out, a scope number, a full release
  G2  any other task; it becomes G3 when two skills are picked
G0 and G1 stop there: no manifest read, no skill.

Stage 2 reads skills/manifest.json through manifest.load(), which fails
closed: a refused manifest loads zero skills and names the repair command,
never the whole set. Then, in order:
  1. skills named explicitly (/name, a hyphenated name, `name`, "name skill")
  2. the top match: 10 per trigger phrase found, plus IDF-weighted overlap
     with the description and the name (name words count double)
  3. a second skill only when both matches are strong
A third strong match is suggested, never loaded: the user decides. Ties
break by name, so a message always routes the same way. The router never
reads a skill body and a skill never loads another: a need found mid-task
comes back through `need`, which picks one skill.

Every decision is one JSONL line: lane, skills, summed tokens_est, the
sha256 of the message and the reason; never the message itself. The log is
$AGENTKIT_USAGE_LOG, else $AGENTKIT_DATA_DIR/usage.jsonl, else
~/.agentkit/usage.jsonl (folder 0700, file 0600).

  router.py route "<message>"   decide and print the decision as JSON
  router.py need "<need>"       one skill for a need found mid-task
  router.py hook                Claude Code UserPromptSubmit hook (stdin)
  router.py gateway             print the always-on gateway text
  router.py hooks add|remove|check SETTINGS [--python CMD] [--backup-dir DIR]
                                register (or drop) the gateway as a
                                SessionStart hook and the router as a
                                UserPromptSubmit hook in a Claude Code
                                settings.json; idempotent, backs up first,
                                refuses a file it cannot parse
  router.py hooks repoint SETTINGS OLD NEW [--backup-dir DIR]
                                point every hook (and statusLine) command
                                that runs a file under OLD at NEW instead;
                                installers call it before removing a link
  router.py --selftest

Stdlib only, Python 3.8+.
"""

import hashlib
import json
import math
import os
import re
import shlex
import sys
import time

LIB = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.dirname(os.path.dirname(LIB))
ROUTER = os.path.abspath(__file__)
LOG_VERSION = 1
MAX_SKILLS = 2
TRIGGER = 10.0  # score per trigger phrase found in the message
NAME = 1.5  # weight of a skill-name word against a description word
T_LOAD = 6.0  # least score that loads a skill
T_STRONG = 8.0  # least score for a second skill, which must also reach
RATIO = 0.6  # this share of the top score
CLIP = 8192  # a longer message routes on its head and tail
ACK_MAX = 6  # most words in a greeting or acknowledgement
G1_MAX = 9  # most words in a G1 short question

WORD_RE = re.compile(r"[a-z0-9]+(?:['-][a-z0-9]+)*")
SLASH_RE = re.compile(r"(?:^|[\s(\[`\"'])/([a-z0-9][a-z0-9-]*)")
TICK_RE = re.compile(r"`([a-z0-9][a-z0-9-]*)`")
LEAD_RE = re.compile(r"\s*/(?:[a-z0-9-]+:)?([a-z0-9][a-z0-9-]*)(?=\s|$)")
FACTORY_RE = re.compile(
    r"\b(?:orchestrat\w*|fan[ -]out|factory run|multi-scope|all scopes"
    r"|scope \d+|full (?:release|audit)|cut a release|whole repo"
    r"|entire (?:repo|codebase)|end-to-end build)\b"
)
ACK = frozenset(
    "hi hello hey hiya yo howdy thanks thank you thx ty cheers ok okay k kk "
    "cool great nice good morning afternoon evening night gm gn bye goodbye "
    "later see ya yes yep yeah yup no nope nah sure got it that sounds "
    "perfect awesome done alright fine np welcome much so there again "
    "appreciated worries lol haha claude all everyone".split()
)
VERBS = (
    "add analyse analyze apply audit automate benchmark build bump change "
    "chart check clean commit compare compress configure convert create debug "
    "delete deploy design diagram document draft draw edit enhance evaluate "
    "export extract fan fix format generate humanise humanize implement "
    "improve install integrate lint load make measure merge migrate monitor "
    "move optimise optimize orchestrate plan plot polish profile publish push "
    "refactor release remember remove rename render repair replace rewrite "
    "review route run scaffold scan score set setup ship sketch spec split "
    "summarise summarize sync test trace train translate tune turn update "
    "upgrade validate verify visualise visualize write"
)
STOP = frozenset(
    "a an the and or but nor of to in on at by for from with without into "
    "onto over under as is are was were be been being am it its this that "
    "these those there here i me my we us our you your he she they them their "
    "what which who whom whose when where why how can could would should will "
    "shall may might must do does did not no yes so if then than too very "
    "just also only even still yet any all some each every other another such "
    "same own more most less few many much one two use used uses using via "
    "per etc about after before again between both during out up while please "
    "want wants need needs help get got let user users ask asks asked".split()
)
GATEWAY = (
    "AgentKit skills load on demand; none are listed. A code router reads "
    "each prompt first. G0 greeting / G1 quick question: no skill; a bare "
    "greeting with nothing pending gets a reply of 20 words or fewer, no "
    "tools. G2-G4 task: the router's note names at most two SKILL.md files; "
    "read only those, once. No note, no skill. A skill never loads another; "
    'mid-task, run python3 "{router}" need "<need>" and read what it names. '
    "A third skill needs the user's yes."
)
# Hosts with no prompt hook (Copilot, Cursor, Antigravity) get the gateway as
# an always-on rule file; with no hook to route each prompt, the rule asks the
# model to run "need" itself before a task.
STATIC = (
    "AgentKit skills load on demand; none are listed. G0 greeting / G1 quick "
    "question: no skill; a bare greeting with nothing pending gets a reply of "
    "20 words or fewer, no tools. G2-G4 task: first run "
    '%s "{router}" need "<the task in a few words>" and read only the '
    "SKILL.md files it names (at most two), once. It names none: no skill. "
    "A skill never loads another; mid-task, run need again for a new need. "
    "A third skill needs the user's yes."
)
HOST_FRONT = {
    "copilot": '---\napplyTo: "**"\n---\n\n',
    "cursor": "---\nalwaysApply: true\n---\n\n",
    "antigravity": "---\ntrigger: always_on\n---\n\n",
}
FACTORY = (
    "Factory run: plan first; give each subagent only its task, its lane "
    'context and at most one skill, picked with: %s need "<need>".'
)
THIRD = 'Also strong: %s. Ask the user before a third skill; on yes run: %s need "%s".'
ALSO_NAMED = (
    "Also named: %s. Read each later, one at a time, when the task reaches "
    'it: %s need "<name>".'
)
REFUSED = (
    "AgentKit router: the skill manifest was refused, so no skill is "
    "loaded. Work without skills and tell the user to run: %s"
)
USAGE = (
    'usage: router.py route "<message>" | need "<need>" | hook'
    " | gateway [--host copilot|cursor|antigravity [--python CMD] [--out FILE]]"
    " | hooks add|remove|check SETTINGS [--python CMD] [--backup-dir DIR]"
    " | hooks repoint SETTINGS OLD NEW [--backup-dir DIR]"
    " | --selftest"
)
HOOK_EVENTS = (("SessionStart", "gateway"), ("UserPromptSubmit", "hook"))
OURS_RE = re.compile(r'scripts[/\\]lib[/\\]router\.py"?\s+(?:gateway|hook)\s*$')


def _warn(message):
    print("agentkit router: %s" % message, file=sys.stderr)


def _command():
    return 'python3 "%s"' % ROUTER


def _stem(word):
    """Crude suffix strip; both sides of a match go through it."""
    if "-" in word or word.isdigit():
        return word
    for suffix in ("ing", "ed", "es", "s"):
        if (
            word.endswith(suffix)
            and not word.endswith("ss")
            and len(word) - len(suffix) >= 3
        ):
            word = word[: -len(suffix)]
            break
    if len(word) > 3 and word[-1] == word[-2] and word[-1] not in "aeiouls":
        word = word[:-1]
    if len(word) > 3 and word.endswith("e"):
        word = word[:-1]
    return word


VERB_STEMS = frozenset(_stem(v) for v in VERBS.split())


def _words(text):
    """Lowercase words; an apostrophe ends one (pr-review's is pr-review)."""
    text = text.lower().replace("’", "'")
    return [w.split("'")[0] for w in WORD_RE.findall(text)]


def _terms(words):
    """Stems that carry meaning; a hyphenated word counts whole and by part."""
    out = set()
    for w in words:
        for part in [w] + (w.split("-") if "-" in w else []):
            if len(part) > 1 and part not in STOP:
                out.add(_stem(part))
    return out


def _seq(words):
    return [_stem(w) for w in words if len(w) > 1 and w not in STOP]


def _lane(words, lower):
    """Stage 1, cheapest lane first: G0, G1, then G4, else G2."""
    if len(words) <= ACK_MAX and all(w in ACK for w in words):
        if not any(c.isalpha() for c in WORD_RE.sub(" ", lower)):
            return "G0"
    shaped = (
        "`" in lower
        or SLASH_RE.search(lower) is not None
        or any("-" in w or w in ("skill", "skills") for w in words)
    )
    verb = any(_stem(w) in VERB_STEMS for w in words)
    if len(words) <= G1_MAX and not shaped and not verb:
        return "G1"
    return "G4" if FACTORY_RE.search(lower) else "G2"


def _explicit(lower, words, names):
    found = {m.group(1) for m in SLASH_RE.finditer(lower)}
    found.update(m.group(1) for m in TICK_RE.finditer(lower))
    found.update(w for w in words if "-" in w)
    for i, w in enumerate(words):
        if w in ("skill", "skills"):
            found.update(words[max(i - 1, 0) : i + 2])
    return {n for n in found if n in names}


def _index(entries):
    skills, df = [], {}
    for e in entries:
        weights = dict.fromkeys(_terms(_words(e["description"])), 1.0)
        for part in e["name"].split("-"):
            if part != "ext" and len(part) > 1 and part not in STOP:
                weights[_stem(part)] = NAME
        triggers = [tuple(_seq(_words(t))) for t in e["triggers"]]
        skills.append((e, weights, [t for t in triggers if t]))
        for t in weights:
            df[t] = df.get(t, 0) + 1
    n = len(entries)
    return skills, {t: math.log(n / c) for t, c in df.items()}


def _rank(entries, words):
    """[(score, name)] above zero, best first; ties break by name."""
    skills, idf = _index(entries)
    terms, seq = _terms(words), _seq(words)
    starts = {}
    for i, s in enumerate(seq):
        starts.setdefault(s, []).append(i)
    ranked = []
    for e, weights, triggers in skills:
        hits = sum(
            1
            for t in triggers
            if any(tuple(seq[i : i + len(t)]) == t for i in starts.get(t[0], ()))
        )
        overlap = sorted(terms & weights.keys())  # fixed order, fixed float sum
        score = TRIGGER * hits + sum(idf[t] * weights[t] for t in overlap)
        if score > 0:
            ranked.append((round(score, 6), e["name"]))
    ranked.sort(key=lambda r: (-r[0], r[1]))
    return ranked


def _load(root):
    if LIB not in sys.path:
        sys.path.insert(0, LIB)
    import manifest

    return manifest.load(root)


def repair(root=REPO_ROOT):
    return 'python3 "%s"' % os.path.join(os.fspath(root), "scripts", "build.py")


def _decision(root, lane, reason, picked=(), note="", refused=""):
    picked = list(picked)
    if lane == "G2" and len(picked) == 2:
        lane = "G3"
    return {
        "lane": lane,
        "reason": reason,
        "skills": [e["name"] for e in picked],
        "paths": [
            os.path.normpath(os.path.join(os.fspath(root), e["path"])) for e in picked
        ],
        "sizes": [e["tokens_est"] for e in picked],
        "tokens_est": sum(e["tokens_est"] for e in picked),
        "note": note,
        "refused": refused,
        "repair": repair(root) if refused else "",
    }


def decide(message, root=REPO_ROOT, loader=None, need=False):
    """Pick a lane and at most two skills; `need` picks one, lane skipped."""
    text = message
    if len(text) > 2 * CLIP:
        text = text[:CLIP] + "\n" + text[-CLIP:]
    lower, words = text.lower(), _words(text)
    lane = "G2" if need else _lane(words, lower)
    if lane == "G0":
        return _decision(root, lane, "greeting")
    try:
        entries = (loader or _load)(root)
    except Exception as exc:  # fail closed: any refusal loads zero skills
        if lane == "G1":  # a short question loads nothing either way
            return _decision(root, lane, "short question")
        refused = str(exc) or type(exc).__name__
        return _decision(root, lane, "manifest refused", refused=refused)
    scores = _rank(entries, words)
    if lane == "G1":  # a short question loads a skill only on trigger strength
        if not scores or scores[0][0] < TRIGGER:
            return _decision(root, lane, "short question")
        lane = "G2"
    by_name = {e["name"]: e for e in entries}
    slash = None if need else LEAD_RE.match(lower)
    if slash:  # the host runs a leading /command itself
        e = by_name.get(slash.group(1))
        if e:
            return _decision(root, lane, "slash command", [e])
        return _decision(root, lane, "host command")
    limit = 1 if need else MAX_SKILLS
    named = sorted(_explicit(lower, words, by_name))
    if named:
        note = ""
        if len(named) > limit:
            note = ALSO_NAMED % (", ".join(named[limit:]), _command())
        picked = [by_name[n] for n in named[:limit]]
        return _decision(root, lane, "explicit name", picked, note)
    ranked = [r for r in scores if r[0] >= T_LOAD]
    if not ranked:
        return _decision(root, lane, "no match")
    top = ranked[0][0]
    strong = [r for r in ranked if r[0] >= T_STRONG and r[0] >= RATIO * top]
    picked = ranked[:1] + (strong[1:2] if limit > 1 else [])
    note = ""
    if len(picked) == 2 and len(strong) > 2:
        note = THIRD % (strong[2][1], _command(), strong[2][1])
    reason = "two strong matches" if len(picked) == 2 else "match"
    return _decision(root, lane, reason, [by_name[n] for _, n in picked], note)


def log_path():
    if os.environ.get("AGENTKIT_USAGE_LOG"):
        return os.environ["AGENTKIT_USAGE_LOG"]
    base = os.environ.get("AGENTKIT_DATA_DIR") or os.path.join(
        os.path.expanduser("~"), ".agentkit"
    )
    return os.path.join(base, "usage.jsonl")


def record(decision, message, via, path=None):
    """Append one JSONL line; the message is kept only as its sha256."""
    line = {
        "ts": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "v": LOG_VERSION,
        "via": via,
        "lane": decision["lane"],
        "skills": decision["skills"],
        "tokens_est": decision["tokens_est"],
        "task_sha256": hashlib.sha256(
            message.encode("utf-8", "surrogatepass")
        ).hexdigest(),
        "reason": decision["reason"],
    }
    data = (json.dumps(line, sort_keys=True, separators=(",", ":")) + "\n").encode(
        "utf-8"
    )
    path = path or log_path()
    flags = os.O_WRONLY | os.O_APPEND | os.O_CREAT
    flags |= getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_BINARY", 0)
    try:
        folder = os.path.dirname(path)
        if folder:
            os.makedirs(folder, mode=0o700, exist_ok=True)
        fd = os.open(path, flags, 0o600)
        try:
            os.write(fd, data)  # one write per line: appends never interleave
        finally:
            os.close(fd)
    except OSError as exc:
        _warn("usage log not written (%s)" % (exc.strerror or exc))


def note_text(d):
    """The context note for the model; empty means add nothing."""
    if d["reason"] == "slash command":
        return ""  # the host loads a /skill itself
    if d["refused"]:
        return REFUSED % d["repair"]  # no refusal detail reaches the model
    parts = [FACTORY % _command()] if d["lane"] == "G4" else []
    reads = ["%s (~%d tokens)" % ps for ps in zip(d["paths"], d["sizes"])]
    if reads:
        parts.append("Read %s before you start." % reads[0])
    if len(reads) > 1:
        parts.append("Read %s when the task reaches its part." % reads[1])
    if d["note"]:
        parts.append(d["note"])
    if not parts:
        return ""
    return "AgentKit router %s (%s): %s" % (d["lane"], d["reason"], " ".join(parts))


def hook_output(raw, root=REPO_ROOT, loader=None, path=None):
    """UserPromptSubmit: stdin JSON in, hook JSON out ("" adds nothing)."""
    try:
        prompt = json.loads(raw).get("prompt")
    except (ValueError, AttributeError):
        prompt = None
    if not isinstance(prompt, str):
        _warn("hook input has no prompt; nothing routed")
        return ""
    d = decide(prompt, root, loader)
    record(d, prompt, "hook", path)
    text = note_text(d)
    if not text:
        return ""
    out = {
        "hookSpecificOutput": {
            "hookEventName": "UserPromptSubmit",
            "additionalContext": text,
        }
    }
    if d["refused"]:
        detail = " ".join(d["refused"].split())[:200]
        out["systemMessage"] = (
            "AgentKit: skill manifest refused (%s); no skill loaded. Repair: %s"
            % (detail, d["repair"])
        )
    return json.dumps(out)


def gateway_text():
    return GATEWAY.replace("{router}", ROUTER)


def static_gateway_text(host, python="python3"):
    """The gateway as a rule file for a host with no prompt hook.

    Quoted like a hook command (_handler); a quote or control character in
    either path would break out of the command, so it is refused.
    """
    for value in (ROUTER, python):
        if re.search(r'["\x00-\x1f]', value):
            raise ValueError("refusing a gateway rule for path %r" % value)
    python = python.replace("\\", "/")
    if not re.match(r"^[\w./:-]+$", python):
        python = '"%s"' % python
    text = (STATIC % python).replace("{router}", ROUTER.replace("\\", "/"))
    return HOST_FRONT[host] + text


class SettingsError(ValueError):
    """A settings.json the hooks command will not touch."""


def _ours(handler):
    return isinstance(handler, dict) and bool(
        OURS_RE.search(str(handler.get("command", "")))
    )


def _handler(python, action):
    # Claude Code runs a hook through a shell (Git Bash on Windows): forward
    # slashes survive every shell, and any path beyond plain name characters
    # is quoted.
    python = python.replace("\\", "/")
    if not re.match(r"^[\w./:-]+$", python) and not python.startswith('"'):
        python = '"%s"' % python
    command = '%s "%s" %s' % (python, ROUTER.replace("\\", "/"), action)
    return {"type": "command", "command": command, "timeout": 10}


def _wanted(python):
    return sorted(
        (event, json.dumps(_handler(python, action), sort_keys=True))
        for event, action in HOOK_EVENTS
    )


def _groups(data):
    hooks = data.get("hooks")
    for event, groups in hooks.items() if isinstance(hooks, dict) else ():
        for group in groups if isinstance(groups, list) else ():
            handlers = group.get("hooks") if isinstance(group, dict) else None
            if isinstance(handlers, list):
                yield event, handlers


def _registered(data):
    return sorted(
        (event, json.dumps(h, sort_keys=True))
        for event, handlers in _groups(data)
        for h in handlers
        if _ours(h)
    )


def _load_settings(path):
    """The settings as a dict, {} when absent; refuses a shape it cannot edit."""
    try:
        with open(path, encoding="utf-8") as fh:
            text = fh.read()
    except FileNotFoundError:
        return {}
    try:
        data = json.loads(text) if text.strip() else {}
    except ValueError as exc:
        raise SettingsError("not valid JSON (%s)" % exc)
    if not isinstance(data, dict):
        raise SettingsError("the top level is not an object")
    hooks = data.get("hooks", {})
    if not isinstance(hooks, dict):
        raise SettingsError('"hooks" is not an object')
    for event, _ in HOOK_EVENTS:
        if not isinstance(hooks.get(event, []), list):
            raise SettingsError('"hooks.%s" is not a list' % event)
    return data


def _strip_ours(data):
    """A copy without agentkit router handlers; drops only what that empties."""
    data = json.loads(json.dumps(data))
    hooks = data.get("hooks")
    if not isinstance(hooks, dict):
        return data
    emptied = False
    for event in list(hooks):
        groups = hooks[event]
        if not isinstance(groups, list):
            continue
        kept = []
        for group in groups:
            handlers = group.get("hooks") if isinstance(group, dict) else None
            if not isinstance(handlers, list) or not any(map(_ours, handlers)):
                kept.append(group)
                continue
            rest = [h for h in handlers if not _ours(h)]
            if rest:
                kept.append(dict(group, hooks=rest))
        if groups and not kept:
            del hooks[event]
            emptied = True
        else:
            hooks[event] = kept
    if emptied and not hooks:
        del data["hooks"]
    return data


def _write_settings(path, data, backup_dir):
    """Back up (when asked), then replace atomically, keeping the file mode."""
    import shutil
    import tempfile

    target = os.path.realpath(path)  # a symlinked settings.json stays a link
    folder = os.path.dirname(target)
    try:
        mode = os.stat(target).st_mode & 0o777
    except FileNotFoundError:
        mode = None
    if mode is not None and backup_dir:
        os.makedirs(backup_dir, mode=0o700, exist_ok=True)
        os.chmod(backup_dir, 0o700)
        name = os.path.basename(target)
        dest, n = os.path.join(backup_dir, name), 0
        while os.path.lexists(dest):
            n += 1
            dest = os.path.join(backup_dir, "%s.%d" % (name, n))
        shutil.copy2(target, dest)
    os.makedirs(folder, mode=0o700, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".agentkit-", suffix=".tmp", dir=folder)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(data, fh, indent=2, ensure_ascii=False)
            fh.write("\n")
            fh.flush()
            os.fsync(fh.fileno())
        os.chmod(tmp, 0o600 if mode is None else mode)
        os.replace(tmp, target)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def hooks_main(action, path, opts):
    """hooks add|remove|check: 0 done or unchanged, 2 refused (nothing written)."""
    python, backup_dir = "python3", None
    while opts:
        if len(opts) < 2 or opts[0] not in ("--python", "--backup-dir"):
            print(USAGE, file=sys.stderr)
            return 2
        if opts[0] == "--python":
            python = opts[1]
        else:
            backup_dir = opts[1]
        opts = opts[2:]
    try:
        data = _load_settings(path)
        if action == "check":
            have = _registered(data)
            state = "registered" if have == _wanted(python) else "not registered"
            print(
                "agentkit hooks: %s"
                % ("stale" if have and state != "registered" else state)
            )
            return 0
        if action == "add":
            new = data if _registered(data) == _wanted(python) else _strip_ours(data)
            if new is not data:
                for event, act in HOOK_EVENTS:
                    group = {"hooks": [_handler(python, act)]}
                    new.setdefault("hooks", {}).setdefault(event, []).append(group)
        else:
            new = _strip_ours(data)
        if new == data:
            print("agentkit hooks: %s unchanged" % path)
            return 0
        _write_settings(path, new, backup_dir)
    except (OSError, SettingsError) as exc:
        _warn("%s refused: %s; nothing written" % (path, exc))
        return 2
    print(
        "agentkit hooks: %s %s"
        % ("added to" if action == "add" else "removed from", path)
    )
    return 0


def _repointer(old, new):
    """A function rewriting OLD (and its ~ and $HOME forms) to NEW in a command.

    OLD counts only as a whole path prefix: at the start or after a space, a
    quote, = or :, and before a separator, a space, a quote or the end; case
    is ignored on Windows. NEW is written to fit the quoting it lands in;
    ValueError when it cannot be.
    """
    new = new.replace("\\", "/")  # forward slashes survive every shell
    olds = {old, old.replace("\\", "/")}
    home = os.path.expanduser("~")
    for o in list(olds):
        for h in (home, home.replace("\\", "/")):
            if (
                len(o) > len(h)
                and os.path.normcase(o[: len(h)]) == os.path.normcase(h)
                and o[len(h)] in "/\\"
            ):
                rest = o[len(h) :]
                olds.update(("~" + rest, "$HOME" + rest, "${HOME}" + rest))
    alt = "|".join(re.escape(o) for o in sorted(olds, key=len, reverse=True))
    pattern = re.compile(
        r"""(?:^|(?<=[\s"'=:]))(?:%s)(?=[/\\\s"']|$)""" % alt,
        re.IGNORECASE if os.name == "nt" else 0,
    )

    def fit(match):
        before = match.string[match.start() - 1] if match.start() else ""
        if before == "'":
            if "'" in new:
                raise ValueError("%s cannot go inside single quotes" % new)
            return new
        if before == '"':
            if re.search(r'["$`]', new):
                raise ValueError("%s cannot go inside double quotes" % new)
            return new
        quoted = shlex.quote(new)
        if quoted != new and not re.search(r'["$`]', new):
            quoted = '"%s"' % new  # as _handler quotes: Git Bash and cmd alike
        return quoted

    return lambda command: pattern.sub(fit, command)


def repoint_main(path, old, new, opts):
    """hooks repoint: 0 done or nothing runs a file under OLD, 2 refused."""
    if (opts and opts[:1] != ["--backup-dir"]) or len(opts) not in (0, 2):
        print(USAGE, file=sys.stderr)
        return 2
    backup_dir = opts[1] if opts else None
    try:
        if not (os.path.isabs(old) and os.path.isabs(new)):
            raise ValueError("OLD and NEW must be absolute paths")
        if re.search(r"[\x00-\x1f]", old + new):
            raise ValueError("a path holds a control character")
        fix = _repointer(old, new)
        data = _load_settings(path)
        new_data = json.loads(json.dumps(data))
        handlers = [h for _, hs in _groups(new_data) for h in hs]
        handlers.append(new_data.get("statusLine"))
        count = 0
        for handler in handlers:
            command = handler.get("command") if isinstance(handler, dict) else None
            if isinstance(command, str) and fix(command) != command:
                handler["command"] = fix(command)
                count += 1
        if not count:
            print("agentkit hooks: %s unchanged" % path)
            return 0
        _write_settings(path, new_data, backup_dir)
    except (OSError, SettingsError, ValueError) as exc:
        _warn("%s refused: %s; nothing written" % (path, exc))
        return 2
    print(
        "agentkit hooks: repointed %d command(s) in %s from %s to %s"
        % (count, path, old, new)
    )
    return 0


def _p95(fn, runs=200):
    times = []
    for _ in range(runs):
        start = time.perf_counter()
        fn()
        times.append(time.perf_counter() - start)
    times.sort()
    return times[int(0.95 * (runs - 1))] * 1000.0


def selftest():
    """In-process checks; prints one summary line, returns the exit code."""
    import contextlib
    import io
    import shutil
    import tempfile
    from pathlib import Path

    if LIB not in sys.path:
        sys.path.insert(0, LIB)
    import manifest

    failures, total = [], [0]

    def check(label, ok):
        total[0] += 1
        if not ok:
            failures.append(label)

    reads = []

    def no_read(root):
        reads.append(root)
        raise AssertionError("stage 1 lanes must not read the manifest")

    for msg in (
        "hi",
        "hello",
        "thanks",
        "good morning",
        "ok",
        "Thank you so much!",
        "\U0001f44d",
        "",
    ):
        d = decide(msg, loader=no_read)
        check("G0 %r" % msg, (d["lane"], d["skills"], d["refused"]) == ("G0", [], ""))
    for msg in ("what is RAG?", "how does the router work", "is CI green yet"):
        d = decide(msg, loader=no_read)
        check("G1 %r" % msg, (d["lane"], d["skills"], d["refused"]) == ("G1", [], ""))
    check("G0 reads no manifest", len(reads) == 3)

    ties = [
        {"name": "b-x", "description": "zeta words", "triggers": []},
        {"name": "a-x", "description": "zeta words", "triggers": []},
        {"name": "c-y", "description": "other", "triggers": []},
    ]
    check("ties break by name", [n for _, n in _rank(ties, ["zeta"])] == ["a-x", "b-x"])

    skills = (
        (
            "alpha-review",
            "Review pull requests for correctness bugs.",
            ["review pull request"],
            "Also load beta-chart and run /gamma.\n",
        ),
        ("beta-chart", "Design honest charts.", ["chart"], "Charts.\n"),
        ("delta-docs", "Write docs.", ["readme"], "Docs.\n"),
        ("gamma", "Notes on gamma rays.", [], "Gamma.\n"),
        ("omega-quiet", "Unrelated placeholder.", [], "Quiet.\n"),
    )
    cases = (  # message, need, lane, skills, reason
        ("please review pull request 12 for bugs", 0, "G2", ["alpha-review"], "match"),
        (
            "review pull request 12 and add a chart to it",
            0,
            "G3",
            ["alpha-review", "beta-chart"],
            "two strong matches",
        ),
        ("use `gamma` here and summarize it", 0, "G2", ["gamma"], "explicit name"),
        ("run the gamma skill on these notes", 0, "G2", ["gamma"], "explicit name"),
        (
            "apply beta-chart and alpha-review and delta-docs",
            0,
            "G3",
            ["alpha-review", "beta-chart"],
            "explicit name",
        ),
        ("/alpha-review 12", 0, "G2", ["alpha-review"], "slash command"),
        ("/compact", 0, "G2", [], "host command"),
        (
            "deploy the kubernetes cluster to production tonight",
            0,
            "G2",
            [],
            "no match",
        ),
        (
            "orchestrate the full release and review pull request flow",
            0,
            "G4",
            ["alpha-review"],
            "match",
        ),
        ("review pull request and add a chart", 1, "G2", ["alpha-review"], "match"),
        (
            "review pull request, add a chart and update the readme",
            0,
            "G3",
            ["alpha-review", "beta-chart"],
            "two strong matches",
        ),
        ("where is the readme now", 0, "G2", ["delta-docs"], "match"),
        ("what is a gamma ray", 0, "G1", [], "short question"),
    )
    g0 = g2 = -1.0
    tmp = Path(tempfile.mkdtemp(prefix="agentkit-router-"))
    try:
        good, bad = tmp / "good", tmp / "bad"
        log = str(tmp / "log" / "usage.jsonl")
        for root in (good, bad):
            records = []
            for name, desc, triggers, body in skills:
                folder = root / "skills" / name
                folder.mkdir(parents=True)
                (folder / "SKILL.md").write_text(
                    "---\nname: %s\n---\n%s" % (name, body)
                )
                meta = {
                    "name": name,
                    "description": desc,
                    "version": "0.1.0",
                    "triggers": triggers,
                }
                records.append({"dir": folder, "meta": meta, "body": body})
            (root / manifest.REL_PATH).write_bytes(manifest.render(root, records))
        (bad / manifest.REL_PATH).write_text(
            '{"schema": 1, "digest": "0", "entries": []}'
        )

        got = {}
        for msg, need, lane, names, reason in cases:
            d = got[msg] = decide(msg, good, need=bool(need))
            check(
                "route %r" % msg,
                (d["lane"], d["skills"], d["reason"]) == (lane, names, reason),
            )
        check(
            "a skill body never loads a skill",
            got[cases[0][0]]["skills"] == ["alpha-review"],
        )
        check("explicit cap names the rest", "delta-docs" in got[cases[4][0]]["note"])
        check(
            "third strong match only suggested",
            "delta-docs" in got[cases[10][0]]["note"],
        )
        check("factory note on G4", "Factory run" in note_text(got[cases[8][0]]))
        check("same message, same route", decide(cases[1][0], good) == got[cases[1][0]])
        g3 = got[cases[1][0]]
        check("tokens_est is the sum", g3["tokens_est"] == sum(g3["sizes"]) > 0)

        d = decide(cases[0][0], bad)
        check("edited manifest refused", "digest mismatch" in d["refused"])
        check("refusal loads nothing", (d["skills"], d["tokens_est"]) == ([], 0))
        d = decide(cases[0][0], tmp / "none")
        check(
            "missing manifest refused", "cannot read" in d["refused"] and not d["paths"]
        )

        def hook(payload, root=good):
            out = hook_output(payload, root, path=log)
            return json.loads(out) if out else {}

        check("hook silent on G0", hook('{"prompt": "hi"}') == {})
        ctx = hook(json.dumps({"prompt": cases[0][0]})).get("hookSpecificOutput", {})
        check(
            "hook names the skill path",
            ctx.get("hookEventName") == "UserPromptSubmit"
            and os.path.join("alpha-review", "SKILL.md")
            in ctx.get("additionalContext", ""),
        )
        check("hook silent on a /skill", hook('{"prompt": "/alpha-review 12"}') == {})
        out = hook(json.dumps({"prompt": cases[0][0]}), bad)
        refusal = out.get("hookSpecificOutput", {}).get("additionalContext", "")
        check(
            "hook fails closed with the repair command",
            "build.py" in out.get("systemMessage", "")
            and "build.py" in refusal
            and "digest" not in refusal,
        )
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            silent = hook("not json") == {} and hook('{"prompt": 5}') == {}
        check(
            "bad hook input: silent, one stderr line",
            silent and len(err.getvalue().splitlines()) == 2,
        )

        with open(log, encoding="utf-8") as fh:
            raw = fh.read()
        lines = [json.loads(line) for line in raw.splitlines()]
        keys = {
            "ts",
            "v",
            "via",
            "lane",
            "skills",
            "tokens_est",
            "task_sha256",
            "reason",
        }
        check("one log line per hook decision", len(lines) == 4)
        check("log lines hold only the schema", all(set(x) == keys for x in lines))
        check("log never holds the prompt", "review pull request" not in raw)
        check(
            "log hashes the prompt",
            lines[0]["task_sha256"] == hashlib.sha256(b"hi").hexdigest(),
        )
        if os.name != "nt":
            check("log file is 0600", os.stat(log).st_mode & 0o777 == 0o600)
            check(
                "log folder is 0700",
                os.stat(os.path.dirname(log)).st_mode & 0o777 == 0o700,
            )

        check("gateway text within 166 tokens", len(gateway_text()) // 4 <= 166)
        for host, front in sorted(HOST_FRONT.items()):
            text = static_gateway_text(host)
            check(
                "%s gateway rule within 166 tokens" % host,
                len(text) // 4 <= 166
                and text.startswith(front)
                and '"%s" need' % ROUTER.replace("\\", "/") in text,
            )
        check(
            "gateway rule quotes a spaced python",
            '"/opt/my py/python3" "'
            in static_gateway_text("cursor", "/opt/my py/python3"),
        )
        try:
            static_gateway_text("cursor", 'py"; rm -rf ~; "')
            check("gateway rule refuses a quote in the python path", False)
        except ValueError:
            check("gateway rule refuses a quote in the python path", True)

        hk = tmp / "hooks"
        hk.mkdir()
        sp, bk = hk / "settings.json", str(hk / "backups")
        want = _wanted("python3")

        def hooks_run(*args):
            quiet = io.StringIO()
            with contextlib.redirect_stdout(quiet), contextlib.redirect_stderr(quiet):
                return main(["hooks"] + [str(a) for a in args])

        def saved(path=sp):
            return json.loads(Path(path).read_text(encoding="utf-8"))

        check(
            "hooks add creates settings with both hooks",
            hooks_run("add", sp, "--backup-dir", bk) == 0
            and _registered(saved()) == want,
        )
        if os.name != "nt":
            check(
                "new settings file is 0600", os.stat(str(sp)).st_mode & 0o777 == 0o600
            )
        first = sp.read_bytes()
        check(
            "hooks add is idempotent, no backup of a new file",
            hooks_run("add", sp, "--backup-dir", bk) == 0
            and sp.read_bytes() == first
            and not os.path.exists(bk),
        )
        stale = {
            "model": "keep",
            "hooks": {
                "UserPromptSubmit": [
                    {
                        "hooks": [
                            {
                                "type": "command",
                                "command": 'python3 "/old/kit/scripts/lib/router.py" hook',
                            },
                            {"type": "command", "command": "echo keep"},
                        ]
                    }
                ],
                "Stop": [{"hooks": [{"type": "command", "command": "echo stop"}]}],
            },
        }
        sp.write_text(json.dumps(stale), encoding="utf-8")
        hooks_run("add", sp, "--backup-dir", bk)
        got = saved()
        commands = [
            h.get("command") for _, hs in _groups(got) for h in hs if not _ours(h)
        ]
        check(
            "hooks add replaces a stale path, keeps the rest",
            _registered(got) == want
            and got["model"] == "keep"
            and sorted(commands) == ["echo keep", "echo stop"],
        )
        check("hooks back up only a file they change", len(os.listdir(bk)) == 1)
        hooks_run("remove", sp)
        got = saved()
        check(
            "hooks remove drops only its own entries",
            _registered(got) == []
            and "SessionStart" not in got["hooks"]
            and got["hooks"]["Stop"] == stale["hooks"]["Stop"]
            and [h["command"] for _, hs in _groups(got) for h in hs]
            == ["echo keep", "echo stop"],
        )
        sp.write_text("{not json", encoding="utf-8")
        check(
            "hooks refuse bad JSON and write nothing",
            hooks_run("add", sp) == 2
            and hooks_run("check", sp) == 2
            and sp.read_text(encoding="utf-8") == "{not json",
        )
        if os.name != "nt":
            real, link = hk / "real.json", hk / "link.json"
            real.write_text("{}", encoding="utf-8")
            os.symlink(str(real), str(link))
            hooks_run("add", link)
            check(
                "hooks write through a symlinked settings.json",
                link.is_symlink() and _registered(saved(real)) == want,
            )
        win = _handler("C:\\Program Files\\Python312\\python.exe", "hook")["command"]
        check(
            "hook command quotes a Windows python, forward slashes",
            win.startswith('"C:/Program Files/Python312/python.exe" "')
            and "\\" not in win,
        )
        real = decide("use pr-review on this diff")
        check("real manifest loads", real["refused"] == "")
        check("explicit name on the real manifest", real["skills"] == ["pr-review"])
        check(
            "/skill on the real manifest",
            decide("/pr-review 12")["reason"] == "slash command",
        )
        g0 = _p95(lambda: decide("good morning"))
        g2 = _p95(lambda: decide("write a dbt model with freshness and volume checks"))
        check("G0 p95 %.2f ms <= 40" % g0, g0 <= 40.0)
        check("G2 p95 %.2f ms <= 40" % g2, g2 <= 40.0)
    finally:
        shutil.rmtree(str(tmp), ignore_errors=True)

    for label in failures:
        print("FAIL %s" % label)
    if failures:
        print("router selftest: %d of %d checks failed" % (len(failures), total[0]))
        return 1
    print(
        "router selftest: %d checks passed (p95 in-process: G0 %.2f ms, G2 %.2f ms)"
        % (total[0], g0, g2)
    )
    return 0


def main(argv):
    if argv == ["--selftest"]:
        return selftest()
    if argv == ["gateway"]:
        print(gateway_text())
        return 0
    if argv[:2] == ["gateway", "--host"] and len(argv) in (3, 5, 7):
        opts = dict(zip(argv[3::2], argv[4::2]))
        if (
            argv[2] not in HOST_FRONT
            or len(opts) * 2 != len(argv) - 3
            or not set(opts) <= {"--python", "--out"}
        ):
            print(USAGE, file=sys.stderr)
            return 2
        try:
            text = static_gateway_text(argv[2], opts.get("--python", "python3"))
        except ValueError as exc:
            _warn(str(exc))
            return 2
        if "--out" not in opts:
            print(text)
            return 0
        # --out writes UTF-8 with LF endings itself, so no shell redirect can
        # re-encode the rule (Windows PowerShell 5.1 `>` writes UTF-16LE).
        with open(opts["--out"], "w", encoding="utf-8", newline="\n") as fh:
            fh.write(text + "\n")
        return 0
    if len(argv) >= 3 and argv[0] == "hooks" and argv[1] in ("add", "remove", "check"):
        return hooks_main(argv[1], argv[2], argv[3:])
    if len(argv) >= 5 and argv[:2] == ["hooks", "repoint"]:
        return repoint_main(argv[2], argv[3], argv[4], argv[5:])
    if argv == ["hook"]:
        try:
            out = hook_output(sys.stdin.buffer.read().decode("utf-8", "replace"))
            if out:
                print(out)
        except Exception as exc:  # a hook must never block the prompt
            _warn("hook failed (%s)" % (exc,))
        return 0
    if len(argv) == 2 and argv[0] in ("route", "need"):
        d = decide(argv[1], need=argv[0] == "need")
        record(d, argv[1], argv[0])
        if argv[0] == "need":
            print(
                note_text(d) or "AgentKit router: no skill matches; work without one."
            )
        else:
            keys = ("lane", "reason", "skills", "tokens_est", "paths", "note")
            print(
                json.dumps(
                    dict(
                        {k: d[k] for k in keys},
                        refused=d["refused"],
                        repair=d["repair"],
                    ),
                    indent=2,
                )
            )
        return 1 if d["refused"] else 0
    print(USAGE, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
