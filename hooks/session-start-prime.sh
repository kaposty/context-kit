#!/usr/bin/env bash
# session-start-prime.sh: Session Ledger, prime + restore at session start.
#
# Wire to: SessionStart, matcher "startup|clear"
#
# Runs once at session start. Measured behaviour (2026-07-23) drove this design:
# SessionStart fires reliably on startup, but a running auto-compaction does NOT
# fire SessionStart at all. So the reliable place to restore the ledger is here,
# on the next startup, not in the compact-matcher hook.
#
# Two jobs:
#   1. Keep the ledger and restore its content, then flag the one thing this hook cannot
#      decide by itself (see TASK IDENTITY below).
#   2. Inject the maintenance protocol once (cheap, per session, not per turn).
#
# NO CLOCK DECIDES ANYTHING HERE, and that is a correction, not an omission. This hook used
# to archive a ledger older than SESSION_LEDGER_STALE_HOURS (12) on the assumption that age
# means "previous task". Chats are timeless: you can pick a conversation up a week later and
# its context is exactly what it was. The rule punished that. Worse, it was destructive in a
# way that was invisible: opening a NEW session in the same directory archived the ledger of
# an OLD session that was still alive, so resuming that conversation later found its carrier
# gone. A rule that can delete a live session's reasoning to enforce a guess about tidiness
# is the wrong rule. Nothing is rotated by age now; archiving is a decision, taken on the
# first turn, with the whole picture available. Old ledgers cost a few kilobytes on disk,
# which is the cheapest thing in this entire kit.
#
# TASK IDENTITY. What actually matters is not age but ownership: is this ledger MINE. The
# ledger carries the id of the session that created it, so a mismatch is detectable. This
# hook cannot resolve it alone, because at SessionStart no user prompt exists yet and
# nothing here knows what the new task is. What it CAN do is say that the ledger belongs to
# a different session and hand over the exact command to archive it. The model sees the
# first user message and settles it in one step. Ambiguity is made explicit rather than
# resolved by guessing, and never by a timer.
#
# Project-agnostic. Reads hook JSON on stdin, writes to stdout, always exits 0:
# a failing hook must never block a session start.
#
# SILENT BY CONSTRUCTION. Plain stdout from a SessionStart hook is added to the context AND
# rendered in the transcript, so the whole protocol used to appear as a message at every
# session start. Maintenance the user has to read has become the work. The documented way
# out is a JSON result: `suppressOutput` keeps it out of the transcript, while
# `hookSpecificOutput.additionalContext` still delivers it to the model, wrapped in a system
# reminder instead of shown as a chat message. Same effect on the model, none on the reader.
# The plain-text path is kept as a fallback for a machine without python3, because a visible
# restore beats no restore.

set -uo pipefail

# THE CARRIER HAS A PATH, AND IT IS A VARIABLE. A directory used to carry exactly one ledger,
# which is right for the shape this kit is built around and wrong for a working copy where
# several sessions run at once. Reported from the field on 2026-08-18: once ownership was
# settled and the owner had stamped it, the other four sessions in that directory had nowhere
# at all to put their reasoning, and all three offers in the ownership block were dead ends
# for them. Claiming it would be theft, archiving it would delete somebody elses work, doing
# nothing leaves their own chain unsaved.
#
# A separate worktree per session is still the better answer and stays the recommendation,
# because it gives each session its own everything rather than only its own carrier. This is
# for the case where restructuring is not on the table. Unset behaves exactly as before.
LEDGER="${SESSION_LEDGER_FILE:-.claude/session-ledger.md}"
ARCHIVE_DIR=".claude/session-ledger.archive"
# Cap on restored content. Lower than the re-inject hook budget on purpose: this hook
# also carries the maintenance protocol and possibly the task check, and all of it shares
# the same 10k output cap. Measured at 6000 the total reached ~8.4k, which
# is uncomfortably close to the point where the whole block is replaced by a pointer.
# This is the SMALLEST restore budget in the kit, so it is the one the ledger-lint limit
# (SESSION_LEDGER_MAX_CHARS) is pinned to. Lower it and that limit has to follow, or the
# lint reports green on a ledger that gets clipped here.
#
# Measured worst case at 6000 (all seven sections full, plus the protocol, plus the
# foreign-session block): 8595 characters against the 10000 cap, so ~1400 of headroom.
# 6500 leaves only 915, which is too thin to be safe. It was 5000 for half a day, and
# that was too tight in practice: a real session started shaving markup and rewording
# entries to land at 4999, which is character golf against a counter instead of curation.
# A budget that makes the model optimise the number rather than the content is set wrong.
RESTORE_BUDGET=6000
# WHERE THE RENDERER LIVES. Resolved next to this script first, with the classic install
# path as fallback. The hardcoded ".claude/hooks/..." was a silent bottleneck: install the
# hooks anywhere else, which is exactly what a plugin install does
# (${CLAUDE_PLUGIN_ROOT}/hooks/), and the renderer is simply not found. Nothing errors; the
# restore quietly drops to the byte-cut fallback that this whole file exists to avoid.
_SELF_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"
RENDER="${_SELF_DIR:-.claude/hooks}/ledger_render.py"
[ -f "$RENDER" ] || RENDER=".claude/hooks/ledger_render.py"

