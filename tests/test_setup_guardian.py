"""Tests for the setup-guardian skill (skills/setup-guardian/scripts/doctor.py).

Pure-helper tests use synthetic inputs in tmp dirs; the integration tests at
the bottom run (read-only) against the real repo. Nothing touches the real
$HOME -- explicit tmp home paths are passed everywhere.
"""

import json
import shutil
import sys
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO_ROOT / "skills" / "setup-guardian" / "scripts"))

import doctor  # noqa: E402


# ---------------------------------------------------------------------------
# Pure helpers (synthetic inputs, no repo needed)
# ---------------------------------------------------------------------------


def _make_skill(repo: Path, name: str) -> None:
    d = repo / "skills" / name
    d.mkdir(parents=True, exist_ok=True)
    (d / "SKILL.md").write_text(f"# {name}\n")


def test_iter_skill_names(tmp_path):
    _make_skill(tmp_path, "a")
    _make_skill(tmp_path, "b")
    (tmp_path / "skills" / "empty").mkdir(parents=True)
    assert doctor.iter_skill_names(tmp_path) == ["a", "b"]


def test_iter_skill_names_sorted(tmp_path):
    _make_skill(tmp_path, "zeta")
    _make_skill(tmp_path, "alpha")
    assert doctor.iter_skill_names(tmp_path) == ["alpha", "zeta"]


def test_readme_claimed_count(tmp_path):
    assert doctor.readme_claimed_count("27 skills.") == 27
    assert doctor.readme_claimed_count("no count here") is None


def test_readme_claimed_count_first_match(tmp_path):
    text = "12 skills.\nLater the repo grew to 28 skills.\n"
    assert doctor.readme_claimed_count(text) == 12


def test_agents_table_names(tmp_path):
    text = (
        "# Agents\n\n"
        "## Skill catalog\n\n"
        "| `foo` | 0.1.0 | does foo |\n"
        "| `bar` | 0.2.0 | does bar |\n\n"
        "## Other\n\n"
        "| `baz` | 1.0.0 | not a skill |\n"
    )
    assert doctor.agents_table_names(text) == ["foo", "bar"]


def test_agents_table_names_no_section(tmp_path):
    text = "# Agents\n\n| `foo` | 0.1.0 | x |\n"
    assert doctor.agents_table_names(text) == []


def test_uses_pins_and_ref_kind():
    sha = "a" * 40
    text = (
        f"- uses: actions/checkout@{sha}\n"
        "- uses: actions/setup-python@12345678\n"
        "- uses: actions/upload-artifact@v4\n"
        "- uses: actions/cache@main\n"
    )
    pins = doctor.uses_pins(text)
    assert pins == [
        ("actions/checkout", sha),
        ("actions/setup-python", "12345678"),
        ("actions/upload-artifact", "v4"),
        ("actions/cache", "main"),
    ]
    assert doctor.ref_kind(sha) == "sha"
    assert doctor.ref_kind("12345678") == "malformed"
    assert doctor.ref_kind("v4") == "tag"
    assert doctor.ref_kind("main") == "tag"


def test_known_bad_shas():
    assert "249970729cb0ef3589644e2896644e5dc5ba9c38" in doctor.KNOWN_BAD_SHAS


def test_ci_aggregator_ok():
    fixed = (
        "failed = {k: v for k, v in needs.items() "
        'if v.get("result") not in ("success", "skipped")}'
    )
    ok, msg = doctor.ci_aggregator_ok(fixed)
    assert ok is True
    assert isinstance(msg, str)

    buggy = (
        'failed = {k: v for k, v in needs.items() if v not in ("success", "skipped")}'
    )
    ok, msg = doctor.ci_aggregator_ok(buggy)
    assert ok is False
    assert isinstance(msg, str)


