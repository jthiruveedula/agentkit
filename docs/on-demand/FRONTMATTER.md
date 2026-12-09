# On-demand skills: frontmatter and manifest

The on-demand index, [`skills/manifest.json`](../../skills/manifest.json), is generated
from each skill's `SKILL.md`. [`scripts/build.py`](../../scripts/build.py) renders it with
[`scripts/lib/manifest.py`](../../scripts/lib/manifest.py) on every build. Never edit the
manifest by hand: edit the skill's frontmatter and rebuild.

```bash
python3 scripts/build.py                    # write dist/, AGENTS.md and skills/manifest.json
python3 scripts/build.py --check            # exit 1 if any generated file is stale
python3 scripts/build.py --verify-manifest  # exit 1 if the loader would refuse the manifest
```

## Frontmatter format

[`scripts/lib/frontmatter.py`](../../scripts/lib/frontmatter.py) reads the block between
the opening and closing `---` lines. It reads a small subset of YAML and is not a YAML
parser:

- One `key: value` pair per line. Blank lines and lines starting with `#` are skipped.
  Nesting, anchors and multi-line values are not supported.
- A repeated key fails the build.
- A value in single or double quotes has its quotes removed. Any other value is kept as
  written, so `on_demand: true` is the text `true` until the manifest converts it.
- `key: [a, b]` is a list. Items are split on every comma, even inside quotes, so no item
  can contain a comma. `[]` is an empty list.

## Fields

| Key | Required | Rule |
|---|---|---|
| `name` | Yes | kebab-case, and equal to the skill's directory name |
| `description` | Yes | 40–500 characters and at most 25 words, and says when to use the skill ("Use when …"). It is the skill's whole line in the on-demand index, so keep it short |
| `version` | Yes | Copied to the manifest as written |
| `triggers` | No | A list of non-empty phrases, such as `triggers: [standup, status report]`. Defaults to `[]`, but a skill that says `on_demand: true` needs at least one. An empty item, a trailing comma or a bare `triggers:` fails the build: write `[]` or leave the key out. The router stems each word and drops common words such as `from`, `of` and `less` before it matches a whole phrase, so `from bigquery` matches like `bigquery` alone |
| `on_demand` | No | `true` or `false`, in lower case. Defaults to `true`. `True`, `yes` and `1` fail the build. The router and the installer (Scopes 2 and 3) decide what `false` does |

[`scripts/validate.py`](../../scripts/validate.py) checks the three required keys, the
25-word limit, and that a skill marked `on_demand: true` has triggers. The build checks the
format of `triggers` and `on_demand`.

`triggers` and `on_demand` go only to the manifest. Other keys, such as `allowed-tools`,
`model` and `globs`, go only to the per-tool files in `dist/`.

## Manifest

The manifest has four top-level keys:

| Key | Value |
|---|---|
| `schema` | The format version, currently `1`. The loader refuses any other value |
| `notice` | Says the file is generated and names the command that rebuilds it |
| `digest` | The sha256 of `entries`, written as compact canonical JSON |
| `entries` | One object per skill, sorted by name |

Each entry has these fields:

| Field | Value |
|---|---|
| `name`, `description`, `version` | From the frontmatter, as written |
| `triggers` | From the frontmatter, or `[]` |
| `on_demand` | From the frontmatter as a JSON boolean, or `true` |
| `path` | `skills/<name>/SKILL.md` |
| `tokens_est` | The number of characters in the `SKILL.md` body after the closing `---`, divided by 4 and rounded down. [`scripts/measure_startup_tokens.py`](../../scripts/measure_startup_tokens.py) uses the same estimate for the [Scope 0 baseline](BASELINE.md) |
| `sha256` | The sha256 of the whole `SKILL.md` file, frontmatter included |

The file is canonical JSON: sorted keys, two-space indent, UTF-8, a trailing newline and no
timestamps. The same sources always give the same bytes. `.gitattributes` keeps line
endings as LF, so the hashes also match on Windows.

## Staleness

`build.py --check` renders the manifest along with every other generated file and compares
the bytes with the committed copies. CI runs it, then `--verify-manifest`, on every pull
request and every push to `main`. Each entry holds the `sha256` of its `SKILL.md`, so editing
a skill's body makes the committed manifest stale too, not only editing its frontmatter.

No skill count is written down anywhere. The manifest lists whatever `skills/*/SKILL.md`
matches when the build runs.

## Fail closed

`manifest.load()` and `build.py --verify-manifest` refuse the manifest when:

- The file is missing, unreadable or not valid JSON.
- `schema` is not the integer `1`.
- `digest` does not match `entries`, for example after a hand edit or a truncated write.
- An entry has a missing, extra or wrongly typed field, or repeats a name.
- An entry's `path` is not `skills/<name>/SKILL.md`, or points outside `skills/`.
- A listed `SKILL.md` is gone or no longer matches its `sha256`.
- Some skill is on disk but not listed, or listed but not on disk.

When the manifest is refused, zero skills load. `load()` raises `ManifestError` and returns
no entries. Nothing falls back to loading every skill. `--verify-manifest` prints the
reason and the repair command, then exits 1:

```text
skills/manifest.json refused: digest mismatch: edited by hand or truncated
run: python3 scripts/build.py
```

`build.py` runs the same checks on the manifest it renders before writing it. A build never
writes a manifest the loader would refuse.

## Signed index

The digest shows that the file is intact, not who made it: anyone who can edit the file
can recompute the digest. The `attest-manifest` CI job signs the manifest. It runs after
the test job passes, on a push to `main` or a manual run. It verifies the manifest again,
then signs it with [`actions/attest`](https://github.com/actions/attest). That action
records SLSA build provenance with Sigstore keyless signing, so no keys or secrets are
stored. To check a copy:

```bash
gh attestation verify skills/manifest.json --repo jthiruveedula/agentkit \
  --signer-workflow jthiruveedula/agentkit/.github/workflows/ci.yml \
  --source-ref refs/heads/main --deny-self-hosted-runners
```

The command passes only if this repository's `ci.yml` signed those exact bytes from
`main`, on a GitHub-hosted runner. A manual run on another branch signs that branch's copy,
and this command rejects it. [`release.yml`](../../.github/workflows/release.yml) dispatches
CI on the release-please branch, and those runs skip the job, so that branch's copy is never
signed. The repository is public, so its attestations also appear in the public Sigstore
transparency log.