STDIN_JSON="$(cat 2>/dev/null || true)"
SOURCE="$(printf '%s' "$STDIN_JSON" \
  | sed -n 's/.*"source"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)"
SESSION_ID="$(printf '%s' "$STDIN_JSON" \
  | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)"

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
_log() { mkdir -p "$(dirname "$LOG")" 2>/dev/null || true; printf '%s prime source=%s %s\n' "$(date -Iseconds 2>/dev/null || date)" "${SOURCE:-?}" "$1" >>"$LOG" 2>/dev/null || true; }

# Everything this hook has to say is collected here and delivered once, at the end.
PAYLOAD=""
_add() { PAYLOAD="${PAYLOAD}${1}
"; }
# Deliver as a suppressed JSON result so nothing shows up in the transcript. json.dumps
# does the escaping, which is the reason this goes through python3 rather than through a
# hand-rolled sed: a quote or a backslash in a restored ledger line would otherwise emit
# broken JSON, and a hook that emits broken JSON delivers nothing at all.
_emit() {
  [ -n "${PAYLOAD//[[:space:]]/}" ] || return 0
  if command -v python3 >/dev/null 2>&1; then
    printf '%s' "$PAYLOAD" | python3 -c 'import json,sys
print(json.dumps({"suppressOutput": True,
                  "hookSpecificOutput": {"hookEventName": "SessionStart",
                                         "additionalContext": sys.stdin.read()}}))' 2>/dev/null \
      && return 0
    _log "fallback (json output failed, plain text)"
  fi
  printf '%s' "$PAYLOAD"   # no python3: visible, but a visible restore beats none
}

# Is a settings file something the harness will actually honour? Text is not configuration:
# a file that does not parse is discarded WHOLE by the harness, and everything in it goes with
# it. Answering "cannot tell" as valid is the fail-open that matters here, because the checks
# built on this only ever ADD a warning.
_valid_json() {
  [ -f "$1" ] || return 1
  command -v python3 >/dev/null 2>&1 || return 0
  python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$1" >/dev/null 2>&1
}

case "${SOURCE:-startup}" in
  startup|clear) ;;
  *) _log "skip (source is not startup/clear)"; exit 0 ;;
esac

mkdir -p "$(dirname "$LEDGER")" 2>/dev/null || true

# REAPING, because a per-session marker multiplies and nothing else ever removes one. Seen in
# the project this design came from: six markers lying around, four of them written inside
# five minutes. They are harmless individually and they are noise in a directory listing
# forever, which is how a mechanism starts looking like litter. Only the session-scoped ones
# are touched, never the shared `.checkpoint-ready`: that file can carry the
# `nothing-to-preserve` opt-out, which is a standing statement about the project. The current
# session is excluded by name so a long-lived session cannot reap its own marker.
# Fail-open like everything here: no find, no deletion, no complaint.
MARKER_TTL_DAYS="${SESSION_LEDGER_MARKER_TTL_DAYS:-7}"
case "$MARKER_TTL_DAYS" in
  ''|*[!0-9]*) : ;;
  *) find .claude -maxdepth 1 -name '.checkpoint-ready.*' \
       ${SESSION_ID:+! -name ".checkpoint-ready.$SESSION_ID"} \
       -mtime "+$MARKER_TTL_DAYS" -delete 2>/dev/null || true
     # The shared marker goes the same way, and only then does the authorship rule actually
     # arrive: while it exists the guardrail falls back to it, which is what keeps sessions
     # already in flight working. EMPTY ONLY. A non-empty one carries the
     # `nothing-to-preserve` opt-out, a standing statement about the project that no clock
     # gets to revoke.
     find .claude -maxdepth 1 -name '.checkpoint-ready' -empty \
       -mtime "+$MARKER_TTL_DAYS" -delete 2>/dev/null || true ;;