def test_lock_problems():
    good = {"sha": "b" * 40, "license": "MIT"}
    assert doctor.lock_problems(good) == []

    bad_sha = {
        "sha": "249970729cb0ef3589644e2896644e5dc5ba9c38",
        "license": "MIT",
    }
    assert doctor.lock_problems(bad_sha) != []

    missing_license = {"sha": "c" * 40}
    assert doctor.lock_problems(missing_license) != []


def test_subprocess_env_findings():
    bad = 'import subprocess\nsubprocess.run(["ls"], env={"A": "1"})\n'
    findings = doctor.subprocess_env_findings(bad)
    assert any(level == "fail" for _, level, _ in findings)
    assert all(
        isinstance(lineno, int) and isinstance(msg, str) for lineno, _, msg in findings
    )

    ok_inherit = (
        'import os, subprocess\nsubprocess.run(["ls"], env=dict(os.environ, X="1"))\n'
    )
    assert doctor.subprocess_env_findings(ok_inherit) == []

    ok_none = 'import subprocess\nsubprocess.run(["ls"], env=None)\n'
    assert doctor.subprocess_env_findings(ok_none) == []


def test_tool_bases_keys_and_claude_home_override(tmp_path):
    bases = doctor.tool_bases(tmp_path, "linux", {})
    assert set(bases) == {"claude", "copilot", "cursor", "antigravity"}
    assert all(isinstance(p, Path) for p in bases.values())

    override = tmp_path / "custom-claude"
    bases = doctor.tool_bases(tmp_path, "linux", {"CLAUDE_HOME": str(override)})
    assert bases["claude"] == override


def test_tool_bases_darwin_copilot_path(tmp_path):
    bases = doctor.tool_bases(tmp_path, "darwin", {})
    assert bases["copilot"] == tmp_path / ".copilot"
    assert bases["antigravity"] == tmp_path / ".gemini"
    over = doctor.tool_bases(tmp_path, "linux", {"COPILOT_HOME": "/x/c"})
    assert over["copilot"] == Path("/x/c")
    # The legacy VS Code user dir is platform-specific.
    darwin = doctor.legacy_copilot_user_dir(tmp_path, "darwin")
    linux = doctor.legacy_copilot_user_dir(tmp_path, "linux")
    assert darwin != linux
    assert darwin.is_absolute()


def _fake_repo(repo: Path) -> None:
    """Tiny repo: skills alpha (Tier 0) and beta, with dist/ and a manifest."""
    for n, body in (
        ("alpha", "# Alpha\n\nAlpha does one very specific thing for the tests.\n"),
        (
            "beta",
            "# Beta\n\nb1\nb2\nb3 is a longer line to pass the fingerprint floor\n",
        ),
    ):
        d = repo / "skills" / n
        d.mkdir(parents=True)
        (d / "SKILL.md").write_text(
            "---\nname: %s\ndescription: %s skill\n---\n%s" % (n, n, body)
        )
        meta = "---\nname: %s\ndescription: %s skill\n---\nbody\n" % (n, n)
        (repo / "dist" / "claude" / "skills" / n).mkdir(parents=True)
        (repo / "dist" / "claude" / "skills" / n / "SKILL.md").write_text(meta)
        for sub, ext in (
            ("copilot/instructions", ".instructions.md"),
            ("cursor/rules", ".mdc"),
            ("antigravity/rules", ".md"),
        ):
            f = repo / "dist" / sub / (n + ext)
            f.parent.mkdir(parents=True, exist_ok=True)
            f.write_text(meta)
    _make_skill(repo, "gamma")  # no frontmatter, tiny body: no fingerprint
    (repo / "dist/copilot/instructions/_alpha").mkdir()
    agent = repo / "dist/claude/agents/ag.md"
    agent.parent.mkdir(parents=True)
    agent.write_text("---\nname: ag\ndescription: d\ntools: [Read, Bash]\n---\nx\n")
    wf = repo / "dist/antigravity/workflows/ag.md"
    wf.parent.mkdir(parents=True)
    wf.write_text("---\nname: ag\ndescription: d\n---\nx\n")
    entries = [
        {"name": "alpha", "on_demand": False},
        {"name": "beta", "on_demand": True},
    ]
    (repo / "skills" / "manifest.json").write_text(json.dumps({"entries": entries}))
    for rel in ("measure_startup_tokens.py", "lib"):
        src = REPO_ROOT / "scripts" / rel
        dst = repo / "scripts" / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        if src.is_dir():
            shutil.copytree(src, dst, ignore=shutil.ignore_patterns("__pycache__"))
        else:
            shutil.copy(src, dst)


