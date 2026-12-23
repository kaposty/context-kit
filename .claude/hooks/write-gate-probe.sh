#!/usr/bin/env bash
# write-gate-probe.sh: one blocked stop after a refused write, and a record of what it did.
#
# Wire to: Stop, matcher "*"
#
# WHAT IT IS FOR, and it is a measurement before it is a fix. The harness refuses `Write` and
# `Edit` with `Permission to use Write has been denied` and `toolDenialKind: permission-rule`
# for the REST OF THE TURN in which a plan was approved. Measured five times between
# 2026-08-22 and 2026-08-30, in two projects, across harness versions 2.1.234, 2.1.237 and
# 2.1.246; the identical write goes through in the next turn with nothing changed. Reported to
# Anthropic on 2026-08-28. `1.6.11` avoids the window by ending the turn at the approval,
# which costs the user one message.
#
# THE OPEN QUESTION THIS ANSWERS. A `Stop` block ends the stop and the model continues. If
# that continuation counts as a new turn, the gate is open again and the retry lands, and then
# the window costs nobody anything. If it does not, the block is worthless here. Nothing in
# the record settles it: every transcript on the measuring machine was searched for a
# `Stop hook feedback` block sitting between a `permission-rule` refusal and a write that then
# succeeded, and there were zero cases IN EITHER DIRECTION. The two events have never met. So
# this hook makes them meet, exactly once per turn, and writes down what happened. Until
# `.claude/log/write-gate-probe.log` says `LIFTED` or `STILL-REFUSED`, nobody may claim either.
#
# NARROW ON PURPOSE, because a guard with the wrong rate gets switched off within a day, which
# this kit has already paid for once. It fires only where all four hold:
#   1. the turn contains an approved plan (`plan_mode_exit`),
#   2. a `Write` or `Edit` in that turn came back with `toolDenialKind: permission-rule`,
#   3. no `Write` or `Edit` has succeeded since that refusal,
#   4. the stop is not itself the result of a block.
# A human clicking "no" is NOT this: that arrives as `user-rejected` and is left alone.
#
# IT CANNOT LOOP. The harness sets `stop_hook_active` on the stop that follows a block. This
# never blocks on such a stop; it uses it for the other half of the job, reading what the
# retry did and logging the verdict. One block per turn, and the state file is the second belt.
#
# Overrides: SESSION_LEDGER_WRITE_GATE_PROBE=off to disable.
# Project-agnostic. Fail-open: anything unexpected exits 0 and the turn ends normally.

set -uo pipefail
[ "${SESSION_LEDGER_WRITE_GATE_PROBE:-on}" = "off" ] && exit 0

STDIN_JSON="$(cat 2>/dev/null || true)"
# A hand ends here, and the hook goes to the project it belongs to. See _hook_env.sh.
_SELF_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"
_ENV_SH="$(dirname "$0")/_hook_env.sh"
[ -f "$_ENV_SH" ] && . "$_ENV_SH"

TRANSCRIPT="$(printf '%s' "$STDIN_JSON" \
  | sed -n 's/.*"transcript_path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)"
[ -n "$TRANSCRIPT" ] && [ -f "$TRANSCRIPT" ] || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

STATE=".claude/.write-gate-probe-state"
LOG=".claude/log/write-gate-probe.log"

_log() {
  mkdir -p "$(dirname "$LOG")" 2>/dev/null || return 0
  printf '%s write-gate-probe %s\n' "$(date -Iseconds 2>/dev/null || date)" "$1" >>"$LOG" 2>/dev/null || true
}

AFTER_BLOCK=no
case "$STDIN_JSON" in
  *'"stop_hook_active":true'*|*'"stop_hook_active": true'*) AFTER_BLOCK=yes ;;
esac

# The turn is read the same way in both halves, so the reader is one program with a mode.
# -B for the reason in ask-guard.sh: the import must not leave bytecode in the kit.
VERDICT="$(python3 -I -B - "$TRANSCRIPT" "$AFTER_BLOCK" "$_SELF_DIR" 2>/dev/null <<'PY'
import sys

sys.path.insert(0, sys.argv[3])
try:
    from transcript_tail import NotExamined, last_turns
except ImportError:
    print("UNREAD transcript_tail.py is missing beside the hook")
    raise SystemExit

path, after_block = sys.argv[1], sys.argv[2] == "yes"