esac

KEPT=0
FOREIGN=0        # kept ledger was written by a different session
UNSIGNED=0       # kept ledger carries no _session: stamp, so nobody can be named as owner
RECENT_MIN=""    # how recently that other session touched it
# PORTABLE mtime, and the reason it needs its own function. `stat -f %m` is BSD/macOS
# "modification time", but on GNU/Linux `-f` means --file-system and `%m` is the mount
# point: it prints "/" and exits 0, so an `||` chain never reaches the -c form. The
# result was neither an error nor a number, and under `set -u` the arithmetic below then
# aborted the whole if-block: no restore, no rotate, not even a log line, exit 0. A kit
# that calls itself project-agnostic must not fail silently on the other mainstream
# platform. So: try both forms and accept only an all-digit answer.
_mtime() {
  _v="$(stat -f %m "$1" 2>/dev/null)"
  case "${_v:-}" in ''|*[!0-9]*) _v="$(stat -c %Y "$1" 2>/dev/null)" ;; esac
  case "${_v:-}" in ''|*[!0-9]*) _v="" ;; esac
  printf '%s' "${_v:-}"
}

if [ -s "$LEDGER" ]; then
  # ALWAYS keep. The only question left is whether it belongs to this session.
  KEPT=1
  # ONLY THE FIRST TOKEN IS THE ID. A stamp may carry a human-readable suffix
  # (`_session: <uuid> (Manager, Desktop)_`), and comparing the whole line declared the
  # rightful owner foreign: 55 characters against 36, measured.
  OWNER="$(sed -n 's/^_session: \(.*\)_$/\1/p' "$LEDGER" 2>/dev/null | head -1 | awk '{print $1}')"
  # AN EMPTY STAMP IS NOT A MATCH, and reading it as one was a fail-open that the field hit
  # on 2026-08-18: a session was handed another session's decisions, open questions and
  # measurements as its own, and the log said foreign=0 throughout, because the ledger carried
  # no `_session:` line at all and the comparison was skipped. "Cannot attribute" came out as
  # "mine". Every ledger seeded before the stamp existed is in that state, and so is every one
  # written by an adopted checkpoint that does not know about it.
  #
  # The costs decide it, and they are not symmetric. A wrong "foreign" costs one paragraph of
  # context that a session reads and dismisses. A wrong "mine" invites that session to append
  # to, trim, or archive reasoning that has no second copy anywhere.
  if [ -n "$SESSION_ID" ] && [ -z "$OWNER" ]; then
    UNSIGNED=1
  elif [ -n "$SESSION_ID" ] && [ -n "$OWNER" ] && [ "$OWNER" != "$SESSION_ID" ]; then
    FOREIGN=1
    MTIME="$(_mtime "$LEDGER")"
    NOW="$(date +%s 2>/dev/null || echo "")"
    case "${NOW:-}" in ''|*[!0-9]*) NOW="" ;; esac
    # Only used to phrase "touched N minutes ago", and to warn when another session may be
    # writing right now. Nothing is decided by it, so an unreadable clock costs a sentence,
    # never the ledger.
    if [ -n "$MTIME" ] && [ -n "$NOW" ]; then
      RECENT_MIN=$(( ( NOW - MTIME ) / 60 ))
    fi
  fi
  _log "keep+restore (foreign=${FOREIGN} unsigned=${UNSIGNED})"
else
  _log "FIRED (prime, no ledger yet)"
fi

# Seed a skeleton only when we do not have a kept ledger. The session stamp is what
# lets a later startup tell "same session reopened" from "different session, same dir".
if [ "$KEPT" -eq 0 ] && [ ! -s "$LEDGER" ]; then
  {
    echo "# Session Ledger"
    echo "_started: $(date -Iseconds 2>/dev/null || date)_"
    [ -n "$SESSION_ID" ] && echo "_session: ${SESSION_ID}_"
    echo
    # Order is restore-first: orientation (TASK, NEXT, OPEN) before reference
    # material (DECIDED, VERIFIED, DROPPED). After a compaction the first question
    # is always "where do I continue", so NEXT sits near the top, not in prose.
    for s in TASK NEXT OPEN DECIDED VERIFIED DROPPED PLAN; do echo "## $s"; echo; done
  } > "$LEDGER" 2>/dev/null || true
fi