def _link_all(dests) -> None:
    for pairs in dests.values():
        for dest, src in pairs:
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.symlink_to(src)


def test_expected_install_dests_shape(tmp_path, monkeypatch):
    repo = tmp_path / "repo"
    repo.mkdir()
    home = tmp_path / "home"
    home.mkdir()
    dests = doctor.expected_install_dests(repo, home, "linux", {})
    assert set(dests) <= {"claude", "copilot", "cursor", "antigravity"}
    for tool, pairs in dests.items():
        assert isinstance(pairs, list)
        for src, dest in pairs:
            assert isinstance(src, Path) and isinstance(dest, Path)
            assert dest.is_absolute()

    # Layout, mode and plugin awareness on a synthetic repo and HOME.
    _fake_repo(repo)
    for var in ("CLAUDE_HOME", "COPILOT_HOME", "CURSOR_HOME", "ANTIGRAVITY_HOME"):
        monkeypatch.delenv(var, raising=False)
    monkeypatch.setenv("HOME", str(home))
    monkeypatch.setenv("XDG_STATE_HOME", str(home / "state"))
    state = home / "state" / "agentkit"
    state.mkdir(parents=True)
    penv = {"XDG_STATE_HOME": str(home / "state")}

    def counts():
        d = doctor.expected_install_dests(repo, home, "linux", penv)
        return {t: len(p) for t, p in d.items()}

    full = doctor.expected_install_dests(repo, home, "linux", penv)
    assert counts() == {"claude": 3, "copilot": 3, "cursor": 2, "antigravity": 3}
    names = {t: {d.relative_to(home).as_posix() for d, _ in p} for t, p in full.items()}
    assert ".claude/agents/ag.md" in names["claude"]
    assert ".copilot/instructions/_alpha" in names["copilot"]
    assert ".cursor/rules/beta.mdc" in names["cursor"]
    assert ".gemini/config/rules/alpha.md" in names["antigravity"]
    assert ".gemini/antigravity/global_workflows/ag.md" in names["antigravity"]

    (state / "mode").write_text("bogus\n")
    assert doctor.read_mode(state) == "full"
    (state / "mode").write_text("ondemand\n")
    assert doctor.read_mode(state) == "ondemand"
    # On-demand adds one gateway rule per hook-less host (router.py as src).
    assert counts() == {"claude": 1, "copilot": 3, "cursor": 2, "antigravity": 2}
    (repo / "skills" / "manifest.json").write_text("{not json")
    assert doctor.tier0_names(repo) == set()
    assert counts() == {"claude": 0, "copilot": 1, "cursor": 1, "antigravity": 1}
    (state / "mode").unlink()

    # Plugin enabled drops every Claude dest; other keys/values do not count.
    claude = home / ".claude"
    claude.mkdir()
    settings = claude / "settings.json"
    for text, enabled in (
        ("{broken", False),
        ("[]", False),
        ('{"enabledPlugins": []}', False),
        ('{"enabledPlugins": {"agentkit@x": false, "other@x": true}}', False),
        ('{"enabledPlugins": {"agentkit@x": true}}', True),
    ):
        settings.write_text(text)
        assert doctor.plugin_enabled(claude) is enabled
    assert counts()["claude"] == 0 and counts()["cursor"] == 2

    # Report-only checks (global_config, startup_budget, double_listing).
    monkeypatch.setattr(doctor.Path, "home", classmethod(lambda cls: home))
    monkeypatch.setattr(doctor.platform, "system", lambda: "Linux")
    settings.unlink()
    assert doctor.check_double_listing(repo).status == "pass"
    _link_all(doctor.expected_install_dests(repo, home, "linux", penv))
    assert doctor.check_global_config(repo).status == "pass"
    ok = doctor.check_startup_budget(repo)
    assert ok.status == "pass" and "claude=" in ok.message
    # A registered on-demand gateway hook is always-on Claude text too.
    hook = 'python3 "%s" gateway' % (repo / "scripts" / "lib" / "router.py")
    handler = {"type": "command", "command": hook}
    settings.write_text(json.dumps({"hooks": {"SessionStart": [{"hooks": [handler]}]}}))
    claude_tokens = [
        int(r.message.split("claude=")[1].split(",")[0])
        for r in (ok, doctor.check_startup_budget(repo))
    ]
    assert claude_tokens[1] - claude_tokens[0] > 100
    settings.unlink()
    monkeypatch.setattr(doctor, "STARTUP_BUDGET_TOKENS", 10)
    over = doctor.check_startup_budget(repo, fix=True)
    assert over.status == "warn" and "over budget: claude" in over.message
    assert "--ondemand" in over.remediation
    monkeypatch.setattr(doctor, "STARTUP_BUDGET_TOKENS", 667)
    shutil.rmtree(repo / "scripts")
    assert doctor.check_startup_budget(repo).status == "pass"

    settings.write_text('{"enabledPlugins": {"agentkit@m": true}}')
    dbl = doctor.check_double_listing(repo, fix=True)
    assert dbl.status == "warn" and "skills/alpha" in dbl.message
    assert (claude / "skills" / "alpha").is_symlink()  # report only
    for sub in ("skills", "agents"):
        for p in (claude / sub).iterdir():
            p.unlink()
    assert doctor.check_double_listing(repo).status == "pass"
    shutil.rmtree(claude / "agents")
    assert doctor.check_double_listing(repo).status == "pass"

    (claude / "CLAUDE.md").write_text(
        "## Skill catalog\n" + "Alpha does one very specific thing for the tests."
    )
    (home / "AGENTS.md").symlink_to(repo / "skills" / "alpha" / "SKILL.md")
    gc = doctor.check_global_config(repo, fix=True)
    assert gc.status == "warn"
    assert "contains the skill catalog" in gc.message
    assert "symlink into the repo" in gc.message
    (claude / "CLAUDE.md").write_text(
        (repo / "skills/beta/SKILL.md").read_text().split("---\n")[-1]
    )
    gc = doctor.check_global_config(repo)
    assert "skill bodies: beta" in gc.message