# THE TURN IS WHAT FOLLOWS THE LAST REAL USER MESSAGE. A tool result is also typed "user",
# so it is skipped: counting it would cut the turn at every tool call, and the approval this
# hook keys on always sits behind several of them. A `Stop hook feedback` message is a
# continuation of the same turn, not a new one, so it does not close the window either.
def is_user_prompt(rec):
    if rec.get("type") != "user":
        return False
    content = rec.get("message", {}).get("content")
    if isinstance(content, list):
        return not any(b.get("type") == "tool_result" for b in content if isinstance(b, dict))
    if isinstance(content, str):
        return not content.startswith("Stop hook feedback")
    return True

try:
    records = last_turns(path, is_user_prompt, 1)
except NotExamined as why:
    print("UNREAD %s" % why)
    raise SystemExit
except OSError:
    raise SystemExit

bounds = [i for i, rec in enumerate(records) if is_user_prompt(rec)]
start = bounds[-1] + 1 if bounds else 0
turn = records[start:]

approved = any(rec.get("type") == "attachment"
               and rec.get("attachment", {}).get("type") == "plan_mode_exit"
               for rec in turn)

writes = {}          # tool_use id -> path
denied = None        # (id, path) of the last permission-rule refusal
recovered = False    # a write landed after that refusal
for rec in turn:
    content = rec.get("message", {}).get("content")
    if not isinstance(content, list):
        continue
    for block in content:
        if not isinstance(block, dict):
            continue
        if block.get("type") == "tool_use" and block.get("name") in ("Write", "Edit"):
            writes[block.get("id")] = (block.get("input") or {}).get("file_path", "")
        elif block.get("type") == "tool_result" and block.get("tool_use_id") in writes:
            path_of = writes[block["tool_use_id"]]
            if block.get("is_error"):
                # A human clicking "no" arrives as user-rejected and is not this hook.
                if rec.get("toolDenialKind") == "permission-rule":
                    denied, recovered = (block["tool_use_id"], path_of), False
            else:
                if denied:
                    recovered = True

if after_block:
    # The other half of the job: say what the retry did, so the log carries a verdict rather
    # than a silence. "I could not measure" is a third answer and it has to be visible too.
    if not denied:
        print("RECORD NOT-RETRIED no refusal left in the turn")
    elif recovered:
        print("RECORD LIFTED a write landed after the blocked stop: %s" % denied[1])
    else:
        print("RECORD STILL-REFUSED the retry was refused again: %s" % denied[1])
    raise SystemExit

if not approved:
    raise SystemExit
if not denied or recovered:
    raise SystemExit
print("BLOCK %s" % denied[1])
PY
)"

case "$VERDICT" in
  RECORD\ *)
    _log "${VERDICT#RECORD }"
    rm -f "$STATE" 2>/dev/null || true
    exit 0
    ;;
  BLOCK\ *) ;;
  UNREAD\ *) _log "not examined: ${VERDICT#UNREAD }"; exit 0 ;;
  *) exit 0 ;;
esac

TARGET="${VERDICT#BLOCK }"
# A refusal by the guard over a foreign ledger looks like the one this probe is after. It is meant,
# and a retry is the last thing to ask for.
if command -v _ck_protected >/dev/null 2>&1; then
  while IFS= read -r _l; do
    [ -n "$_l" ] && [ "$TARGET" -ef "$_l" ] || continue
    _log "stood down: the refused write was to the ledger of another session, read only"; exit 0
  done <<LIST
$(_ck_protected)
LIST
fi

# One block per turn. The state file carries the path, so a second refusal on the SAME target
# inside the same turn is recognised as the one already probed rather than probed again.
if [ -f "$STATE" ] && [ "$(cat "$STATE" 2>/dev/null || true)" = "$TARGET" ]; then
  _log "stood down: already blocked once in this turn for $TARGET"
  exit 0
fi

mkdir -p "$(dirname "$STATE")" 2>/dev/null || true
printf '%s' "$TARGET" >"$STATE" 2>/dev/null || true
_log "blocked once after a permission-rule refusal on $TARGET, measuring whether the block lifts the gate"

python3 -c 'import json,sys; print(json.dumps({"decision": "block", "reason": (
  "A write in this turn came back refused by the harness, not by anything you did: an "
  "approved plan does not lift that gate, and it is a known defect. Retry the same write "
  "once, now, unchanged: " + sys.argv[1] + ". If it is refused again, do not take a second "
  "route and do not ask about permissions. Say in one sentence that the write is blocked "
  "until the next turn, hand back what you would have written, and end."
)}))' "$TARGET" 2>/dev/null || exit 0
exit 0