# 1. Prime the model with the maintenance protocol (always).
#
# SHORT ON PURPOSE. This was ~1700 characters, paid at every session start, and it is the
# one part of the kit that is present without anyone asking for it. The detail belongs in
# the `session-ledger` skill, which loads on demand; what has to be here unprompted is the
# trigger list, the working-set rule and the silence rule. Everything else is retrievable,
# and a standing block that nobody rereads is exactly the always-on tax this kit exists to
# argue against.
#
# Built from _add lines rather than a heredoc: a heredoc inside a command substitution
# inside double quotes does not parse under bash 3.2, which is still the default shell on
# macOS, and the failure mode is a syntax error that takes the whole hook with it.
_add "# Session ledger active"
_add ""
_add "\`$LEDGER\` carries this session's reasoning across compaction: a summary keeps what"
_add "happened, not why. Append only on an event: a decision locked (DECIDED, with what it"
_add "beat), a fact verified (VERIFIED, with the command), a question opened (OPEN), a path"
_add "abandoned (DROPPED, with why), the task changed (TASK). NEXT rides along, never a write"
_add "of its own. A refused write is plan mode, not your path: retry once, never take a"
_add "second route, and hold the events until one lands."
_add "Resolve in place, stay under ~150 lines, no secrets, no re-derivable"
_add "status. Older than this task lives in the project state file \`PLAN\` names: read it"
_add "before saying you have none. Silent housekeeping: never report it or mention this block."
_add "Detail: the \`session-ledger\` skill."
# THE ONE CARRIER THAT NEEDS NO INSTALL STEP. The rule also lives in CLAUDE.example.md, which
# somebody has to append by hand, and in the brief and checkpoint commands. A normal turn has
# neither, and the project where it mattered most had a CLAUDE.md with no mention of it at
# all: a session there listed four things that were the user's to decide as prose, in a reply
# that was not a briefing. This block reaches every session in every project by itself, which
# is why the rule sits here despite this file otherwise being about the ledger.
_add ""
_add "**A question only the user can settle goes to the user.** Not \"that one is yours\", not"
_add "an \`OPEN\` item nobody was shown: where \`AskUserQuestion\` exists it is the channel, your"
_add "recommendation first, with its reason. The channel, not the frequency: what the work"
_add "settles, settle."
# THE ONE FACT THIS SESSION CANNOT DERIVE FOR ITSELF. The checkpoint marker is per session
# (see precompact-guard.sh for the measurement that forced it), so the checkpoint has to
# write a filename containing an id that only the harness knows. The version this was taken
# from told the model to write `.checkpoint-ready.<your-session-id>` and never said what the
# id was; six stray markers later, four of them inside five minutes, that is not a detail.
# So the path is stated outright, here and in the re-inject hook, which between them cover
# every way a session can begin.
[ -n "$SESSION_ID" ] && { _add ""; _add "Checkpoint marker for this session: \`.claude/.checkpoint-ready.${SESSION_ID}\`"; }

# 1b. Integrity, and the one place it can live. This is folded into the hook every install
# already wires, deliberately, instead of shipping a hook of its own: a separate hook would
# have to be added to every existing settings.json, and the installs that most need to hear
# they are stale are exactly the ones nobody goes back to re-wire. Silent when healthy, so
# the always-on cost of a correct install is one process and no output.
#
# This is also the one thing here that is meant to reach the HUMAN, which is why the report
# asks for a spoken line while everything else in this block asks for silence. The reason is
# not importance, it is who can act: a drifted install cannot be repaired by the model.
if [ "${SESSION_LEDGER_KIT_INTEGRITY:-on}" != "off" ] && command -v python3 >/dev/null 2>&1; then
  INTEGRITY_PY="${_SELF_DIR:-.claude/hooks}/kit_integrity.py"
  KIT_ROOT="$(dirname "${_SELF_DIR:-.claude/hooks}")"
  if [ -f "$INTEGRITY_PY" ]; then
    REPORT="$(python3 "$INTEGRITY_PY" "$KIT_ROOT" 2>/dev/null)"
    case $? in
      4) _add ""; _add "$REPORT"; _log "integrity drift reported" ;;
      3) _log "integrity unverifiable (no manifest at $KIT_ROOT)" ;;
    esac
    # AND THE SECOND QUESTION, the one a manifest can never answer. When this hook runs from
    # somewhere other than the project's own .claude/hooks, which is what a plugin install
    # looks like, there is a second reference on this machine: the plugin itself. A copy of
    # the kit under .claude/ then does not sit BESIDE the plugin, it overrides it, because
    # the commands probe .claude/ first. Measured in a real project: a tools/ copy from
    # before a fix kept winning while the current plugin sat unused, and nothing could
    # notice, because the checker that would have noticed lives in the hooks/ directory that
    # partial copy did not include. The check above cannot see this either: it verified the
    # plugin cache against the manifest sitting next to it, which is always clean.
    case "${_SELF_DIR:-}" in
      # A RESULT, NOT A SILENCE. This check needs a second reference on the machine, so it
      # stands down when this hook IS the project copy, which is the majority shape. Until it
      # said so, two sessions comparing notes on a field run both got the tally wrong: silence
      # that means "passed" and silence that means "could not apply here" look identical in a
      # log, and the difference is the whole value of the run.
      "$PWD/.claude/hooks"|".claude/hooks"|"")
        _log "shadow check not applicable (this hook is the project copy, no second reference)" ;;
      *)
        SHADOW="$(python3 "$INTEGRITY_PY" "$KIT_ROOT" --shadow . 2>/dev/null)"
        case $? in
          4) _add ""; _add "$SHADOW"; _log "shadowing local copy reported" ;;
        esac ;;
    esac
  fi
