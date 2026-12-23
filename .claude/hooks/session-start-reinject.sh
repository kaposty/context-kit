#!/usr/bin/env bash
# session-start-reinject.sh: Session Ledger, part 2 of 3 (compact best-effort + resume).
#
# Wire to: SessionStart, matcher "compact" (and "resume" for a resumed session, "fork" for
# a branched one). fork is not a third case, it is the same case under a new name: up to
# v2.1.213 a forked session reported source "resume" and was covered by that matcher, and
# from v2.1.214 the harness reports "fork" instead. Wiring that omits it loses the restore
# in every session made with /branch, /fork or --fork-session, silently and with exit 0.
#
# Emits the ledger after the compaction summary already exists. A pre-compaction hook can hand
# the summary instructions, and since 1.8.1 precompact-guard.sh does [documentation, not
# measured here: Claude Code hooks reference, read 2026-12-22], but a summary is still a
# paraphrase, so the ledger is written during the session and read back here, about a second
# after the compaction [measured 2026-12-23: 65 of 65]. The ledger FILE on disk plus a re-read
# line in the instruction file of the project stay the net below it.
#
# The budgeting rules live in ledger_render.py next to this file, shared with the prime
# hook: sections are allocated by priority so the delta sections (VERIFIED, DROPPED)
# cannot be evicted by earlier bloat, and clipping counts characters, not bytes.
#
# Project-agnostic. Always exits 0: a failed hook must never break a session.
#
# SILENT BY CONSTRUCTION, like the prime hook next to it: the restore is delivered as a
# JSON result with `suppressOutput` plus `hookSpecificOutput.additionalContext`, so it
# reaches the model without being rendered as a message. Plain stdout is the fallback for a
# machine without python3.

set -uo pipefail

# The carrier path, see session-start-prime.sh for why this is a variable.
LEDGER="${SESSION_LEDGER_FILE:-.claude/session-ledger.md}"
# Well under the 10k hook cap, leaving room for other hooks. Minus the fixed preamble
# this leaves 6550 for the body, which is MORE than the prime hook's 6000, so prime is
# the binding constraint the ledger-lint limit is pinned to, not this number.
BUDGET=7000
# WHERE THE RENDERER LIVES. Resolved next to this script first, with the classic install
# path as fallback. The hardcoded ".claude/hooks/..." was a silent bottleneck: install the
# hooks anywhere else, which is exactly what a plugin install does
# (${CLAUDE_PLUGIN_ROOT}/hooks/), and the renderer is simply not found. Nothing errors; the
# restore quietly drops to the byte-cut fallback that this whole file exists to avoid.
_SELF_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"
RENDER="${_SELF_DIR:-.claude/hooks}/ledger_render.py"
[ -f "$RENDER" ] || RENDER=".claude/hooks/ledger_render.py"

STDIN_JSON="$(cat 2>/dev/null || true)"
# A hand ends here, and the hook goes to the project it belongs to. See _hook_env.sh.
_ENV_SH="$(dirname "$0")/_hook_env.sh"
[ -f "$_ENV_SH" ] && . "$_ENV_SH"

SOURCE="$(printf '%s' "$STDIN_JSON" \
  | sed -n 's/.*"source"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)"
# Read for one reason only: the checkpoint marker is per session, so the session has to be
# told the filename it must write. This hook covers compact, resume and fork, which is
# exactly where an earlier statement of it has just been summarised away.
SESSION_ID="$(printf '%s' "$STDIN_JSON" \
  | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)"

# Instrumentation: every call leaves a line, so it is provable whether the harness
# really invokes this hook after a real /compact (the transcript alone is ambiguous:
# the harness re-attaches open files anyway). Logging only, no context impact.
# RESOLVE `auto` WHERE THE KNOWLEDGE IS. Reported from the field: sessions started from a
# desktop or IDE surface get no environment of their own (24 fields in a real session record,
# none of them env, args or command), so the only place a user can set SESSION_LEDGER_FILE is
# the `env` block in settings.json, which is per DIRECTORY and therefore puts everybody back on
# one file. The hooks receive the session id at run time, so `auto` set once in settings.json
# gives every session its own carrier, including sessions nobody can hand an environment to.
# FAIL-SAFE: no id, or an id that could escape the directory, falls back to the shared default
# rather than to anything constructed out of it.
if [ "${SESSION_LEDGER_FILE:-}" = "auto" ]; then
  case "${SESSION_ID:-}" in
    ''|*[!a-zA-Z0-9._-]*) LEDGER=".claude/session-ledger.md" ;;
    *) LEDGER=".claude/session-ledger.${SESSION_ID}.md" ;;
  esac
