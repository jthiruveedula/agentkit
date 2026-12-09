#!/bin/sh
# agentkit installer -- symlinks (default) or copies (--copy) the built
# dist/<tool>/ output into each tool's global config location.
# Idempotent: re-running never clobbers a file this installer didn't create.
#
# Usage:
#   ./install.sh [--tools=claude,copilot,cursor,antigravity] [--copy] [--dry-run]
#                [--ondemand | --full] [--with-external] [--with-boost]
#   ./install.sh upgrade    # git pull + re-link with your last-used --tools,
#                            # prunes stale installs (symlink or --copy mode)
#                            # for any skill removed upstream
#   ./install.sh uninstall
#   ./install.sh version    # show installed vs. latest released version
#   ./install.sh attest     # verify skills/manifest.json's signed attestation
#                            # (needs network and gh); records it for --ondemand
#
# --ondemand (the default) installs only the Tier 0 skills (skills/manifest.json
# entries with "on_demand": false), no agents/workflows, and records the skill
# index and this clone's path under the state dir so the gateway can find the
# rest. Claude Code gets two hooks; Copilot, Cursor and Antigravity get one
# always-on gateway rule (agentkit-gateway.*) that runs scripts/lib/router.py
# to pick the skills a task needs. It needs a git clone and python3, makes no
# network calls, and refuses to install unless skills/manifest.json passes
# `python3 scripts/build.py --verify-manifest`; outside a git checkout it also
# needs a prior `./install.sh attest`. It cannot be combined with
# --with-external or --with-boost. With no flag and no saved mode it is used
# when this copy can run it; otherwise the install falls back to --full and
# says why. --full installs every skill (plus agents/workflows). The chosen
# mode is saved in the state dir and re-applied by later runs and by `upgrade`
# until you pass the other flag. Switching modes backs up the old global config
# under the state dir (backups/<UTC timestamp>/) before removing anything that
# is no longer wanted, including legacy paths such as ~/AGENTS.md and
# copilot-instructions.md.
#
# Layout: claude ~/.claude/{skills,agents} (skipped when the agentkit Claude
# Code plugin is enabled); copilot ~/.copilot/instructions; cursor
# ~/.cursor/rules; antigravity ~/.gemini/config/rules and
# ~/.gemini/antigravity/global_workflows.
#
# --with-external also fetches every source pinned in external/skills.lock.json
# (scripts/sync-external.sh) in the same run, so a fresh machine is fully set
# up -- native and external skills both -- in one command.
#
# --with-boost installs jfrog/boost (CLI output compression -- fewer tokens
# spent on shell noise) and wires it into every tool named in --tools. THIS
# ACCEPTS JFROG'S ONLINE PREVIEW AGREEMENT NON-INTERACTIVELY (boost.jfrog.com
# /preview-agreement) and sends them command metadata (timing, exit codes,
# token savings -- never raw output or file contents). Pass it only once you
# already agree to those terms; it is never on by default.
#
# Env overrides: AGENTKIT_HOME (repo clone, default: this script's dir; the hooks'
# data dir is AGENTKIT_DATA_DIR, a different thing),
# CLAUDE_HOME (default ~/.claude), COPILOT_HOME (default ~/.copilot),
# CURSOR_HOME (default ~/.cursor), ANTIGRAVITY_HOME (default ~/.gemini).
set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
AGENTKIT_HOME=${AGENTKIT_HOME:-"$SCRIPT_DIR"}
DIST="$AGENTKIT_HOME/dist"
MANIFEST_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/agentkit"
MANIFEST="$MANIFEST_DIR/manifest.tsv"
KIT_MODE_FILE="$MANIFEST_DIR/mode"
ATTESTED_FILE="$MANIFEST_DIR/attested.sha256"
REPO_SLUG="jthiruveedula/agentkit"
TOOLS_FILE="$MANIFEST_DIR/tools"
# HASHES: "<sha256>\t<dest>" per --copy install, recorded at install time so
# is_ours can tell an untouched copy from a user edit after dist/ moves on.
HASHES="$MANIFEST_DIR/hashes.tsv"

TOOLS=""
TOOLS_GIVEN=0
MODE="link"   # link | copy
DRY_RUN=0
ACTION=install
WITH_EXTERNAL=0
WITH_BOOST=0
KIT_MODE=""          # full | ondemand (what to install; STATE/mode persists it)
FLAG_FULL=0
FLAG_ONDEMAND=0
PLANNING=0           # 1 during the write-nothing plan pass
PLAN_FILE=""
STALE_FILE=""
T0_NAMES=""          # Tier 0 skill names (ondemand), one per line
MANIFEST_SHA=""
MODE_DEFAULTED=0     # 1 when neither a flag nor a recorded mode chose KIT_MODE

for arg in "$@"; do
  case "$arg" in
    --tools=*) TOOLS="${arg#--tools=}"; TOOLS_GIVEN=1 ;;
    --copy) MODE=copy ;;
    --dry-run) DRY_RUN=1 ;;
    --with-external) WITH_EXTERNAL=1 ;;
    --with-boost) WITH_BOOST=1 ;;
    --ondemand) FLAG_ONDEMAND=1 ;;
    --full) FLAG_FULL=1 ;;
    attest) ACTION=attest ;;
    upgrade) ACTION=upgrade ;;
    uninstall) ACTION=uninstall ;;
    version) ACTION=version ;;
    -h|--help)
      awk 'NR > 1 && !/^#/ { exit } NR > 1' "$0"; exit 0 ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

if [ "$FLAG_FULL" = 1 ] && [ "$FLAG_ONDEMAND" = 1 ]; then
  echo "error: --ondemand and --full are mutually exclusive" >&2
  exit 2
fi

log()  { printf '%s\n' "$*"; }
warn() { printf 'warn: %s\n' "$*" >&2; }
err()  { printf 'error: %s\n' "$*" >&2; }

# fetch_url URL DEST -- download URL to DEST, up to 3 attempts with backoff.
# Returns 0 on success.
fetch_url() {
  _url=$1; _dest=$2; _attempt=1
  while [ "$_attempt" -le 3 ]; do
    if curl --proto '=https' --proto-redir '=https' -fsSL -o "$_dest" "$_url"; then
      return 0
    fi
    warn "download failed (attempt $_attempt/3): $_url"
    _attempt=$((_attempt + 1))
    if [ "$_attempt" -le 3 ]; then
      sleep "$((_attempt * 2))"
    fi
  done
  return 1
}