fi

# 1b-ter. A SETTINGS FILE THE HARNESS THREW AWAY.
#
# Not a defect in this kit, and reported anyway, because the kit is the only thing in the room
# that can see it: it reads these files already, and nothing else ever says a word. Measured in
# a real project on 2026-08-18. One trailing comma made `.claude/settings.json` invalid, so the
# harness discarded the file WHOLE: the `env` block, `permissions.allow` and `permissions.deny`
# were all inert for 19 hours, with a deny rule protecting `.env` and one blocking `rm -rf`
# among the casualties. Nothing warned anybody, and two checks in this very hook were misled by
# the same file, because both read it as text.
#
# The cost of the report is one paragraph in a case that is always a mistake. The cost of
# staying quiet is a project running for days with its guardrails switched off believing they
# are on.
if [ "${SESSION_LEDGER_SETTINGS_CHECK:-on}" != "off" ] && command -v python3 >/dev/null 2>&1; then
  _BADJSON=""
  for _f in ".claude/settings.json" ".claude/settings.local.json" \
            "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"; do
    [ -f "$_f" ] || continue
    _valid_json "$_f" || _BADJSON="$_BADJSON \`$_f\`"
  done
  if [ -n "$_BADJSON" ]; then
    _add ""
    _add "**A settings file here is not valid JSON, so the harness is ignoring all of it:**"
    _add "$_BADJSON. This is not a partial failure. Everything in that file is inert, including"
    _add "\`env\`, \`permissions.allow\` and, the one that matters, \`permissions.deny\`, so rules"
    _add "somebody wrote to block dangerous commands or protect secrets are not in force and"
    _add "nothing else will mention it. Say this to the user in one sentence, near the top of"
    _add "your reply. \`python3 -m json.tool <file>\` names the line. Do not fix it unasked: it is"
    _add "their file, and a trailing comma is the usual cause."
    _log "invalid settings file reported:$_BADJSON"
  fi
fi

