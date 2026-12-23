#!/usr/bin/env bash
# ask-guard.sh: the one guard on the ask-the-user rule.
#
# Wire to: Stop, matcher "*"
#
# WHY THIS EXISTS, after three releases of arguing that prose is enough. Measured 2026-08-28
# in a project where the rule was delivered three times over: the primed session-start block
# carried it (7670 characters, the sentence present in the emitted payload), the project's own
# CLAUDE.md demanded the tool under its first non-negotiable rule, and the delivered brief
# command carried the closing step. The reply still ended with a heading naming four things
# that were the user's to decide, one of them a written-out question. That is the adherence
# floor this kit already recorded once: a rule of this shape halves violations and never
# reaches zero, and the residue lands in exactly this form.
#
# IT BLOCKS, IT DOES NOT WHISPER, and that is the only reason it is worth its risk. A Stop
# hook that returns `additionalContext` reaches the model after the turn is over, which helps
# next time and not this time. `{"decision":"block","reason":...}` ends the stop instead, and
# the model continues with the reason in hand. The user sees the answer they were going to get
# PLUS the question, rather than the answer alone.
#
# NARROW ON PURPOSE. It fires only where all three hold:
#   1. a list of at least two items,
#   2. a lead-in that hands those items to the user ("was bei dir liegt", "your call"),
#   3. no AskUserQuestion call anywhere in the same turn.
# A status list does not trigger it. A single sentence does not trigger it. The earlier claim
# sentinel in a sibling project proved the alternative: a guard hunting words finds words
# rather than refusals, and its false alarm cost more than the case it caught.
#
# IT CANNOT LOOP. The harness sets `stop_hook_active` on the stop that follows a block, and
# this returns immediately when it sees it. A cooldown file is the second belt.
#
# Overrides: SESSION_LEDGER_ASK_GUARD=off to disable,
#            SESSION_LEDGER_ASK_GUARD_COOLDOWN_SEC (60).
# Project-agnostic. Fail-open: anything unexpected exits 0 and the turn ends normally.

set -uo pipefail
[ "${SESSION_LEDGER_ASK_GUARD:-on}" = "off" ] && exit 0

STDIN_JSON="$(cat 2>/dev/null || true)"
# A hand ends here, and the hook goes to the project it belongs to. See _hook_env.sh.
_SELF_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"
_ENV_SH="$(dirname "$0")/_hook_env.sh"
[ -f "$_ENV_SH" ] && . "$_ENV_SH"

# THE LOOP GUARD IS FIRST, before anything can fail in a way that skips it.
case "$STDIN_JSON" in
  *'"stop_hook_active":true'*|*'"stop_hook_active": true'*) exit 0 ;;
esac

TRANSCRIPT="$(printf '%s' "$STDIN_JSON" \
  | sed -n 's/.*"transcript_path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)"
[ -n "$TRANSCRIPT" ] && [ -f "$TRANSCRIPT" ] || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

STATE=".claude/.ask-guard-state"
LOG=".claude/log/ask-guard.log"
COOLDOWN="${SESSION_LEDGER_ASK_GUARD_COOLDOWN_SEC:-60}"
NOW="$(date +%s 2>/dev/null || echo 0)"

# THE ORDER HERE IS THE POINT, and it was the other way round for one release. Checking the
# cooldown BEFORE looking at the turn is cheaper and makes silence ambiguous: a turn nobody
# examined and a turn that came back clean produce exactly the same nothing, so "it did not
# fire" stops carrying information. Reported from a sibling project that found the same shape
# in its own latch. A latch owes three answers, yes, no, and "I could not measure", and the
# third one has to be visible somewhere. So the turn is examined first, and a suppression is
# written to the log rather than swallowed.
_log() {
  mkdir -p "$(dirname "$LOG")" 2>/dev/null || return 0
  printf '%s ask-guard %s\n' "$(date -Iseconds 2>/dev/null || date)" "$1" >>"$LOG" 2>/dev/null || true
}

# -B because the reader is imported from beside this hook, and Python would leave its bytecode
# there: a hook writes nothing into the kit. Under -I the environment variable does not count.
VERDICT="$(python3 -I -B - "$TRANSCRIPT" "$_SELF_DIR" 2>/dev/null <<'PY'
import re, sys

sys.path.insert(0, sys.argv[2])
try:
    from transcript_tail import NotExamined, last_turns
except ImportError:
    print("UNREAD transcript_tail.py is missing beside the hook")
    raise SystemExit
path = sys.argv[1]

# THE TURN IS WHAT FOLLOWS THE LAST REAL USER MESSAGE. A tool result is also typed "user",
# so it is skipped: counting it would cut the turn in half at every tool call and hide the
# AskUserQuestion that happened before it.
def is_user_prompt(rec):
    if rec.get("type") != "user":
        return False
    content = rec.get("message", {}).get("content")
    if isinstance(content, list):
        return not any(b.get("type") == "tool_result" for b in content if isinstance(b, dict))
    return True

# Two turns, because the grace below looks exactly one turn back.
try:
    records = last_turns(path, is_user_prompt, 2)