fi

LOG=".claude/log/session-ledger-hook.log"
mkdir -p "$(dirname "$LOG")" 2>/dev/null || true
_log() { printf '%s reinject source=%s %s\n' "$(date -Iseconds 2>/dev/null || date)" "${SOURCE:-?}" "$1" >>"$LOG" 2>/dev/null || true; }

case "${SOURCE:-compact}" in
  compact|resume|fork) ;;
  *) _log "skip (source is not compact/resume/fork)"; exit 0 ;;
esac

# A session that comes back in the middle of a checkpoint is asked again at its next stop.
[ "$SOURCE" = "resume" ] && [ -n "$SESSION_ID" ] && [ "${SESSION_LEDGER_CHECKPOINT_TRIGGER:-off}" = "on" ] \
  && rm -f ".claude/.checkpoint-trigger-state.$SESSION_ID" 2>/dev/null

# A MARKER RELEASES ONE COMPACTION, and this is the one it was written for. Left in place it let two
# more through in the middle of new work, because it was still younger than ten minutes [measured
# 2026-12-23, 2.1.354]. It stands up here because the hook has early exits below. Both places, or
# _hook_env.sh brings it along once more from the checkout a session left. An opt-out is a word
# about the project and not a checkpoint, so it stays. Without the switch nothing changes.
if [ "$SOURCE" = "compact" ] && [ "${SESSION_LEDGER_CHECKPOINT_TRIGGER:-off}" = "on" ]; then
  case "${SESSION_ID:-}" in
    ''|*[!a-zA-Z0-9._-]*) ;;
    *) for _m in "" "${_CK_CONF:-}"; do
         _m="${_m}.claude/.checkpoint-ready.$SESSION_ID"
         grep -qis 'nothing-to-preserve' "$_m" || rm -f "$_m" 2>/dev/null
       done ;;
  esac
fi