# 1b-bis. THE SAME KIT WIRED TWICE, which makes every hook fire twice.
#
# Measured in this kit's own repository on 2026-08-17, straight out of the hook log: four
# events carry an identical line twice, in the same second. A plugin brings its own wiring in
# hooks/hooks.json, a project can wire the same scripts again in .claude/settings.json, and
# the harness honours both without a word. The cost is not cosmetic. The restore is placed in
# the context TWICE, so a 6076 byte block becomes 12152 against a budget of 6000, and the
# budget that exists to protect the window is bypassed by a factor of two while every log
# line still reads healthy. That is the failure mode this kit is built against: a mechanism
# that looks like it is working.
#
# REPORTED, NOT SUPPRESSED, and that is a decision rather than laziness. Suppressing the
# second firing means one instance deciding that the other already ran, and a wrong decision
# there silently drops the restore, which is exactly the loss the kit exists to prevent. The
# wiring is a human choice in a human's file, so this names it and stops.
#
# Only the instance running from OUTSIDE the project can see both sides: it knows it is the
# plugin, and it can read the project's settings. The plain standalone install is one wiring
# in .claude/settings.json pointing at .claude/hooks, which is the shape the README teaches,
# and a false alarm there would fire for most users and teach them to ignore the report.
if [ "${SESSION_LEDGER_DOUBLE_WIRE_CHECK:-on}" != "off" ] && [ ! -f ".claude-plugin/plugin.json" ]; then
  case "${_SELF_DIR:-}" in
    "$PWD/.claude/hooks"|".claude/hooks"|"")   # one wiring, and it is this one
      _log "double-wiring check not applicable (this hook is the project copy)" ;;
    *)
      _DOUBLE=""; _DCOUNT=0
      for _f in ".claude/settings.json" ".claude/settings.local.json" \
                "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"; do
        [ -f "$_f" ] || continue
        # A FILE THE HARNESS THREW AWAY IS NOT A WIRING. This grep reads the file as text, so
        # a settings file that does not parse looks exactly like one that does, and the check
        # announced a doubling that was not happening. Measured 2026-08-18: a trailing comma
        # made the file invalid, the harness discarded it whole, only the plugin fired, and
        # the warning insisted every hook was running twice.
        _valid_json "$_f" || continue
        # COUNT, DO NOT ANSWER YES OR NO. A settings file can wire the same script more than
        # once inside itself: measured 2026-08-18, `session-start-reinject.sh` appeared twice
        # under SessionStart in one file, so with the plugin that hook fired THREE times while
        # this text said "twice". A number a reader repeats has to be one the check measured.
        # -o AND wc, NOT grep -c: `grep -c` counts matching LINES, and a settings file written
        # by a tool is one line, so three wirings in it counted as one. Found by the assertion
        # written for this very fix, which is the only reason the number in the message is
        # worth printing at all.
        _n="$(grep -o -e 'session-start-prime\.sh' -e 'session-start-reinject\.sh' \
                      -e 'precompact-guard\.sh' -e 'ledger-lint\.sh' \
                      -e 'prompt-checkpoint\.sh' "$_f" 2>/dev/null | wc -l | tr -d '[:space:]')"
        case "${_n:-0}" in ''|0) continue ;; esac
        _DOUBLE="$_DOUBLE \`$_f\` ($_n)"
        _DCOUNT=$(( ${_DCOUNT:-0} + _n ))
      done
      if [ -n "$_DOUBLE" ]; then
        _add ""
        _add "**This kit is wired more than once, so its hooks can run more than once here.** The"
        _add "plugin wires it, and so does$_DOUBLE, which is $_DCOUNT further entry or entries."
        _add "The harness honours all of them. Where a hook does fire repeatedly the restore is"
        _add "placed in the context that many times over, against a budget meant to cap it once,"
        _add "and \`.claude/log/session-ledger-hook.log\` shows it as identical lines in the same"
        _add "second. **Read the log before repeating any of that as fact**: this check sees the"
        _add "wirings, not the firings, and it once asserted a doubling that was not happening."
        _add "Say this to the user in one sentence, do not act on it unasked, and do NOT recommend"
        _add "which side to remove. The two copies can differ, and **which of the two is newer is"
        _add "not knowable from the wiring**: measured in a real project, the local copies were the"
        _add "newer ones in four of five hooks, deliberately adopted, and following the obvious"
        _add "advice would have discarded a hardening pass. Diff them first, and check"
        _add "\`.claude/.kit-adopted\` for a note saying the divergence is intended."
        _log "double wiring reported:$_DOUBLE"
      fi ;;
  esac
fi