# file_sha256 FILE -- print FILE's SHA-256 hex digest, or nothing when
# neither sha256sum nor shasum is available.
file_sha256() {
  sha256_stdin < "$1"
}

sha256_stdin() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 | awk '{print $1}'
  fi
}

# tree_sha256 PATH -- digest of a file, or of a dir's sorted entry names plus
# regular-file contents (so added, removed or edited files all change it).
# Prints nothing when no sha256 tool is available.
tree_sha256() {
  command -v sha256sum >/dev/null 2>&1 || command -v shasum >/dev/null 2>&1 || return 0
  if [ -d "$1" ]; then
    (cd "$1" && find . | LC_ALL=C sort | while IFS= read -r _f; do
      if [ -f "$_f" ] && [ ! -L "$_f" ]; then
        printf '%s %s\n' "$(file_sha256 "$_f")" "$_f"
      else
        printf '%s\n' "$_f"
      fi
    done) | sha256_stdin
  else
    file_sha256 "$1"
  fi
}

# recorded_hash DEST -- the install-time hash of DEST, or nothing.
recorded_hash() {
  [ -f "$HASHES" ] || return 0
  awk -F '\t' -v p="$1" '$2 == p { h = $1 } END { if (h != "") print h }' "$HASHES"
}

# record_hash DEST -- replace DEST's hash entry; a symlink install (or no
# sha256 tool) just drops the entry.
record_hash() {
  _h=""
  [ -L "$1" ] || _h=$(tree_sha256 "$1")
  _tmp="$HASHES.tmp.$$"
  awk -F '\t' -v p="$1" '$2 != p' "$HASHES" > "$_tmp" 2>/dev/null || : > "$_tmp"
  [ -z "$_h" ] || printf '%s\t%s\n' "$_h" "$1" >> "$_tmp"
  mv "$_tmp" "$HASHES"
}

# init_state -- create the state dir and record files. Runs only after the
# on-demand manifest gate, so a refused install changes nothing.
init_state() {
  [ "$DRY_RUN" = 1 ] || { mkdir -p "$MANIFEST_DIR"; touch "$MANIFEST" "$HASHES"; }
}

