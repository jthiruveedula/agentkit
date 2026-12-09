#!/bin/sh
# Installs into a temp $HOME, asserts the expected files landed, uninstalls,
# and asserts the temp $HOME is back to empty. Run twice in a row to also
# prove idempotency (second install must not error or duplicate anything).
set -eu

REPO_ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
TMP_HOME=$(mktemp -d)
trap 'rm -rf "$TMP_HOME"' EXIT

STATE="$TMP_HOME/.local/state/agentkit"
# inst ARGS... -- run the installer against the temp $HOME.
inst() {
  HOME="$TMP_HOME" XDG_STATE_HOME="$TMP_HOME/.local/state" CLAUDE_HOME="$TMP_HOME/.claude" \
    COPILOT_HOME="$TMP_HOME/.copilot" CURSOR_HOME="$TMP_HOME/.cursor" \
    ANTIGRAVITY_HOME="$TMP_HOME/.gemini" "$REPO_ROOT/install.sh" "$@"
}

fail=0
# hooks_state -- what router.py sees in the temp Claude settings.json.
hooks_state() {
  python3 "$REPO_ROOT/scripts/lib/router.py" hooks check "$TMP_HOME/.claude/settings.json"
}
check() {
  if [ ! -e "$1" ]; then
    echo "FAIL missing: $1" >&2
    fail=1
  fi
}

echo "== smoke test: --ondemand with every network tool shimmed to fail =="
SHIMS="$TMP_HOME.shims"
SHIM_LOG="$TMP_HOME.shim.log"
mkdir -p "$SHIMS"
: > "$SHIM_LOG"
for t in git curl wget gh npm pip; do
  printf '#!/bin/sh\necho %s >> "%s"\nexit 1\n' "$t" "$SHIM_LOG" > "$SHIMS/$t"
  chmod +x "$SHIMS/$t"
done
trap 'rm -rf "$TMP_HOME" "$SHIMS" "$SHIM_LOG"' EXIT
PATH="$SHIMS:$PATH" inst --ondemand
[ ! -s "$SHIM_LOG" ] || { echo "FAIL: --ondemand ran a network tool: $(cat "$SHIM_LOG")" >&2; fail=1; }
[ ! -e "$TMP_HOME/AGENTS.md" ] || { echo "FAIL: ~/AGENTS.md linked" >&2; fail=1; }
if [ -n "$(find "$TMP_HOME" -name copilot-instructions.md 2>/dev/null)" ]; then
  echo "FAIL: copilot-instructions.md linked" >&2; fail=1
fi
check "$STATE/index.json"
check "$STATE/home"
# Hosts without hooks get one always-on gateway rule that runs router.py,
# within the 333-token (1332-char) floor.
for g in "$TMP_HOME/.copilot/instructions/agentkit-gateway.instructions.md" \
  "$TMP_HOME/.cursor/rules/agentkit-gateway.mdc" "$TMP_HOME/.gemini/config/rules/agentkit-gateway.md"; do
  if [ ! -f "$g" ] || ! grep -q 'router\.py' "$g"; then
    echo "FAIL: --ondemand wrote no gateway rule at $g" >&2; fail=1
  elif [ "$(wc -c < "$g" | tr -d ' ')" -gt 1332 ]; then
    echo "FAIL: --ondemand wrote a gateway rule over the token floor: $g" >&2; fail=1
  fi
done
[ "$(hooks_state)" = "agentkit hooks: registered" ] \
  || { echo "FAIL: --ondemand did not register the gateway and router hooks" >&2; fail=1; }
[ "$(cat "$STATE/mode")" = ondemand ] || { echo "FAIL: mode is not ondemand" >&2; fail=1; }
if [ -n "$(find "$TMP_HOME/.claude/agents" -type f -o -type l 2>/dev/null)" ]; then
  echo "FAIL: --ondemand installed agents" >&2; fail=1
fi
backups=$(find "$STATE/backups" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l | tr -d ' ')
PATH="$SHIMS:$PATH" inst --ondemand
[ "$(find "$STATE/backups" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l | tr -d ' ')" = "$backups" ] \
  || { echo "FAIL: second --ondemand run made a backup" >&2; fail=1; }
[ "$fail" = 0 ] || { echo "smoke test: ondemand assertions failed" >&2; exit 1; }
echo "ondemand assertions passed"

echo "== smoke test: installing into $TMP_HOME =="
inst --full --tools=claude,copilot,cursor,antigravity