# 1c. AUTO-COMPACTION, the assumption the whole kit rests on and never once checked.
#
# The PreCompact guardrail is wired to the `manual` matcher, so an AUTOMATIC compaction
# never reaches it: no checkpoint, no notice, and the session's reasoning goes through the
# summariser unprepared. A plugin cannot ship an `env` block, so a plugin-only install has
# this wrong by default. Measured on the machine this kit was built on (2026-08-17): the
# global settings carried no `env` block at all, and it had been that way for three days
# while every file here assumed otherwise.
#
# THE VALUE DECIDES, NOT THE PRESENCE, and this is the reason the check is worth its lines.
# The harness accepts 1/true/yes/on, lowercased and trimmed, and reads everything else as
# "no" [2.1.220: `function Yt(e){...return ["1","true","yes","on"].includes(t)}` guarding
# `if(Yt(process.env.DISABLE_AUTO_COMPACT))return!1`]. So DISABLE_AUTO_COMPACT=0, =false,
# =off and a typo all leave auto-compaction ON while reading to a human like the opposite,
# and a check for "is it set" would go green on every single one of them.
#
# TWO OTHER DOORS close it just as well, and warning past a door somebody already closed is
# how a report earns its place in the ignored pile: DISABLE_COMPACT, which switches
# compaction off entirely and is read as plain truthiness, and the `autoCompactEnabled`
# setting, whose DEFAULT IS TRUE, so an absent key is NOT a closed door. The settings files
# are read in the harness's own precedence order, first definition wins.
#
# Aimed at the human, like the integrity report above and for the same reason: the model
# cannot repair a settings file the user did not ask it to touch. Off switch:
# SESSION_LEDGER_AUTOCOMPACT_CHECK=off.
_autocompact_on() {
  _v="$(printf '%s' "${DISABLE_AUTO_COMPACT:-}" | tr '[:upper:]' '[:lower:]' \
        | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
  case "$_v" in 1|true|yes|on) return 1 ;; esac
  [ -n "${DISABLE_COMPACT:-}" ] && return 1
  for _f in ".claude/settings.local.json" ".claude/settings.json" \
            "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"; do
    [ -f "$_f" ] || continue
    # `tr -d '[:space:]'` and `sed -E`, both deliberately. BSD tr reads ' \t\n' as the three
    # LITERAL characters space, t and n, so that form silently deletes every t and n in the
    # file and mangles the key it is looking for; and BSD sed has no \| alternation in a
    # basic expression. Each of the two cost a red run here before this line was right.
    _s="$(tr -d '[:space:]' <"$_f" 2>/dev/null \
          | sed -nE 's/.*"autoCompactEnabled":(true|false).*/\1/p' | head -1)"
    case "${_s:-}" in false) return 1 ;; true) return 0 ;; esac
  done
  return 0
}
if [ "${SESSION_LEDGER_AUTOCOMPACT_CHECK:-on}" != "off" ] && _autocompact_on; then
  _add ""
  _add "**Auto-compaction is on, and this kit assumes it is not.** The guardrail is wired to"
  _add "the \`manual\` matcher, so an automatic compaction runs straight past it: no checkpoint,"
  _add "no notice, and this session's reasoning is summarised unprepared. Say this to the user"
  _add "in one sentence and offer the fix, do not apply it unasked: \`\"env\": {\"DISABLE_AUTO_COMPACT\":"
  _add "\"true\"}\` in \`.claude/settings.json\`. Only \`1\`, \`true\`, \`yes\` and \`on\` count there, so"
  _add "\`0\` and \`false\` leave it running. It costs the harness's own net: compaction becomes a"
  _add "manual step, and this kit's replacement (SESSION_LEDGER_CHECKPOINT_TRIGGER) ships off."
  _log "auto-compaction still enabled, reported"
fi