# is_ours DEST -- true when DEST is safe to delete: a symlink into
# $AGENTKIT_HOME (a link pointing elsewhere is the user's) or a copy
# unchanged since install (its hash matches the one recorded then). Copies with no recorded hash (installed before
# hashes.tsv existed, or no sha256 tool) fall back to diffing the current
# dist source. Anything else is user content: back it up or leave it.
is_ours() {
  if [ -L "$1" ]; then
    case "$(readlink "$1")" in "$AGENTKIT_HOME"/*) return 0 ;; *) return 1 ;; esac
  fi
  _want=$(recorded_hash "$1")
  if [ -n "$_want" ]; then
    [ "$(tree_sha256 "$1")" = "$_want" ]
    return
  fi
  _src=$(dist_source_for_copy "$1")
  [ -n "$_src" ] && [ -e "$_src" ] && diff -rq "$1" "$_src" >/dev/null 2>&1
}

# link_one SRC DEST -- installs one file/dir, backing up a pre-existing
# non-agentkit target instead of overwriting it.
link_one() {
  src=$1; dest=$2; force_copy=${3:-0}
  [ -e "$src" ] || return 0

  if [ "$PLANNING" = 1 ]; then
    printf '%s\n' "$dest" >> "$PLAN_FILE"
    return 0
  fi

  if [ "$force_copy" = 1 ] && [ -f "$dest" ] && [ ! -L "$dest" ] \
    && grep -qxF "$dest" "$MANIFEST" 2>/dev/null && cmp -s "$src" "$dest"; then
    return 0  # state file already current
  fi

  if [ -L "$dest" ] && [ "$(readlink "$dest")" = "$src" ]; then
    return 0  # already ours, nothing to do
  fi

  if [ -e "$dest" ] || [ -L "$dest" ]; then
    if grep -qxF "$dest" "$MANIFEST" 2>/dev/null && is_ours "$dest"; then
      : # an unmodified agentkit target we're about to replace
    else
      ts=$(date +%Y%m%d%H%M%S)
      bak="$dest.bak.$ts"
      warn "$dest exists and is not managed by agentkit (or was modified) -- backing up to $bak"
      [ "$DRY_RUN" = 1 ] || mv "$dest" "$bak"
    fi
  fi

  [ "$DRY_RUN" = 1 ] && { log "  would install: $dest"; return 0; }

  mkdir -p "$(dirname -- "$dest")"
  rm -rf "$dest"
  if [ "$MODE" = link ] && [ "$force_copy" != 1 ]; then
    ln -s "$src" "$dest"
  else
    cp -R "$src" "$dest"
  fi
  grep -qxF "$dest" "$MANIFEST" || printf '%s\n' "$dest" >> "$MANIFEST"
  record_hash "$dest"
  log "  installed: $dest"
}

# want_skill NAME -- true when the current mode installs skill NAME: every
# skill in full mode, only the Tier 0 ones in ondemand mode.
want_skill() {
  [ "$KIT_MODE" = ondemand ] || return 0
  printf '%s\n' "$T0_NAMES" | grep -qxF -- "$1"
}

# claude_plugin_enabled -- true when Claude Code's settings.json enables the
# agentkit plugin ("enabledPlugins": {"agentkit@<marketplace>": true}). A
# line-oriented grep: tolerant of formatting, never fails the install.
claude_plugin_enabled() {
  _settings="${CLAUDE_HOME:-$HOME/.claude}/settings.json"
  [ -f "$_settings" ] || return 1
  grep -q '"enabledPlugins"' "$_settings" 2>/dev/null || return 1
  grep -Eq '"agentkit@[^"]*"[[:space:]]*:[[:space:]]*true' "$_settings" 2>/dev/null
}

install_claude() {
  log "claude:"
  base="${CLAUDE_HOME:-$HOME/.claude}"
  if claude_plugin_enabled; then
    warn "the agentkit Claude Code plugin is enabled -- skipping symlinks (one install path per host); disable the plugin to use them"
    return 0
  fi
  [ "$DRY_RUN" = 1 ] || [ "$PLANNING" = 1 ] || mkdir -p "$base"
  for d in "$DIST"/claude/skills/*; do
    [ -d "$d" ] || continue
    want_skill "$(basename "$d")" || continue
    link_one "$d" "$base/skills/$(basename "$d")"
  done
  if [ "$KIT_MODE" = full ]; then
    for f in "$DIST"/claude/agents/*.md; do
      [ -f "$f" ] || continue
      link_one "$f" "$base/agents/$(basename "$f")"
    done
  fi
  # Claude Code lists installed skills itself, so the AGENTS.md catalog is
  # not linked over ~/.claude/CLAUDE.md (that displaced the user's own
  # global instructions and re-sent ~3k tokens every turn). Undo the link
  # older versions made, restoring the newest backup if there is one.
  if [ "$PLANNING" != 1 ] && [ -L "$base/CLAUDE.md" ] && [ "$(readlink "$base/CLAUDE.md")" = "$AGENTKIT_HOME/AGENTS.md" ]; then
    bak=
    for f in "$base"/CLAUDE.md.bak.*; do  # timestamped names: glob order = age
      [ -e "$f" ] && bak=$f
    done
    if [ "$DRY_RUN" != 1 ]; then
      rm -f "$base/CLAUDE.md"
      [ -n "$bak" ] && mv "$bak" "$base/CLAUDE.md"
    fi
    log "  unlinked legacy CLAUDE.md -> AGENTS.md${bak:+ (restored $bak)}"
  fi
  if [ "$KIT_MODE" = ondemand ]; then claude_hooks add; else claude_hooks remove; fi
}

# claude_hooks add|remove -- on-demand Claude Code loads no skill listing, so
# the gateway runs as a SessionStart hook and the router as a UserPromptSubmit
# hook in settings.json. router.py edits that file: idempotent, it backs the
# file up under STATE/backups first and refuses one it cannot parse. Remove
# runs only when an agentkit hook is there, so --full needs no python3.
claude_hooks() {
  [ "$PLANNING" = 1 ] && return 0
  _settings="${CLAUDE_HOME:-$HOME/.claude}/settings.json"
  _router="$AGENTKIT_HOME/scripts/lib/router.py"
  if [ "$1" = remove ]; then
    grep -q 'scripts/lib/router\.py' "$_settings" 2>/dev/null || return 0
  fi
  if [ "$DRY_RUN" = 1 ]; then
    log "  would $1 agentkit hooks: $_settings"
    return 0
  fi
  if [ ! -f "$_router" ] || ! command -v python3 >/dev/null 2>&1; then
    if [ "$1" = add ]; then
      err "--ondemand needs python3 and $_router to register its hooks"
      exit 1
    fi
    warn "could not remove the agentkit hooks from $_settings (needs python3 and $_router); delete the entries that run scripts/lib/router.py yourself"
    return 0
  fi
  mkdir -p "$MANIFEST_DIR/backups"
  chmod 700 "$MANIFEST_DIR/backups"
  if _out=$(python3 "$_router" hooks "$1" "$_settings" --backup-dir "$MANIFEST_DIR/backups/$(date -u +%Y%m%dT%H%M%SZ)" 2>&1); then
    log "  $_out"
    return 0
  fi
  if [ "$1" = add ]; then
    err "$_out"
    err "on-demand hooks not registered, so nothing routes to the skills; fix $_settings and re-run, or use --full"
    exit 1
  fi
  warn "$_out"
}

# install_gateway_rule HOST DEST -- ondemand only. Copilot, Cursor and
# Antigravity have no prompt hook, so an always-on rule (router.py gateway
# --host HOST) tells the model to run `need` before a task and read only the
# skills it names (BUILD-CHECKLIST decision 44).
install_gateway_rule() {
  [ "$KIT_MODE" = ondemand ] || return 0
  if [ "$PLANNING" = 1 ]; then
    link_one "$AGENTKIT_HOME/scripts/lib/router.py" "$2" 1  # records DEST only
    return 0
  fi
  _gw=$(mktemp "${TMPDIR:-/tmp}/agentkit-gateway.XXXXXX") || { err "could not create temp file"; exit 1; }
  if ! python3 -I "$AGENTKIT_HOME/scripts/lib/router.py" gateway --host "$1" > "$_gw"; then
    rm -f "$_gw"
    err "could not render the $1 gateway rule"
    exit 1
  fi
  link_one "$_gw" "$2" 1
  rm -f "$_gw"
}

# Copilot: VS Code reads ~/.copilot/instructions/**/*.instructions.md. The
# _<name>/ Tier 2 dirs hold only reference files (none *.instructions.md), so
# they are reachable but never auto-loaded. No copilot-instructions.md link.
install_copilot() {
  log "copilot:"
  base="${COPILOT_HOME:-$HOME/.copilot}/instructions"
  [ "$DRY_RUN" = 1 ] || [ "$PLANNING" = 1 ] || mkdir -p "$base"
  for f in "$DIST"/copilot/instructions/*.instructions.md; do
    [ -f "$f" ] || continue
    n=$(basename "$f" .instructions.md)
    want_skill "$n" || continue
    link_one "$f" "$base/$(basename "$f")"
    [ -d "$DIST/copilot/instructions/_$n" ] && link_one "$DIST/copilot/instructions/_$n" "$base/_$n"
  done
  install_gateway_rule copilot "$base/agentkit-gateway.instructions.md"
  return 0
}

install_cursor() {
  log "cursor:"
  base="${CURSOR_HOME:-$HOME/.cursor}"
  [ "$DRY_RUN" = 1 ] || [ "$PLANNING" = 1 ] || mkdir -p "$base"
  for f in "$DIST"/cursor/rules/*.mdc; do
    [ -f "$f" ] || continue
    want_skill "$(basename "$f" .mdc)" || continue
    link_one "$f" "$base/rules/$(basename "$f")"
  done
  install_gateway_rule cursor "$base/rules/agentkit-gateway.mdc"
}

install_antigravity() {
  log "antigravity:"
  base="${ANTIGRAVITY_HOME:-$HOME/.gemini}"
  [ "$DRY_RUN" = 1 ] || [ "$PLANNING" = 1 ] || mkdir -p "$base"
  for f in "$DIST"/antigravity/rules/*.md; do
    [ -f "$f" ] || continue
    want_skill "$(basename "$f" .md)" || continue
    link_one "$f" "$base/config/rules/$(basename "$f")"
  done
  install_gateway_rule antigravity "$base/config/rules/agentkit-gateway.md"
  if [ "$KIT_MODE" = full ]; then
    for f in "$DIST"/antigravity/workflows/*.md; do
      [ -f "$f" ] || continue
      link_one "$f" "$base/antigravity/global_workflows/$(basename "$f")"
    done
  fi
}

# install_ondemand_state -- ondemand only: a copy of the verified skill index
# and this clone's path, so the gateway can find the Tier 1/2 skills.
install_ondemand_state() {
  [ "$KIT_MODE" = ondemand ] || return 0
  log "on-demand index:"
  if [ "$PLANNING" != 1 ] && [ "$DRY_RUN" != 1 ]; then
    # Install exactly the bytes the gate verified.
    if [ "$(file_sha256 "$AGENTKIT_HOME/skills/manifest.json")" != "$MANIFEST_SHA" ]; then
      err "skills/manifest.json changed after verification -- aborting; re-run"
      exit 1
    fi
    printf '%s\n' "$AGENTKIT_HOME" > "$MANIFEST_DIR/home.new"
  fi
  link_one "$AGENTKIT_HOME/skills/manifest.json" "$MANIFEST_DIR/index.json" 1
  if [ "$PLANNING" = 1 ] || [ "$DRY_RUN" = 1 ]; then
    link_one "$AGENTKIT_HOME/skills/manifest.json" "$MANIFEST_DIR/home" 1
  else
    link_one "$MANIFEST_DIR/home.new" "$MANIFEST_DIR/home" 1
    rm -f "$MANIFEST_DIR/home.new"
  fi
}

# dist_source_for_copy DEST -- print the dist/ (or repo) path a --copy
# install would have copied DEST from, or nothing when DEST doesn't match a
# known install layout. Keep in sync with install_claude/copilot/cursor/
# antigravity above.
dist_source_for_copy() {
  p=$1
  claude_base="${CLAUDE_HOME:-$HOME/.claude}"
  copilot_base="${COPILOT_HOME:-$HOME/.copilot}"
  cursor_base="${CURSOR_HOME:-$HOME/.cursor}"
  ag_root="${ANTIGRAVITY_HOME:-$HOME/.gemini}"
  legacy_copilot=$(legacy_copilot_base)
  case "$p" in
    "$claude_base"/skills/*)                 src="$DIST/claude/skills/$(basename "$p")" ;;
    "$claude_base"/agents/*)                 src="$DIST/claude/agents/$(basename "$p")" ;;
    "$claude_base"/CLAUDE.md)                src="$AGENTKIT_HOME/AGENTS.md" ;;
    "$copilot_base"/instructions/agentkit-gateway.instructions.md|"$cursor_base"/rules/agentkit-gateway.mdc|"$ag_root"/config/rules/agentkit-gateway.md)
                                             src="$AGENTKIT_HOME/scripts/lib/router.py" ;;
    "$copilot_base"/instructions/*)          src="$DIST/copilot/instructions/$(basename "$p")" ;;
    "$cursor_base"/rules/*)                  src="$DIST/cursor/rules/$(basename "$p")" ;;
    "$ag_root"/config/rules/*)               src="$DIST/antigravity/rules/$(basename "$p")" ;;
    "$ag_root"/antigravity/global_workflows/*) src="$DIST/antigravity/workflows/$(basename "$p")" ;;
    "$MANIFEST_DIR"/index.json)              src="$AGENTKIT_HOME/skills/manifest.json" ;;
    "$MANIFEST_DIR"/home)                    src="$AGENTKIT_HOME" ;;
    # Legacy layouts (older installers): still resolvable so uninstall and
    # migration can trace old records back to dist/.
    "$legacy_copilot"/instructions/*)        src="$DIST/copilot/instructions/$(basename "$p")" ;;
    "$legacy_copilot"/copilot-instructions.md) src="$AGENTKIT_HOME/AGENTS.md" ;;
    "$HOME"/AGENTS.md)                       src="$AGENTKIT_HOME/AGENTS.md" ;;
    "$ag_root"/rules/*|"$HOME"/.antigravity/rules/*) src="$DIST/antigravity/rules/$(basename "$p")" ;;
    "$ag_root"/workflows/*|"$HOME"/.antigravity/workflows/*) src="$DIST/antigravity/workflows/$(basename "$p")" ;;
    *) return 0 ;;
  esac
  printf '%s\n' "$src"
}

# legacy_copilot_base -- the VS Code user dir older installers wrote into.
legacy_copilot_base() {
  case "$(uname -s)" in
    Darwin) printf '%s\n' "$HOME/Library/Application Support/Code/User" ;;
    *)      printf '%s\n' "$HOME/.config/Code/User" ;;
  esac
}

# tool_of DEST -- which --tools name owns DEST (empty for state files).
tool_of() {
  case "$1" in
    "${CLAUDE_HOME:-$HOME/.claude}"/*) echo claude ;;
    "${COPILOT_HOME:-$HOME/.copilot}"/*|"$(legacy_copilot_base)"/*) echo copilot ;;
    "${CURSOR_HOME:-$HOME/.cursor}"/*|"$HOME"/AGENTS.md) echo cursor ;;
    "${ANTIGRAVITY_HOME:-$HOME/.gemini}"/*|"$HOME"/.antigravity/*) echo antigravity ;;
  esac
}

# is_leak_path DEST -- legacy always-loaded paths (baseline leak rows 7-8),
# removed whichever tools this run selects.
is_leak_path() {
  case "$1" in
    "$HOME"/AGENTS.md|"$(legacy_copilot_base)"/copilot-instructions.md) return 0 ;;
  esac
  return 1
}

# prune_stale -- drop manifest entries whose source no longer exists in
# dist/ (the source skill/agent was removed upstream), so an upgrade
# doesn't leave stale installs behind.
#
# Two cases:
#   * symlink installs (default mode): prune when the link target is under
#     $DIST and no longer exists.
#   * copy installs (--copy): the manifest only records the destination, so
#     the dist source is re-derived with dist_source_for_copy, which mirrors
#     the dest layouts in the install_* functions above. An entry is pruned
#     only when the mapping is recognized AND the dist source is gone AND
#     the copy is unmodified (is_ours) -- a user-edited copy is left alone;
#     anything unrecognized is kept -- better a stale copy than deleting a
#     file we can't trace back to dist/.
prune_stale() {
  [ -s "$MANIFEST" ] || return 0
  tmp="$MANIFEST.tmp.$$"
  : > "$tmp"
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    if [ -L "$path" ]; then
      target=$(readlink "$path")
      case "$target" in
        "$DIST"/*)
          if [ ! -e "$target" ]; then
            [ "$DRY_RUN" = 1 ] || rm -f "$path"
            log "  pruned (removed upstream): $path"
            continue
          fi
          ;;
      esac
    elif [ -e "$path" ]; then
      src=$(dist_source_for_copy "$path")
      if [ -n "$src" ] && [ ! -e "$src" ]; then
        if ! is_ours "$path"; then
          warn "$path was removed upstream but modified since install -- leaving it (no longer managed)"
          continue
        fi
        [ "$DRY_RUN" = 1 ] || rm -rf "$path"
        log "  pruned (removed upstream): $path"
        continue
      fi
    fi
    printf '%s\n' "$path" >> "$tmp"
  done < "$MANIFEST"
  [ "$DRY_RUN" = 1 ] || mv "$tmp" "$MANIFEST"
  rm -f "$tmp" 2>/dev/null || true
}

# ondemand_gate -- refuse --ondemand unless skills/manifest.json verifies
# (BUILD-CHECKLIST decisions 16-18). Runs before ANY filesystem change; a
# refused manifest loads zero skills. Sets MANIFEST_SHA and T0_NAMES.
# gate_refuse MSG -- an explicit --ondemand stops (exit 1); a defaulted one
# falls back to --full, says why, and returns 1 so the gate can stop there.
gate_refuse() {
  if [ "$MODE_DEFAULTED" = 1 ]; then
    warn "installing every skill (--full): on-demand loading is the default, but $1. Fix it and re-run with --ondemand"
    KIT_MODE=full
    return 1
  fi
  err "$1. Nothing was installed"
  exit 1
}

ondemand_gate() {
  _m="$AGENTKIT_HOME/skills/manifest.json"
  _repair="python3 scripts/build.py --verify-manifest   (then rebuild with: python3 scripts/build.py)"
  if [ ! -f "$_m" ]; then
    err "--ondemand needs skills/manifest.json, which the npm and PyPI packages do not ship; use a git clone: https://github.com/jthiruveedula/agentkit"
    exit 1
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    err "--ondemand needs python3 to verify skills/manifest.json; install python3 or use --full"
    exit 1
  fi
  # -I: ignore cwd and user site, so a stray module cannot shadow the loader.
  if ! _out=$(python3 -I - "$AGENTKIT_HOME" <<'PY'
import hashlib
import sys
from pathlib import Path

root = Path(sys.argv[1])
sys.path.insert(0, str(root / "scripts" / "lib"))
try:
    import manifest

    data = (root / manifest.REL_PATH).read_bytes()
    entries = manifest.verify(data, root)  # the body of manifest.load(root)
except Exception as exc:  # ManifestError, or a missing/odd loader: refuse
    sys.stderr.write("manifest refused: %s\n" % exc)
    sys.exit(3)
print(hashlib.sha256(data).hexdigest())
for e in entries:
    if e["on_demand"] is False and "\n" not in e["name"]:
        print(e["name"])
PY
  ); then
    err "skills/manifest.json was refused; no skills were installed. Repair: $_repair"
    exit 1
  fi
  MANIFEST_SHA=$(printf '%s\n' "$_out" | sed -n 1p)
  T0_NAMES=$(printf '%s\n' "$_out" | sed 1d)
  if [ ! -e "$AGENTKIT_HOME/.git" ]; then
    # Not a local checkout: its owner is someone else, so the signature decides.
    _att=""
    [ -f "$ATTESTED_FILE" ] && _att=$(cat "$ATTESTED_FILE")
    if [ -z "$_att" ] || [ "$_att" != "$MANIFEST_SHA" ]; then
      gate_refuse "skills/manifest.json is not from a local checkout and has no verified attestation; run ./install.sh attest (needs network and gh) or clone the repo" || return 0
    fi
  fi
  # Claude Code routes through hooks in settings.json: refuse before linking
  # anything if that file cannot be parsed, rather than half-install.
  if tool_selected claude && ! claude_plugin_enabled; then
    _settings="${CLAUDE_HOME:-$HOME/.claude}/settings.json"
    if ! _out=$(python3 "$AGENTKIT_HOME/scripts/lib/router.py" hooks check "$_settings" 2>&1); then
      warn "$_out"
      gate_refuse "on-demand registers its hooks in $_settings, which cannot be parsed" || return 0
    fi
  fi
  # Copilot, Cursor and Antigravity get a rendered rule: render one now so a
  # path the rule cannot quote stops the run before anything is linked.
  if tool_selected copilot || tool_selected cursor || tool_selected antigravity; then
    if ! _out=$(python3 -I "$AGENTKIT_HOME/scripts/lib/router.py" gateway --host cursor 2>&1 >/dev/null); then
      warn "$_out"
      gate_refuse "on-demand cannot render the Copilot, Cursor and Antigravity gateway rule" || return 0
    fi
  fi
}

# do_attest -- explicit, network allowed: verify skills/manifest.json's Sigstore
# attestation (the exact consumer flags of BUILD-CHECKLIST decision 17) and
# record its sha256 so --ondemand accepts a copy that is not a git checkout.
do_attest() {
  _m="$AGENTKIT_HOME/skills/manifest.json"
  if [ ! -f "$_m" ]; then
    err "$_m not found; nothing to attest"
    exit 1
  fi
  if ! command -v gh >/dev/null 2>&1; then
    err "attest needs the GitHub CLI (gh): https://cli.github.com"
    exit 1
  fi
  _sha=$(file_sha256 "$_m")
  if [ -z "$_sha" ]; then
    err "attest needs sha256sum or shasum"
    exit 1
  fi
  if [ "$DRY_RUN" = 1 ]; then
    log "would run: gh attestation verify skills/manifest.json --repo $REPO_SLUG ..."
    return 0
  fi
  if gh attestation verify "$_m" --repo "$REPO_SLUG" \
    --signer-workflow "$REPO_SLUG/.github/workflows/ci.yml" \
    --source-ref refs/heads/main --deny-self-hosted-runners; then
    mkdir -p "$MANIFEST_DIR"
    printf '%s\n' "$_sha" > "$ATTESTED_FILE"
    log "attested: $_sha"
  else
    rm -f "$ATTESTED_FILE"
    err "attestation did not verify; --ondemand will refuse this copy"
    exit 1
  fi
}

# default_mode -- no flag and no recorded mode: ondemand, unless something it
# needs is missing; then full, saying why. ondemand_gate still has the last word.
default_mode() {
  MODE_DEFAULTED=1
  KIT_MODE=ondemand
  _why=""
  if [ "$WITH_EXTERNAL" = 1 ] || [ "$WITH_BOOST" = 1 ]; then
    _why="--with-external and --with-boost need network access"
  elif [ ! -f "$AGENTKIT_HOME/skills/manifest.json" ]; then
    _why="skills/manifest.json is not in this copy (the npm and PyPI packages do not ship it)"
  elif ! command -v python3 >/dev/null 2>&1; then
    _why="python3 is not installed"
  elif [ ! -e "$AGENTKIT_HOME/.git" ] && [ ! -s "$ATTESTED_FILE" ]; then
    _why="this copy is not a git clone and has no attestation (./install.sh attest)"
  fi
  if [ -n "$_why" ]; then
    KIT_MODE=full
    warn "installing every skill (--full): on-demand loading is the default, but $_why. Fix it and re-run with --ondemand"
  fi
}

# resolve_mode -- flag, else the saved STATE/mode, else on-demand (default_mode).
resolve_mode() {
  if [ "$FLAG_ONDEMAND" = 1 ]; then
    KIT_MODE=ondemand
  elif [ "$FLAG_FULL" = 1 ]; then
    KIT_MODE=full
  else
    KIT_MODE=""
    [ -f "$KIT_MODE_FILE" ] && KIT_MODE=$(tr -d '[:space:]' < "$KIT_MODE_FILE")
    case "$KIT_MODE" in
      full|ondemand) ;;
      *) default_mode ;;
    esac
  fi
  if [ "$KIT_MODE" = ondemand ] && { [ "$WITH_EXTERNAL" = 1 ] || [ "$WITH_BOOST" = 1 ]; }; then
    err "--with-external and --with-boost need network access and cannot be used in ondemand mode (use --full)"
    exit 2
  fi
}

show_version() {
  if ! git -C "$AGENTKIT_HOME" rev-parse --git-dir >/dev/null 2>&1; then
    log "installed: unknown (not a git clone)"
    return 0
  fi
  installed=$(git -C "$AGENTKIT_HOME" describe --tags --always 2>/dev/null || echo unknown)
  log "installed: $installed"
  git -C "$AGENTKIT_HOME" fetch --tags --quiet origin 2>/dev/null || {
    warn "could not reach origin to check the latest version"
    return 0
  }
  latest=$(git -C "$AGENTKIT_HOME" tag --list 'v*' --sort=-v:refname | head -n1)
  [ -n "$latest" ] && log "latest:    $latest"
  if [ -n "$latest" ] && [ "$installed" != "$latest" ]; then
    log "-> run './install.sh upgrade' to update"
  fi
}

do_upgrade() {
  if ! git -C "$AGENTKIT_HOME" rev-parse --git-dir >/dev/null 2>&1; then
    err "$AGENTKIT_HOME is not a git clone -- can't auto-upgrade; git pull it yourself, or re-clone"
    return 1
  fi
  before=$(git -C "$AGENTKIT_HOME" rev-parse --short HEAD)
  log "pulling latest agentkit into $AGENTKIT_HOME ..."
  [ "$DRY_RUN" = 1 ] || git -C "$AGENTKIT_HOME" pull --ff-only
  after=$(git -C "$AGENTKIT_HOME" rev-parse --short HEAD 2>/dev/null || echo "$before")
  if [ "$before" = "$after" ]; then
    log "already up to date ($before)"
  else
    log "updated $before -> $after"
  fi

  if [ "$TOOLS_GIVEN" = 0 ] && [ -f "$TOOLS_FILE" ]; then
    TOOLS=$(cat "$TOOLS_FILE")
  fi
  TOOLS=${TOOLS:-claude,copilot,cursor,antigravity}

  # The pull may have changed the manifest: gate again before touching anything.
  if [ "$KIT_MODE" = ondemand ]; then ondemand_gate; fi
  init_state
  prune_stale
  run_install
}

do_uninstall() {
  claude_hooks remove
  [ -s "$MANIFEST" ] || { log "nothing to uninstall (no manifest at $MANIFEST)"; return 0; }
  while IFS= read -r path; do
    [ -e "$path" ] || [ -L "$path" ] || continue
    # The manifest is plain text: only remove what an install_* function
    # could have written (a recognized layout, no ".." escape).
    case "/$path/" in
      */../*) warn "skipping manifest entry with '..': $path"; continue ;;
    esac
    if [ -z "$(dist_source_for_copy "$path")" ]; then
      warn "skipping manifest entry outside the agentkit install locations: $path"
      continue
    fi
    if ! is_ours "$path"; then
      warn "$path was modified since install -- leaving it in place"
      continue
    fi
    [ "$DRY_RUN" = 1 ] && { log "  would remove: $path"; continue; }
    rm -rf "$path"
    # Backups are named "$path.bak.YYYYMMDDHHMMSS", so the newest is the
    # lexicographically last glob match. (Pure POSIX sh: no ls, no -nt.)
    bak=""
    for _cand in "$path".bak.*; do
      [ -e "$_cand" ] && bak=$_cand
    done
    if [ -n "$bak" ]; then
      mv "$bak" "$path"
      log "  removed: $path (restored backup $bak)"
    else
      log "  removed: $path"
    fi
  done < "$MANIFEST"
  [ "$DRY_RUN" = 1 ] || { : > "$MANIFEST"; : > "$HASHES"; }
  log "uninstall complete"
}

# install_selected -- install every selected tool (and the ondemand index).
# Used by both the write-nothing plan pass and the real pass.
install_selected() {
  OLD_IFS=$IFS; IFS=','
  for tool in $TOOLS; do
    IFS=$OLD_IFS
    case "$tool" in
      claude) install_claude ;;
      copilot) install_copilot ;;
      cursor) install_cursor ;;
      antigravity) install_antigravity ;;
      *) warn "unknown tool '$tool', skipping" ;;
    esac
    IFS=','
  done
  IFS=$OLD_IFS
  install_ondemand_state
}

# tool_selected NAME -- true when NAME is in $TOOLS.
tool_selected() {
  case ",$TOOLS," in *",$1,"*) return 0 ;; esac
  return 1
}

# recognized_path DEST -- true for a path an install_* function could have
# written (a known layout, no ".." escape). Same guard uninstall applies.
recognized_path() {
  case "/$1/" in */../*) return 1 ;; esac
  [ -n "$(dist_source_for_copy "$1")" ]
}

# drop_record DEST -- forget DEST in the install record and the hash table.
drop_record() {
  for _f in "$MANIFEST" "$HASHES"; do
    [ -f "$_f" ] || continue
    _tmp="$_f.tmp.$$"
    if [ "$_f" = "$MANIFEST" ]; then
      awk -v p="$1" '$0 != p' "$_f" > "$_tmp" || : > "$_tmp"
    else
      awk -F '\t' -v p="$1" '$2 != p' "$_f" > "$_tmp" || : > "$_tmp"
    fi
    mv "$_tmp" "$_f"
  done
}

# backup_one PATH DIR -- cp -RP PATH into DIR keeping its path relative to $HOME.
backup_one() {
  [ -e "$1" ] || [ -L "$1" ] || return 0
  case "$1" in
    "$HOME"/*) _rel=${1#"$HOME"/} ;;
    *) _rel="_abs/${1#/}" ;;
  esac
  mkdir -p "$(dirname -- "$2/$_rel")"
  cp -RP "$1" "$2/$_rel"
}

# migrate_backup -- before anything changes, copy the install record, the
# global config files and every stale dest into STATE/backups/<UTC ts>/.
migrate_backup() {
  _ts=$(date -u +%Y%m%dT%H%M%SZ)
  _bdir="$MANIFEST_DIR/backups/$_ts"
  mkdir -p "$_bdir"
  chmod 700 "$MANIFEST_DIR/backups" "$_bdir"
  for _p in "$MANIFEST" "$HASHES" "$TOOLS_FILE" "$KIT_MODE_FILE" \
    "$HOME/AGENTS.md" "${CLAUDE_HOME:-$HOME/.claude}/CLAUDE.md" \
    "$(legacy_copilot_base)/copilot-instructions.md" \
    "${COPILOT_HOME:-$HOME/.copilot}/copilot-instructions.md" \
    "${ANTIGRAVITY_HOME:-$HOME/.gemini}/GEMINI.md" \
    "${ANTIGRAVITY_HOME:-$HOME/.gemini}/AGENTS.md"; do
    backup_one "$_p" "$_bdir"
  done
  while IFS= read -r _p; do
    backup_one "$_p" "$_bdir"
  done < "$STALE_FILE"
  log "migration: backed up the previous global config to $_bdir"
}

# repoint_hooks DEST -- a Claude Code hook can run a file inside a dest this
# migration removes (README once had the context-budget hooks installed from
# ~/.claude/skills). A hook whose file is gone exits 2, and on UserPromptSubmit
# that blocks every prompt, so point those commands at the clone's copy first.
# Non-zero when they could not be repointed: the caller keeps DEST.
repoint_hooks() {
  _rs="${CLAUDE_HOME:-$HOME/.claude}/settings.json"
  # Cheap filter: names are plain ASCII, so JSON escaping cannot hide them.
  [ -f "$_rs" ] && grep -qF -e "$(basename "$1")" "$_rs" || return 0
  _src=$(dist_source_for_copy "$1"); _out=""
  if [ -n "$_src" ] && [ -e "$_src" ] && command -v python3 >/dev/null 2>&1 &&
    _out=$(python3 -I "$AGENTKIT_HOME/scripts/lib/router.py" hooks repoint "$_rs" "$1" "$_src" \
      --backup-dir "${_bdir:-$MANIFEST_DIR/backups/$(date -u +%Y%m%dT%H%M%SZ)}" </dev/null 2>&1); then
    case $_out in *repointed*) log "  $_out" ;; esac
    return 0
  fi
  warn "kept $1: $_rs has hooks that may run files inside it${_out:+ ($_out)}; point them at ${_src:-the copy in the clone}, then re-run ./install.sh"
  return 1
}

# migrate_remove -- after the new layout is in place, remove stale dests that
# are ours (restoring the newest $dest.bak.* like uninstall); keep edited ones,
# and keep any that hooks still run files from and could not be repointed.
migrate_remove() {
  while IFS= read -r _p; do
    if [ -e "$_p" ] || [ -L "$_p" ]; then
      if is_ours "$_p"; then
        if [ "$DRY_RUN" = 1 ]; then
          log "  would remove stale: $_p"
        else
          repoint_hooks "$_p" || continue
          rm -rf "$_p"
          _bak=""
          for _cand in "$_p".bak.*; do
            [ -e "$_cand" ] && _bak=$_cand
          done
          if [ -n "$_bak" ]; then
            mv "$_bak" "$_p"
            log "  removed stale: $_p (restored backup $_bak)"
          else
            log "  removed stale: $_p"
          fi
        fi
      else
        warn "$_p is no longer part of this layout but was modified since install -- leaving it (no longer managed)"
      fi
    fi
    [ "$DRY_RUN" = 1 ] || drop_record "$_p"
  done < "$STALE_FILE"
}

run_install() {
  log "agentkit install ($MODE mode, $KIT_MODE) -- tools: $TOOLS"
  PLAN_FILE=$(mktemp "${TMPDIR:-/tmp}/agentkit-plan.XXXXXX") || { err "could not create temp file"; exit 1; }
  STALE_FILE=$(mktemp "${TMPDIR:-/tmp}/agentkit-stale.XXXXXX") || { err "could not create temp file"; exit 1; }
  trap 'rm -f "$PLAN_FILE" "$STALE_FILE"' EXIT

  # Plan pass: what this run will own. Writes nothing.
  PLANNING=1
  install_selected >/dev/null 2>&1
  PLANNING=0

  # Stale = recorded dests the plan no longer wants (for the selected tools),
  # plus legacy leak paths and ondemand state files whichever tools are chosen.
  if [ -s "$MANIFEST" ]; then
    while IFS= read -r _p; do
      [ -n "$_p" ] || continue
      grep -qxF -- "$_p" "$PLAN_FILE" && continue
      recognized_path "$_p" || continue
      _t=$(tool_of "$_p")
      if is_leak_path "$_p" || [ -z "$_t" ] || tool_selected "$_t"; then
        printf '%s\n' "$_p" >> "$STALE_FILE"
      fi
    done < "$MANIFEST"
  fi
  if [ -s "$STALE_FILE" ]; then
    if [ "$DRY_RUN" = 1 ]; then
      log "migration: would back up the previous global config, then remove $(wc -l < "$STALE_FILE" | tr -d ' ') stale path(s)"
    else
      migrate_backup
    fi
  fi

  install_selected
  migrate_remove
  [ "$DRY_RUN" = 1 ] || printf '%s\n' "$KIT_MODE" > "$KIT_MODE_FILE"
  [ "$DRY_RUN" = 1 ] || printf '%s' "$TOOLS" > "$TOOLS_FILE"

  if [ "$WITH_EXTERNAL" = 1 ]; then
    log "fetching pinned external skill sources..."
    if [ "$DRY_RUN" = 1 ]; then
      log "  would run: $AGENTKIT_HOME/scripts/sync-external.sh"
    else
      "$AGENTKIT_HOME/scripts/sync-external.sh" || warn "sync-external.sh failed -- native skills are still installed; re-run it yourself when ready"
    fi
  fi

  [ "$WITH_BOOST" = 1 ] && with_boost

  log "done. re-run any time -- already-linked files are skipped, edits outside agentkit are backed up, never overwritten."
}

# Boost installer pinning. No versioned installer URL exists (boost.jfrog.com
# only serves the rolling install.sh), so the installer itself is pinned by
# SHA-256 instead: it is downloaded to a temp file, verified, and only then
# executed. Refresh: curl -fsSL https://boost.jfrog.com/install.sh -o
# /tmp/boost-install.sh && sha256sum /tmp/boost-install.sh   (macOS:
# shasum -a 256 /tmp/boost-install.sh), then update BOOST_INSTALL_SH_SHA256
# below. A hash mismatch fails closed -- the installer is never executed.
BOOST_INSTALL_URL="https://boost.jfrog.com/install.sh"
BOOST_INSTALL_SH_SHA256="fdc1f7a6b34f2372204b2eb227103a081d125f9d46b84ab3142eb24e1b958509"  # fetched 2026-09-20

# with_boost -- installs jfrog/boost if missing, wires it into every tool in
# $TOOLS boost supports (claude, cursor, copilot). Accepts JFrog's Online
# Preview Agreement non-interactively -- only reached when the caller passed
# --with-boost, which is the consent (see install.sh's own header comment).
with_boost() {
  log "boost (CLI output compression):"
  if [ "$DRY_RUN" = 1 ]; then
    log "  would install/wire boost for: $TOOLS (accepts JFrog's Online Preview Agreement)"
    return 0
  fi

  if ! command -v boost >/dev/null 2>&1; then
    log "  installing boost (boost.jfrog.com, preview software)..."
    tmp_installer=$(mktemp "${TMPDIR:-/tmp}/agentkit-boost-install.XXXXXX" 2>/dev/null) || tmp_installer=""
    if [ -z "$tmp_installer" ]; then
      warn "could not create temp file -- skipping boost install; re-run with --with-boost once resolved"
      return 0
    fi
    if fetch_url "$BOOST_INSTALL_URL" "$tmp_installer"; then
      got_hash=$(file_sha256 "$tmp_installer")
      if [ -n "$got_hash" ] && [ "$got_hash" = "$BOOST_INSTALL_SH_SHA256" ]; then
        sh "$tmp_installer" \
          || warn "boost install failed -- skipping; re-run with --with-boost once resolved"
      elif [ -z "$got_hash" ]; then
        warn "no sha256sum/shasum available -- refusing to run unverified boost installer; re-run with --with-boost once resolved"
      else
        warn "boost installer sha256 mismatch (got $got_hash) -- refusing to run it; upstream may have changed (see pinning comment above)"
      fi
    else
      warn "boost installer download failed -- skipping; re-run with --with-boost once resolved"
    fi
    rm -f "$tmp_installer"
  fi
  if ! command -v boost >/dev/null 2>&1; then
    warn "boost installed but not on PATH yet -- open a new shell, then run: boost init --accept-terms"
    return 0
  fi

  OLD_IFS=$IFS; IFS=','
  for tool in $TOOLS; do
    IFS=$OLD_IFS
    case "$tool" in
      claude|cursor|copilot)
        if boost init "--$tool" --accept-terms >/dev/null 2>&1; then
          log "  wired: $tool (takes effect on its next session/reload)"
        else
          warn "  boost init --$tool failed -- see 'boost init --$tool --dry-run' for why"
        fi
        ;;
      antigravity) : ;;  # not a boost-supported target yet
      *) : ;;
    esac
    IFS=','
  done
  IFS=$OLD_IFS
}

if [ "$ACTION" = attest ]; then do_attest; exit 0; fi

if [ ! -d "$DIST" ]; then
  err "dist/ not found under $AGENTKIT_HOME -- is this a full clone of the agentkit repo?"
  exit 1
fi

case "$ACTION" in
  uninstall) do_uninstall; exit 0 ;;
  version) show_version; exit 0 ;;
esac

resolve_mode
if [ "$ACTION" = upgrade ]; then do_upgrade; exit 0; fi

TOOLS=${TOOLS:-claude,copilot,cursor,antigravity}
if [ "$KIT_MODE" = ondemand ]; then ondemand_gate; fi
init_state
run_install