def test_classify_dest(tmp_path):
    src_file = tmp_path / "src.txt"
    src_file.write_text("src")
    other_file = tmp_path / "other.txt"
    other_file.write_text("other")

    # (a) valid symlink dest -> src
    ok_dest = tmp_path / "ok.txt"
    ok_dest.symlink_to(src_file)
    assert doctor.classify_dest(ok_dest, src_file) == "ok"

    # (b) symlink to nonexistent target
    dangling = tmp_path / "dangling.txt"
    dangling.symlink_to(tmp_path / "does-not-exist.txt")
    assert doctor.classify_dest(dangling, src_file) == "dangling"

    # (c) nothing at dest
    assert doctor.classify_dest(tmp_path / "missing.txt", src_file) == "missing"

    # (d) symlink to a different existing file
    elsewhere = tmp_path / "elsewhere.txt"
    elsewhere.symlink_to(other_file)
    assert doctor.classify_dest(elsewhere, src_file) == "elsewhere"

    # (e) real directory (a copy, not a symlink)
    src_dir = tmp_path / "srcdir"
    src_dir.mkdir()
    (src_dir / "f.txt").write_text("x")
    copy_dir = tmp_path / "copydir"
    copy_dir.mkdir()
    (copy_dir / "f.txt").write_text("x")
    assert doctor.classify_dest(copy_dir, src_dir) == "copy"