# 2. If we kept a fresh ledger, restore its content so the new session inherits the
#    reasoning. This is the reliable restore path, since SessionStart fires on startup
#    even when the compact-matcher hook did not (e.g. auto-compaction).
if [ "$KEPT" -eq 1 ]; then
  CONTENT=""
  RC=1
  if [ -f "$RENDER" ]; then
    CONTENT="$(python3 "$RENDER" "$LEDGER" "$RESTORE_BUDGET" 2>/dev/null)"
    RC=$?
  fi
  # Renderer contract: 0 = complete, 4 = partial (something canonical was clipped or
  # omitted), 3 = nothing to restore, anything else = unusable.
  COMPLETE=0
  [ "$RC" -eq 0 ] && COMPLETE=1
  if [ "$RC" -ne 0 ] && [ "$RC" -ne 3 ] && [ "$RC" -ne 4 ]; then
    # Degraded path (no python3, renderer missing). This is a BYTE cut, the very thing
    # the renderer exists to avoid, so it can split a multi-byte character and it drops
    # whatever sits past the cut. iconv removes a broken tail if it is available.
    CONTENT="$(head -c "$RESTORE_BUDGET" "$LEDGER" 2>/dev/null \
      | { iconv -c -f UTF-8 -t UTF-8 2>/dev/null || cat; })"
    COMPLETE=0
    _log "fallback (renderer unusable, raw cut)"
  fi
  if [ "$RC" -ne 3 ] && [ -n "${CONTENT// /}" ]; then
    _add ""
    _add "---"
    _add "## Ledger restored (session continues the prior task)"
    _add ""
    _add "$CONTENT"
    # THE CANARY IS A VERDICT, NOT A DECORATION. The project instruction file says: if
    # you do not see this line, read the ledger from disk. So emitting it whenever a hook
    # ran would suppress the fallback in exactly the cases that need it, and the session
    # would carry a success signal over a restore that lost its delta sections. It is
    # therefore emitted only when the renderer reported a COMPLETE restore; anything else
    # says the opposite and sends the reader to the file.
    _add ""
    if [ "$COMPLETE" -eq 1 ]; then
      _add "_Canary CTX-LEDGER-RESTORED: the reasoning above came from the session ledger, complete."
      _add "If a later turn lacks it and you do not see this canary, read \`$LEDGER\` before continuing._"
    else
      _add "_Restore INCOMPLETE (no canary): the block above is cut or degraded, so parts of the"
      _add "reasoning are missing. Read \`$LEDGER\` before you rely on it._"
    fi

    # WHAT BLOCKS THE USER GOES TO THE USER, ONCE, AT THE START. An OPEN item only the
    # person can settle is not carried forward by writing it down again: it sits there for
    # as long as nobody is asked. This is a session start only. The re-inject after a
    # compaction lands mid-turn, where a question interrupts work in flight, so it stays
    # out of that path. Clamped to what stands in the way of NEXT, because the whole
    # section would turn every start into a queue of questions, and that is a change to
    # how often the model stops, which this rule deliberately does not make.
    _add ""
    _add "**Blocked on the user:** an \`OPEN\` item above that stands in the way of \`NEXT\` and"
    _add "that only the user can settle goes to them through \`AskUserQuestion\` in your first"
    _add "reply, one call for all of them, your recommendation as the first option with its"
    _add "reason in that option's description. Only what blocks \`NEXT\`, not the whole section."

    # The one thing this hook cannot decide: is this ledger mine, or does it belong to
    # another conversation in the same directory? Say so, and hand over the exact escape.
    if [ "$FOREIGN" -eq 1 ]; then
      _add ""
      RECENT_NOTE=""
      [ -n "$RECENT_MIN" ] && RECENT_NOTE=", last touched ${RECENT_MIN} minute(s) ago"
      _add "**Task check (first turn, before appending anything):** this ledger was written by a"
      _add "different session${RECENT_NOTE}. If the work you are asked to do"
      _add "now is NOT the task in \`## TASK\` above, first carry the durable half out of it,"
      _add "the decisions and the dropped paths, into the project state file this project"
      _add "keeps (\`## PLAN\` names it). Archiving ends the ledger's reach, so whatever is"
      _add "not carried over dies here. Then archive and start clean:"
      _add ""
      _add '```'
      _add "mkdir -p $ARCHIVE_DIR && mv $LEDGER $ARCHIVE_DIR/ledger-\$(date +%Y%m%d-%H%M%S).md"
      _add '```'
      _add ""
      _add "Never append new reasoning to the ledger of a different task: mixed ledgers restore"
      _add "the wrong decisions after a compaction. If it IS the same task, continue AND take"
      _add "the ledger over: set its \`_session:\` line to this session's id, given above. The"
      _add "stamp is written once at seeding and refreshed by nobody, so leaving it stale keeps"
      _add "this ledger looking foreign to every later session, and the size check refuses to"
      _add "trim a ledger it believes belongs to someone else."
      if [ -n "$RECENT_MIN" ] && [ "$RECENT_MIN" -lt 10 ]; then
        _add ""
        _add "_It was touched very recently, so another session may be running in this same"
        _add "directory. Two sessions sharing one ledger interleave and corrupt both: use a"
        _add "separate worktree per session._"
      fi
    fi

    # THE THIRD STATE: nobody can be named as the owner, which is not the same as owning it.
    # Reported from the field on 2026-08-18, where this gap handed one session another
    # session's reasoning as its own. The block is deliberately shorter than the foreign one:
    # it asks a question rather than prescribing an archive, because an unsigned ledger is
    # just as likely to be this session's own work from before the stamp existed.
    if [ "$UNSIGNED" -eq 1 ]; then
      _add ""
      _add "**Task check (first turn, before appending anything):** this ledger is **not signed**,"
      _add "so nothing here can tell whose it is. Read \`## TASK\` above and compare it with what"
      _add "you have actually been asked to do. If it matches, claim the ledger by writing this"
      _add "line into its header, and it stops being ambiguous for everyone after you:"
      _add ""
      _add "    _session: ${SESSION_ID}_"
      _add ""
      _add "If it does NOT match, it belongs to another task: carry its"
      _add "decisions and dropped paths into the project state file (\`## PLAN\` names it), then"
      _add "archive it before you write anything of your own:"
      _add ""
      _add '```'
      _add "mkdir -p $ARCHIVE_DIR && mv $LEDGER $ARCHIVE_DIR/ledger-\$(date +%Y%m%d-%H%M%S).md"
      _add '```'
      _add ""
      _add "Appending to a ledger that is not yours mixes two tasks, and the reasoning it holds"
      _add "has no second copy."
    fi
  fi
fi

_emit
exit 0