PAYLOAD=""
_add() { PAYLOAD="${PAYLOAD}${1}
"; }
# Suppressed JSON result, same contract as the prime hook: the model gets the restore, the
# transcript stays clean. json.dumps handles the escaping, which a restored ledger line
# full of quotes and backslashes genuinely needs.
_deliver() {
  if command -v python3 >/dev/null 2>&1 \
     && printf '%s' "$PAYLOAD" | python3 -c 'import json,sys
print(json.dumps({"suppressOutput": True,
                  "hookSpecificOutput": {"hookEventName": "SessionStart",
                                         "additionalContext": sys.stdin.read()}}))' 2>/dev/null; then
    return 0
  fi
  printf '%s' "$PAYLOAD"   # no python3: visible, but a visible restore beats none
}

# Under `auto` a fork, or any session without a ledger, is told which filled one lies beside
# it. See _hook_env.sh. An untouched skeleton after compact or resume stays silent, because
# the start of that session already named it.
if [ ! -s "$LEDGER" ] || [ "${SOURCE:-compact}" = "fork" ]; then
  PRED=""
  command -v _ck_predecessor >/dev/null 2>&1 && PRED="$(_ck_predecessor "$LEDGER")"
  [ -n "$PRED" ] && { _add "$PRED"; _deliver && _log "named the newest filled ledger beside an empty one"; exit 0; }
fi

[ -s "$LEDGER" ] || { _log "no-op (no ledger, or empty)"; exit 0; }

# THE OWNER VERDICT HAS TO TRAVEL THIS PATH TOO. Reported from the field on 2026-08-19 and
# reproduced in this project's own log: all of the attribution logic sat in the prime hook,
# which runs on startup|clear, while this one covers compact, resume and fork, the door a
# working day actually uses. Both fired in the same second, prime logging foreign=1 and this
# hook restoring the very same ledger with nothing said, so another session's TASK stood in
# the model's context twice with no sign that it was not its own.
#
# FOREIGN ONLY, and that is a decision rather than an omission. An unsigned ledger names
# nobody to be wrong about, and a warning here would fire on every resume of every ledger
# that was never stamped, which is most of them. That case stays with prime, where the claim
# instruction already lives and where it costs no budget.
FOREIGN=0
# Same parse as prime: the stamp may carry a human readable suffix after the id
# (`_session: <uuid> (Manager, Desktop)_`), so the first field is the id and the rest is not.
OWNER="$(sed -n 's/^_session: \(.*\)_$/\1/p' "$LEDGER" 2>/dev/null | head -1 | awk '{print $1}')"
if [ -n "$SESSION_ID" ] && [ -n "$OWNER" ] && [ "$OWNER" != "$SESSION_ID" ]; then FOREIGN=1; fi

# Built here and not at the point of use, because its length has to come off the body budget
# below. A verdict that pushes the payload past the harness cap would be paid for by cutting
# the reasoning it is warning about.
VERDICT=""
RO=0; command -v _ck_readonly >/dev/null 2>&1 && _ck_readonly "$LEDGER" && RO=1
if [ "$RO" -eq 1 ]; then
  VERDICT="> **This ledger belongs to another session** (\`${OWNER}\`, and this session is
> \`${SESSION_ID}\`). It is read only here: do not edit, move or re-sign it. What follows is
> background. Its task is not yours, and its open questions are not yours to put to the user."
elif [ "$FOREIGN" -eq 1 ]; then
  VERDICT="> **This ledger is signed by a different session** (\`${OWNER}\`, and this session
> is \`${SESSION_ID}\`). It is restored anyway: you may have taken the work over, and losing
> the reasoning is worse than reading somebody else's. Until you have, read \`## TASK\` below
> as somebody else's and do not append to, trim or archive the file. If the work IS yours,
> take the ledger over by setting its \`_session:\` line to this session's id."
fi

# The preamble and canary printed around the body count against the same output cap,
# so the body gets the budget minus that fixed overhead.
BODY_BUDGET=$(( BUDGET - 450 - ${#VERDICT} ))

BODY=""
RC=1
if [ -f "$RENDER" ]; then
  BODY="$(python3 "$RENDER" "$LEDGER" "$BODY_BUDGET" 2>/dev/null)"
  RC=$?
fi

# Renderer contract: 0 = complete, 4 = partial (something canonical clipped or omitted),
# 3 = nothing but an untouched skeleton, anything else = unusable.
# Exit 3 must stay silent; falling back to a raw cut would re-inject the empty shell.
if [ "$RC" -eq 3 ]; then _log "no-op (only empty sections)"; exit 0; fi

COMPLETE=0
[ "$RC" -eq 0 ] && COMPLETE=1

# Any other failure (renderer missing, no python): degrade to a plain cut rather than
# losing the restore entirely. This is a BYTE cut and can split a multi-byte character,
# so iconv drops a broken tail where it exists, and the restore is never called complete.
if { [ "$RC" -ne 0 ] && [ "$RC" -ne 4 ]; } || [[ "$BODY" != *[!' ']* ]]; then
  BODY="$(head -c "$BODY_BUDGET" "$LEDGER" 2>/dev/null \
    | { iconv -c -f UTF-8 -t UTF-8 2>/dev/null || cat; })"
  COMPLETE=0
  _log "fallback (renderer unusable, raw cut)"
fi

# Pattern matches and not `${BODY// /}`: quadratic in bash 3.2, see _emit in the prime hook.
[[ "$BODY" == *[!' ']* ]] || { _log "no-op (empty body)"; exit 0; }

SIZE=${#BODY}

# THE CANARY MUST NOT BE FORGEABLE. It is a verdict this hook issues, and the project
# instruction keys off it: no canary means read the ledger from disk. If the ledger FILE
# happens to contain the canary text, and it can, because a restored block is exactly the
# kind of thing that gets pasted into a ledger, then the body carries a canary this hook
# never vouched for, and an incomplete restore reads as a complete one. That is the single
# worst failure available here: it suppresses the fallback in the case that needs it.
# So the body is stripped of any such line before it is wrapped, and the verdict below is
# the only one that can survive.
BODY="$(printf '%s' "$BODY" | grep -v -e 'CTX-LEDGER-RESTORED' -e 'do not see this canary' \
                                      -e 'Restore INCOMPLETE (no canary)' || true)"
[[ "$BODY" == *[![:space:]]* ]] || { _log "no-op (body was nothing but canary lines)"; exit 0; }

_add "# Session Ledger (restored after ${SOURCE:-compact})"
_add ""
_add "> Reasoning carried across the summary. Mechanical state (branch, open PRs,"
_add "> todos, build status) is deliberately NOT here: re-derive it if you need it."
_add ""
[ -n "$VERDICT" ] && { _add "$VERDICT"; _add ""; }
_add "$BODY"

# THE CANARY IS A VERDICT, NOT A DECORATION. The project instruction file keys off it:
# no canary means read the ledger from disk. Emitting it whenever this hook ran would
# suppress that fallback in precisely the cases that need it, so every restore defect
# would end in "reasoning gone, fallback disabled, success signal shown". It is emitted
# only for a restore the renderer reported COMPLETE.
_add ""
if [ "$COMPLETE" -eq 1 ]; then
  _add "_Canary CTX-LEDGER-RESTORED: the reasoning above came from the session ledger, complete."
  _add "If a later turn lacks it and you do not see this canary, read \`$LEDGER\` before continuing._"
else
  _add "_Restore INCOMPLETE (no canary): the block above is cut or degraded, so parts of the"
  _add "reasoning are missing. Read \`$LEDGER\` before you rely on it._"
fi

# WAKE UP. A compaction that ran by itself has nobody waiting to say what comes next, so this does.
# It is text and not a skill: a skill has to be in the list, costs its whole body, and is attached
# again after every further compaction. The first lines lift what Claude Code puts under its own
# summary, "resume directly, do not recap" [read in the request after a compaction, 2.1.354]. The
# rule about asking stays out here, because a dialog nobody answers stops the session.
if [ "$SOURCE" = "compact" ] && [ "$RO" -eq 0 ] && [ "${SESSION_LEDGER_CHECKPOINT_TRIGGER:-off}" = "on" ]; then
  _add ""
  _add "**Wake-up, $(date '+%A %Y-%m-%d %H:%M'). This window was just compacted and nobody may be watching.** The line"
  _add "above that says to resume without a recap does not hold here. An unanswered message from the user,"
  _add "above or below, comes first and replaces all of this. Otherwise:"
  _add "1. Catch up. Ledger, running tasks and git status are above, do not refetch them. Read the part"
  _add "   of the plan \`NEXT\` points to, and the ledger file only where the note above says INCOMPLETE."
  _add "2. Think before you act. What did the user order that is not finished? What in \`NEXT\` or \`OPEN\` is"
  _add "   done, wrong or overtaken? Which step makes another cheaper or unnecessary? What can go"
  _add "   wrong with the first one, and how would you notice? What can only the user settle?"
  _add "3. Write the answer into the ledger, only into its \`##\` sections: at most five steps under \`NEXT\`,"
  _add "   the one that saves work first, each with its reason; questions under \`OPEN\` as \`QUESTION:\` with"
  _add "   your recommendation. Leave the marker alone, it belongs to the next checkpoint."
  _add "4. Tell the user in at most three short lines, in their language: what comes next and why,"
  _add "   what waits on them. Not a word about compaction, checkpoint or ledger."
  _add "5. Go on with work the user ordered that is unfinished. If there is none, stop: start nothing new,"
  _add "   send nothing, open no dialog."
else
# THE ONE RULE THAT HAS TO SURVIVE THE SUMMARY. Everything else in this hook is the ledger
# coming back; this is the exception, and it is here because the primed block that carries it
# does NOT fire on compact, resume or fork. A rule that lives only there dies at the first
# compaction, which is exactly when a session is most likely to hand a decision back as a
# sentence instead of asking. Same wording as the primed block on purpose: two carriers, one
# text, so they cannot drift into saying different things.
_add ""
_add "**A question only the user can settle goes to the user.** Not \"that one is yours\", not"
_add "an \`OPEN\` item nobody was shown: where \`AskUserQuestion\` exists it is the channel, your"
_add "recommendation first, with its reason. The channel, not the frequency: what the work"
_add "settles, settle."
fi

[ -n "$SESSION_ID" ] && [ "$RO" -eq 0 ] && { _add ""; _add "Checkpoint marker for this session: \`${PWD}/.claude/.checkpoint-ready.${SESSION_ID}\`"; }

# FIRED is a claim about delivery, so it is written after it. It used to stand before the slow
# part of this hook, and a restore the harness cancelled at its limit read as complete in the
# log [measured 2026-12-22].
_deliver && _log "FIRED emit=${SIZE}b complete=${COMPLETE} foreign=${FOREIGN}"
exit 0