def test_checkresult_defaults():
    r = doctor.CheckResult(name="x", status="pass", message="m")
    assert r.fixed is False
    assert r.remediation == ""


# ---------------------------------------------------------------------------
# check_skill_count fix flow (synthetic repo)
# ---------------------------------------------------------------------------


def _write_skill_count_repo(repo: Path, readme_n: int, json_names, table_names):
    _make_skill(repo, "a")
    _make_skill(repo, "b")
    (repo / "README.md").write_text(f"{readme_n} skills.\n")
    assets = repo / "site" / "assets"
    assets.mkdir(parents=True, exist_ok=True)
    (assets / "skills.json").write_text(json.dumps([{"name": n} for n in json_names]))
    rows = "".join(f"| `{n}` | 0.1.0 | desc |\n" for n in table_names)
    (repo / "AGENTS.md").write_text(f"# Agents\n\n## Skill catalog\n\n{rows}")


def test_skill_count_fix_flow(tmp_path):
    repo = tmp_path / "repo"
    repo.mkdir()
    _write_skill_count_repo(repo, readme_n=1, json_names=[], table_names=[])

    result = doctor.check_skill_count(repo)
    assert result.status == "fail"

    assert doctor.fix_readme_count(repo, 2) is True
    # Simulate regen of the generated artifacts.
    _write_skill_count_repo(
        repo, readme_n=2, json_names=["a", "b"], table_names=["a", "b"]
    )

    result = doctor.check_skill_count(repo)
    assert result.status == "pass"


def test_fix_readme_count_no_file(tmp_path):
    assert doctor.fix_readme_count(tmp_path, 2) is False


# ---------------------------------------------------------------------------
# main() CLI behaviour (monkeypatched run_all, no real repo)
# ---------------------------------------------------------------------------


def test_main_json_and_exit_codes(monkeypatch, capsys):
    monkeypatch.setattr(
        doctor,
        "run_all",
        lambda repo, fix=False: [
            doctor.CheckResult(name="x", status="pass", message="m")
        ],
    )
    with pytest.raises(SystemExit) as exc:
        doctor.main(["--json"])
    assert exc.value.code == 0
    payload = json.loads(capsys.readouterr().out)
    assert payload["ok"] is True


def test_main_json_exit_code_on_fail(monkeypatch, capsys):
    monkeypatch.setattr(
        doctor,
        "run_all",
        lambda repo, fix=False: [
            doctor.CheckResult(name="x", status="fail", message="m")
        ],
    )
    with pytest.raises(SystemExit) as exc:
        doctor.main(["--json"])
    assert exc.value.code == 1
    payload = json.loads(capsys.readouterr().out)
    assert payload["ok"] is False


# ---------------------------------------------------------------------------
# Real-repo integration (read-only; validate the sibling's integration work)
# ---------------------------------------------------------------------------


def test_find_repo_root():
    assert doctor.find_repo_root(Path(doctor.__file__)) == REPO_ROOT


def test_real_repo_skill_count():
    result = doctor.check_skill_count(REPO_ROOT)
    assert result.status == "pass", result.message


def test_real_repo_ci_aggregator():
    result = doctor.check_ci_aggregator(REPO_ROOT)
    assert result.status == "pass", result.message


def test_real_repo_pinned_shas():
    result = doctor.check_pinned_shas(REPO_ROOT)
    # pages.yml uses @v4 tag pins -> warn is acceptable; fail is not.
    assert result.status in ("pass", "warn"), result.message


def test_real_repo_external_lock():
    result = doctor.check_external_lock(REPO_ROOT)
    assert result.status in ("pass", "warn"), result.message


def test_real_repo_subprocess_env():
    result = doctor.check_subprocess_env(REPO_ROOT)
    assert result.status == "pass", result.message


def test_real_repo_dist_freshness():
    result = doctor.check_dist_freshness(REPO_ROOT)
    assert result.status == "pass", result.message
