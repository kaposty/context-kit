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

# THE LOOP GUARD IS FIRST, before anything can fail in a way that skips it.
case "$STDIN_JSON" in
  *'"stop_hook_active":true'*|*'"stop_hook_active": true'*) exit 0 ;;
esac

TRANSCRIPT="$(printf '%s' "$STDIN_JSON" \
  | sed -n 's/.*"transcript_path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)"
[ -n "$TRANSCRIPT" ] && [ -f "$TRANSCRIPT" ] || exit 0
command -v python3 >/dev/null 2>&1 || exit 0

STATE=".claude/.ask-guard-state"
COOLDOWN="${SESSION_LEDGER_ASK_GUARD_COOLDOWN_SEC:-60}"
NOW="$(date +%s 2>/dev/null || echo 0)"
if [ -f "$STATE" ]; then
  LAST="$(cat "$STATE" 2>/dev/null || echo 0)"
  case "$LAST" in ''|*[!0-9]*) LAST=0 ;; esac
  [ "$((NOW - LAST))" -lt "$COOLDOWN" ] && exit 0
fi

VERDICT="$(python3 - "$TRANSCRIPT" 2>/dev/null <<'PY'
import json, re, sys

path = sys.argv[1]
lines = []
try:
    with open(path, encoding="utf-8", errors="replace") as fh:
        for raw in fh:
            raw = raw.strip()
            if raw:
                lines.append(raw)
except OSError:
    raise SystemExit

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

records = []
for raw in lines:
    try:
        records.append(json.loads(raw))
    except ValueError:
        continue

start = 0
for i in range(len(records) - 1, -1, -1):
    if is_user_prompt(records[i]):
        start = i + 1
        break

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

[ "$VERDICT" = "BLOCK" ] || exit 0
printf '%s' "$NOW" >"$STATE" 2>/dev/null || true

# The reason is the whole payload of a block: a model told only "no" repeats itself.
python3 -c 'import json; print(json.dumps({"decision": "block", "reason": (
  "This turn hands the user a list of things that are theirs to decide and never asks. "
  "Put them through AskUserQuestion now, before ending: at most four, the ones that hold up "
  "the most, each with your recommendation as the first option and the reason for it in that "
  "option'"'"'s description. Do not repeat the list as prose, and do not re-explain the "
  "answer you already gave. Anything the work itself settles, keep settling without asking."
)}))' 2>/dev/null || exit 0
exit 0