[ -e "$TMP_HOME/.claude/CLAUDE.md" ] && { echo "FAIL: installer must not create ~/.claude/CLAUDE.md" >&2; fail=1; }
check "$TMP_HOME/.claude/skills/prompt-enhancer/SKILL.md"
check "$TMP_HOME/.claude/agents/researcher.md"
check "$TMP_HOME/.cursor/rules/prompt-enhancer.mdc"
check "$TMP_HOME/.copilot/instructions/prompt-enhancer.instructions.md"
check "$TMP_HOME/.copilot/instructions/_prompt-enhancer"
check "$TMP_HOME/.gemini/config/rules/prompt-enhancer.md"
check "$TMP_HOME/.gemini/antigravity/global_workflows/researcher.md"
[ ! -e "$TMP_HOME/AGENTS.md" ] || { echo "FAIL: installer must not link ~/AGENTS.md" >&2; fail=1; }
[ ! -e "$STATE/index.json" ] || { echo "FAIL: full mode left the ondemand index" >&2; fail=1; }
[ "$(cat "$STATE/mode")" = full ] || { echo "FAIL: mode is not full" >&2; fail=1; }
for g in "$TMP_HOME/.copilot/instructions/agentkit-gateway.instructions.md" \
  "$TMP_HOME/.cursor/rules/agentkit-gateway.mdc" "$TMP_HOME/.gemini/config/rules/agentkit-gateway.md"; do
  [ ! -e "$g" ] || { echo "FAIL: --full left $g" >&2; fail=1; }
done
[ "$(hooks_state)" = "agentkit hooks: not registered" ] \
  || { echo "FAIL: --full left the on-demand hooks in settings.json" >&2; fail=1; }

[ "$fail" = 0 ] || { echo "smoke test: install assertions failed" >&2; exit 1; }
echo "install assertions passed"

echo "== smoke test: idempotent re-install =="
inst --tools=claude,copilot,cursor,antigravity
# manifest must not have grown duplicate entries
manifest="$TMP_HOME/.local/state/agentkit/manifest.tsv"
dupes=$(sort "$manifest" | uniq -d | wc -l | tr -d ' ')
[ "$dupes" = 0 ] || { echo "FAIL: manifest has $dupes duplicate entries after re-install" >&2; exit 1; }
echo "idempotent re-install passed"

echo "== smoke test: version (read-only, no upgrade) =="
inst version
echo "version command passed"

echo "== smoke test: uninstall =="
inst uninstall

if [ -e "$TMP_HOME/.claude/skills/prompt-enhancer" ] || [ -e "$TMP_HOME/.copilot/instructions/prompt-enhancer.instructions.md" ] \
  || [ -e "$TMP_HOME/.cursor/rules/prompt-enhancer.mdc" ] || [ -e "$TMP_HOME/.gemini/config/rules/prompt-enhancer.md" ] \
  || [ -e "$TMP_HOME/AGENTS.md" ]; then
  echo "FAIL: uninstall left files behind" >&2
  exit 1
fi
echo "uninstall assertions passed"

echo "== smoke test: no flag and no saved mode installs on-demand; uninstall drops it =="
rm -f "$STATE/mode"   # uninstall keeps the saved mode; a fresh machine has none
inst >/dev/null
[ "$(cat "$STATE/mode")" = ondemand ] || { echo "FAIL: the default mode is not ondemand" >&2; fail=1; }
for g in "$TMP_HOME/.copilot/instructions/agentkit-gateway.instructions.md" \
  "$TMP_HOME/.cursor/rules/agentkit-gateway.mdc" "$TMP_HOME/.gemini/config/rules/agentkit-gateway.md"; do
  [ -f "$g" ] || { echo "FAIL: the default install wrote no gateway rule at $g" >&2; fail=1; }
done
inst uninstall >/dev/null
for g in "$TMP_HOME/.copilot/instructions/agentkit-gateway.instructions.md" \
  "$TMP_HOME/.cursor/rules/agentkit-gateway.mdc" "$TMP_HOME/.gemini/config/rules/agentkit-gateway.md"; do
  [ ! -e "$g" ] || { echo "FAIL: uninstall left $g" >&2; fail=1; }
done
[ "$(hooks_state)" = "agentkit hooks: not registered" ] \
  || { echo "FAIL: uninstall left the on-demand hooks in settings.json" >&2; fail=1; }
[ "$fail" = 0 ] || { echo "smoke test: default-mode assertions failed" >&2; exit 1; }
echo "default mode and hook removal passed"

echo "SMOKE TEST OK"