except NotExamined as why:
    print("UNREAD %s" % why)
    raise SystemExit
except OSError:
    raise SystemExit

bounds = [i for i, rec in enumerate(records) if is_user_prompt(rec)]
start = bounds[-1] + 1 if bounds else 0

# ONE ROUND OF GRACE, AND IT IS NOT A COURTESY. Reported from a session that counted its own
# day: four times it asked through the tool and then, in the NEXT turn, reported the answers
# and listed what still sat with the user. That shape is a report about a question already
# put through the right channel, not a handover. Without this the guard fires roughly once
# per question round, and a guard with that rate is switched off within a day. It is the same
# signal as the one below, moved back exactly one turn, and it inspects no content.
#
# THE GAP IT LEAVES, named rather than solved: only ONE round. If the turn after that, and
# the one after that, keep handing decisions over as prose, the guard fires again. Closing
# that would mean counting decision points since the last answered question, which is no
# longer a question of form, and a guard that starts reading meaning is the one that produces
# the false alarms this design exists to avoid.
if len(bounds) >= 2:
    prev = records[bounds[-2] + 1:bounds[-1]]
    for rec in prev:
        if rec.get("type") != "assistant":
            continue
        for block in rec.get("message", {}).get("content", []) or []:
            if isinstance(block, dict) and block.get("type") == "tool_use" \
               and block.get("name") == "AskUserQuestion":
                raise SystemExit

texts, tools = [], []
for rec in records[start:]:
    if rec.get("type") != "assistant":
        continue
    for block in rec.get("message", {}).get("content", []) or []:
        if not isinstance(block, dict):
            continue
        if block.get("type") == "text":
            texts.append(block.get("text", ""))
        elif block.get("type") == "tool_use":
            tools.append(block.get("name", ""))

if "AskUserQuestion" in tools or not texts:
    raise SystemExit

# THE LEAD-IN, NOT THE WORD. These match a line that hands things over, and the decision is
# only taken when a list follows it. "bei dir" inside a paragraph is not a handover.
ADDRESS = re.compile(
    r"(bei\s+(dir|Dir|euch)\b|liegt\s+bei\b|deine?\s+Entscheidung|du\s+entscheidest"
    r"|brauche\s+ich\s+von\s+dir|wartet?\s+auf\s+dich"
    r"|your\s+call|up\s+to\s+you|yours\s+to\s+decide|for\s+you\s+to\s+decide"
    r"|blocked\s+on\s+you|waiting\s+on\s+you|needs?\s+your\s+(decision|call|answer))",
    re.IGNORECASE)
ITEM = re.compile(r"^\s*(?:\d+[.)]|[-*•])\s+\S")

text = texts[-1]
body = text.splitlines()
hit = False
for idx, line in enumerate(body):
    if not ADDRESS.search(line):
        continue
    # A list has to START within the next three non-empty lines, and hold two items.
    seen, count = 0, 0
    for follow in body[idx + 1:]:
        if not follow.strip():
            continue
        seen += 1
        if ITEM.match(follow):
            count += 1
        elif count == 0 and seen > 3:
            break
        if count >= 2:
            hit = True
            break
    if hit:
        break

if hit:
    print("BLOCK")
PY
)"

case "$VERDICT" in UNREAD\ *) _log "not examined: ${VERDICT#UNREAD }" ;; esac
[ "$VERDICT" = "BLOCK" ] || exit 0

if [ -f "$STATE" ]; then
  LAST="$(cat "$STATE" 2>/dev/null || echo 0)"
  case "$LAST" in ''|*[!0-9]*) LAST=0 ;; esac
  if [ "$((NOW - LAST))" -lt "$COOLDOWN" ]; then
    _log "suppressed by cooldown ($((NOW - LAST))s since the last block, window ${COOLDOWN}s); the turn WOULD have been sent back"
    exit 0
  fi
fi

printf '%s' "$NOW" >"$STATE" 2>/dev/null || true
_log "blocked: a list of decisions was handed over with no AskUserQuestion call in the turn"

# The reason is the whole payload of a block: a model told only "no" repeats itself. The last
# sentence speaks of a checkpoint, and no hook asks for one where the ledger is read only.
RO=""; command -v _ck_readonly >/dev/null 2>&1 && _ck_readonly "$(_ck_ledger)" && RO=1
python3 -c 'import json, sys; print(json.dumps({"decision": "block", "reason": (
  "This turn hands the user a list of things that are theirs to decide and never asks. "
  "Put them through AskUserQuestion now, before ending: at most four, the ones that hold up "
  "the most, each with your recommendation as the first option and the reason for it in that "
  "option'"'"'s description. Do not repeat the list as prose, and do not re-explain the "
  "answer you already gave. Anything the work itself settles, keep settling without asking."
  + ("" if sys.argv[1:] == ["1"] else
  " If a checkpoint was requested at this same stop, its marker comes first: run the pass, "
  "then ask, so that it does not wait for an answer.")
)}))' $RO 2>/dev/null || exit 0
exit 0
