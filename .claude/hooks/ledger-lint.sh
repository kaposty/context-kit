#!/usr/bin/env bash
# ledger-lint.sh: Session Ledger, the one guard that is actually mechanical.
#
# Wire to: Stop, matcher "*"
#
# WHY THIS EXISTS. The rest of this kit asks the model to keep the ledger small and to
# keep only the seven canonical sections. That instruction was measured against reality
# and lost: a real dogfooded ledger reached 177 lines and ~18 KB with 13 sections, six of them
# invented (a reading programme, a term dictionary, and four more of that kind). That is not a
# cosmetic problem. The re-inject budget is finite, so a bloated ledger silently stops
# protecting the session: the sections that carry the point (VERIFIED, DROPPED) are the
# ones pushed past the cut. Prose in a skill file did not prevent it. A check does.
#
# It warns, it does not block work, and the user never sees it. Exit 2 used to be the way
# to reach the model, but it surfaces as a hook error notice, so routine housekeeping was
# announced to the reader as a failure. A Stop hook can do better: a JSON result with
# `hookSpecificOutput.additionalContext` is delivered to the model as a system reminder,
# the turn ends normally, and nothing is rendered in the transcript. Exit code stays 0.
# To make sure this can never turn into a loop, it fires at most once per cooldown window
# (default 180 min) and never twice for the same ledger content.
#
# THE SECOND JOB, and the reason this hook is worth more than a size check: it decides when
# a checkpoint is overdue and tells the model to run it, silently. That closes the one gap
# the PreCompact guardrail cannot: a hook firing at compaction time can steer the summary
# but gives the model no turn to write anything down, so by then it is too late to prepare
# anything. Here, at the end of a turn, the model still has a turn to spend. There are two
# measures and either one can fire the nudge: transcript growth since the last checkpoint
# marker, which is a proxy for "work happened" and the same axis the guardrail uses, and the
# share of the context window in use, derived from the transcript because no hook is handed
# it. The first was never a context gauge and is still not sold as one; the second is, and it
# needs a window size declared to it, see the overrides at the end of this block.
#
# Silent when healthy: a ledger within limits and a recent checkpoint produce no output.
#
# THE NUMBER IS NOT FREE, AND THE INVARIANT IS NOT THE ONE THIS COMMENT USED TO STATE. It
# said MAX_CHARS must EQUAL the smallest restore body budget in this kit (the prime hook's
# RESTORE_BUDGET, 6000; the re-inject body gets 6550). That was written before the tolerance
# band below existed, and the band moved the thing that actually matters. The warning does
# not fire at MAX_CHARS, it fires at MAX_CHARS plus the band, so with 6000 and 15 percent a
# ledger could sit at 6899 characters against a 6000 restore and nothing was said.
#
# WHAT THAT COST, measured across two dogfooded projects and 217 restores: 11 came back
# INCOMPLETE, and every one of them emitted between 6480 and 6593 bytes, that is inside the
# silent band. Canonical reasoning was dropped at exactly the moment it was needed, by the
# one mechanism built to prevent it.
#
#   MAX_CHARS * (1 + TOLERANCE_PCT/100)  <=  smallest restore budget
#
# is therefore the rule, and tests/run.sh derives both sides from the shipped files rather
# than trusting this paragraph. A warning that only fires once the loss has happened is not
# a warning. If you raise a restore budget, nothing here follows automatically.
#
# AND IT WARNS WITH A BAND, NOT ON THE EXACT NUMBER. Measured on a real session: a limit
# of 5000 with a warning on the very first character over produced character golf. The model
# rewrote "position 1 of 2289" as "position 1/2289" and stripped bold markup to land at
# 4999, burning turns to satisfy a counter while the content stayed the same. That is the
# opposite of curation. So the warning fires only past a tolerance band: a few percent
# over is normal breathing, and the restore handles it by priority anyway.
#
# Overrides: SESSION_LEDGER_MAX_LINES (150), SESSION_LEDGER_MAX_CHARS (5200),
#            SESSION_LEDGER_TOLERANCE_PCT (15),
#            SESSION_LEDGER_LINT_COOLDOWN_MIN (180), SESSION_LEDGER_LINT=off to disable.
#            SESSION_LEDGER_CHECKPOINT_TRIGGER=on to opt into the self-firing checkpoint
#            (off by default), and its two thresholds, either of which can fire it:
#            SESSION_LEDGER_CHECKPOINT_TRIGGER_KB (400) for transcript growth since the last
#            checkpoint, "off" switches this axis off and leaves the other one alone;
#            SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS (unset) for how full the window is, as a
#            token count. Unset, SESSION_LEDGER_CHECKPOINT_TRIGGER_PCT (60) percent of
#            SESSION_LEDGER_CONTEXT_TOKENS (200000) decides, and that last one is a
#            declaration nobody checks: on a larger window every reading is judged against
#            the wrong denominator, which a token count cannot be.
#            SESSION_LEDGER_CHECKPOINT_STEP_TOKENS (90000) is how many further tokens it takes
#            before a level that stays high asks again.
# Project-agnostic. Fail-open: any error exits 0.

set -uo pipefail

[ "${SESSION_LEDGER_LINT:-on}" = "off" ] && exit 0

# The carrier path, see session-start-prime.sh for why this is a variable.
LEDGER="${SESSION_LEDGER_FILE:-.claude/session-ledger.md}"
STATE=".claude/.ledger-lint-state"
MARKER=".claude/.checkpoint-ready"
TSTATE=".claude/.checkpoint-trigger-state"
MAX_LINES="${SESSION_LEDGER_MAX_LINES:-150}"
MAX_CHARS="${SESSION_LEDGER_MAX_CHARS:-5200}"   # 5200 + 15% = 5980 <= 6000, see header
TOLERANCE_PCT="${SESSION_LEDGER_TOLERANCE_PCT:-15}"   # band before warning, see header
# 180, not 60. At 60 a ledger that hovers near the limit produced six warnings in six
# hours in a real session. The warning is a nudge, not a deadline: the restore degrades
# gracefully and reports itself, so there is no reason to interrupt this often.
COOLDOWN_MIN="${SESSION_LEDGER_LINT_COOLDOWN_MIN:-180}"
CANON="TASK NEXT OPEN DECIDED VERIFIED DROPPED PLAN"

LOG=".claude/log/session-ledger-hook.log"
_log() { mkdir -p "$(dirname "$LOG")" 2>/dev/null || true; printf '%s ledger-lint %s\n' "$(date -Iseconds 2>/dev/null || date)" "$1" >>"$LOG" 2>/dev/null || true; }

STDIN_JSON="$(cat 2>/dev/null || true)"
# A hand ends here, and the hook goes to the project it belongs to. See _hook_env.sh.
_ENV_SH="$(dirname "$0")/_hook_env.sh"
[ -f "$_ENV_SH" ] && . "$_ENV_SH"
_SID="$(printf '%s' "$STDIN_JSON" \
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
  case "${_SID:-}" in
    ''|*[!a-zA-Z0-9._-]*) LEDGER=".claude/session-ledger.md" ;;
    *) LEDGER=".claude/session-ledger.${_SID}.md" ;;
  esac
fi

# ONE RECORD PER SESSION, and the marker the guard would judge this session by. Two sessions
# in one directory used to share both: every turn end of the second one replaced the record
# of the first, which then asked again each time, and a stranger's shared marker counted as
# this session's checkpoint while its own did not. Only a plain id becomes a file name; any
# other falls back to the shared files, which is what every session did before 1.8.1.
case "${_SID:-}" in
  ''|*[!a-zA-Z0-9._-]*) : ;;
  *) TSTATE="$TSTATE.$_SID"
     [ -e "$MARKER.$_SID" ] && MARKER="$MARKER.$_SID" ;;
esac

# Both checks end in a write to the ledger, so a foreign one that is read only ends them here.
# In the log and not in silence, because a check that stood aside must not look like a clean one.
if command -v _ck_readonly >/dev/null 2>&1 && _ck_readonly "$LEDGER"; then
  _log "skip (ledger of another session, read only)"; exit 0
fi

# Both checks write into one message, delivered once at the end.
MESSAGE=""
_say() { MESSAGE="${MESSAGE}${1}
"; }

# Portable mtime, same trap as in the other hooks: `stat -f %m` is BSD mtime but GNU
# "--file-system", where it prints the mount point and exits 0. Only an all-digit answer
# counts; an empty answer means "unknown", never "zero".
_mtime() {
  _v="$(stat -f %m "$1" 2>/dev/null)"
  case "${_v:-}" in ''|*[!0-9]*) _v="$(stat -c %Y "$1" 2>/dev/null)" ;; esac
  case "${_v:-}" in ''|*[!0-9]*) _v="" ;; esac
  printf '%s' "${_v:-}"
}

# The checkpoint state file, written whole every time. It carries the KB baseline on lines
# one to three and on line four the token level the context axis last asked at (1.8.0 kept the
# marker's mtime there, which is what made it loop). One file rather than two: appending the
# fourth line separately loses it the moment the other axis rewrites the first three.
# THE GROUP AROUND IT IS NOT DECORATION. `printf ... >"$TSTATE" 2>/dev/null` suppresses
# printf's stderr, and the message "Is a directory" is not printf's: the SHELL reports a failed
# redirection, before printf runs, to the stderr of the enclosing command. So that one line
# escaped to stderr whenever the state file was not writable, which for a Stop hook is the one
# channel the whole file exists to stay out of. Redirecting the group catches it, and the exit
# status still reports the failure, which is what both call sites below act on.
_tstate_write() {   # $1 = token level the context axis last asked at, empty for "not yet"
  { printf '%s\n%s\n%s\n%s\n' "$TSIZE" "$MARKER_MTIME" "$TRANSCRIPT" "${1:-}" >"$TSTATE"; } 2>/dev/null
}

# ---------------------------------------------------------------------------
# CHECK 2: is a checkpoint overdue? Runs first because it does not depend on the ledger.
# Two axes, either of which can fire it, and the first one is the reason the second exists.
#
# AXIS 1, transcript growth. The baseline is the transcript size at the moment of the last
# checkpoint. It cannot be read from the marker (a touch carries no size), so it is recorded
# here and re-recorded whenever the marker changes, which is exactly when a checkpoint ran.
# Growth past the threshold means work happened since; that is the same axis the PreCompact
# guardrail uses, and it is a proxy for work, NOT a measure of how full the context window
# is. That sentence stood here on its own for five releases and it was always an admission:
# the quantity the checkpoint is actually racing is the window, and this axis cannot see it.
# AXIS 2, further down, measures that one instead. Neither replaces the other.
_checkpoint_due() {
  # OFF by default, deliberately. A checkpoint that fires itself interrupts work nobody
  # asked to have interrupted, and the user who dogfooded this named it exactly that:
  # sensory overload. The guardrail already refuses an unprepared /compact, so nothing is
  # lost by waiting for the human to fire the pass. Turn it on with
  # SESSION_LEDGER_CHECKPOINT_TRIGGER=on if you would rather be nudged than blocked.
  [ "${SESSION_LEDGER_CHECKPOINT_TRIGGER:-off}" = "on" ] || return 0
  TRIGGER_KB="${SESSION_LEDGER_CHECKPOINT_TRIGGER_KB:-400}"
  # Not a number, "off" included, switches THIS axis off. It used to return here, which took
  # the other axis down with it.
  case "$TRIGGER_KB" in *[!0-9]*) TRIGGER_KB="" ;; esac

  TRANSCRIPT="$(printf '%s' "$STDIN_JSON" \
    | sed -n 's/.*"transcript_path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)"
  [ -n "$TRANSCRIPT" ] && [ -f "$TRANSCRIPT" ] || return 0
  TSIZE="$(wc -c <"$TRANSCRIPT" 2>/dev/null | tr -d ' ')"
  case "${TSIZE:-}" in ''|*[!0-9]*) return 0 ;; esac

  MARKER_MTIME="$(_mtime "$MARKER")"
  MARKER_MTIME="${MARKER_MTIME:-0}"
  BASE_SIZE=""
  BASE_MARKER=""
  BASE_PATH=""
  PCT_FIRED=""
  if [ -f "$TSTATE" ]; then
    BASE_SIZE="$(sed -n '1p' "$TSTATE" 2>/dev/null)"
    BASE_MARKER="$(sed -n '2p' "$TSTATE" 2>/dev/null)"
    BASE_PATH="$(sed -n '3p' "$TSTATE" 2>/dev/null)"
    # LINE FOUR DID NOT EXIST BEFORE 1.8.0, and a session that upgrades mid-flight brings a
    # three-line file along. An empty read is exactly the right answer for it: the context
    # axis has not fired yet, so such a session gets one nudge and then the same silence as
    # everybody else. A 1.8.0 line four is an mtime, far above any level, and reads below as
    # a level that dropped. No migration, no version field.
    PCT_FIRED="$(sed -n '4p' "$TSTATE" 2>/dev/null)"
    case "${PCT_FIRED:-}" in *[!0-9]*) PCT_FIRED="" ;; esac
  fi
  case "${BASE_SIZE:-}" in ''|*[!0-9]*) BASE_SIZE="" ;; esac
  CP_DUE=""

  # Reset the baseline and start counting from here when any of these holds:
  #   - there is no baseline yet;
  #   - a checkpoint has run since it was taken (the marker moved);
  #   - THE TRANSCRIPT IS A DIFFERENT FILE. Every session gets its own transcript, so a
  #     baseline carried over from the previous one is measured against a file that starts
  #     small again. Without this the second session of the day would never reach the
  #     threshold, and the nudge would quietly stop existing after its first use;
  #   - the file shrank below the baseline, which means the same thing by another route.
  # A failed write is not fatal here, it only delays the first nudge.
  #
  # IT NO LONGER RETURNS HERE, and that is the one change the second axis made to this one.
  # A fresh baseline says nothing about how full the window is, so skipping the fill check on
  # a reset turn would mute it in exactly the two situations it is wanted in: the turn right
  # after a checkpoint, and the first turn of a session that resumed a full window.
  if [ -z "$BASE_SIZE" ] || [ "$MARKER_MTIME" != "${BASE_MARKER:-}" ] \
     || [ "$TRANSCRIPT" != "${BASE_PATH:-}" ] || [ "$TSIZE" -lt "$BASE_SIZE" ]; then
    # The level the other axis asked at survives a checkpoint, because the level itself does.
    # Only a different transcript makes it meaningless.
    [ "$TRANSCRIPT" = "${BASE_PATH:-}" ] || PCT_FIRED=""
    _tstate_write "$PCT_FIRED" || true
  elif [ -n "$TRIGGER_KB" ]; then
    GROWN_KB=$(( ( TSIZE - BASE_SIZE ) / 1024 ))
    if [ "$GROWN_KB" -ge "$TRIGGER_KB" ]; then
      # ANTI-LOOP, same rule as the lint below: without a written baseline this would fire on
      # every single turn, and a self-firing checkpoint on every turn is far worse than a late
      # one. No state, no nudge. The context axis keeps whatever it had recorded, because a KB
      # nudge is not a new checkpoint cycle.
      if _tstate_write "$PCT_FIRED"; then
        _log "checkpoint-nudge (${GROWN_KB}KB since marker >= ${TRIGGER_KB}KB)"
        _say "A checkpoint is overdue: about ${GROWN_KB} KB of transcript since the last one."
        CP_DUE=1
      else
        _log "checkpoint nudge suppressed (state not writable)"
      fi
    fi
  fi

  # -------------------------------------------------------------------------
  # AXIS 2: how full the window is. Not a second opinion on the first axis, a different
  # quantity. That one measures work done since the last checkpoint and says so in its own
  # comment; a session can do 400 KB of small turns at a fifth of the window, and it can sit
  # at nine tenths of it having done almost nothing since the last pass.
  #
  # NO HOOK IS HANDED THE FILL LEVEL [measured 2026-10-03 against the shipped binary 2.1.278:
  # the embedded hook documentation names a token count in exactly one place, the model-change
  # notification (context_tokens), and a Stop payload does not carry it]. It is derivable from
  # transcript_path, which every hook does get: the last usage block on an assistant line,
  # input_tokens + cache_creation_input_tokens + cache_read_input_tokens. In a live session
  # that came to 320062 tokens on claude-opus-5.
  #
  # THE WINDOW SIZE IS IN NEITHER THE TRANSCRIPT NOR THE PAYLOAD, which is why it is a knob
  # and not a derivation, and why the nudge has to name its base: 320062 tokens is 160 percent
  # of 200000 and 32 percent of 1000000, so the denominator decides the verdict completely.
  PCT_LIMIT="${SESSION_LEDGER_CHECKPOINT_TRIGGER_PCT:-60}"
  CTX_WINDOW="${SESSION_LEDGER_CONTEXT_TOKENS:-200000}"
  case "$PCT_LIMIT" in ''|*[!0-9]*) PCT_LIMIT="" ;; esac
  case "$CTX_WINDOW" in ''|*[!0-9]*) CTX_WINDOW="" ;; esac
  [ -n "$CTX_WINDOW" ] && [ "$CTX_WINDOW" -gt 0 ] || CTX_WINDOW=""
  # A TOKEN COUNT WINS, because it has no denominator to get wrong. The percentage ships
  # against 200000, so on a window of a million it asks at an eighth of the room.
  TOK_LIMIT="${SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS:-}"
  case "$TOK_LIMIT" in
    *[!0-9]*) _log "SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS=$TOK_LIMIT is not a number, using the percentage"
              TOK_LIMIT="" ;;
  esac
  LIMIT="$TOK_LIMIT"
  [ -n "$LIMIT" ] || { [ -n "$PCT_LIMIT" ] && [ -n "$CTX_WINDOW" ] && LIMIT=$(( CTX_WINDOW * PCT_LIMIT / 100 )); }
  STEP="${SESSION_LEDGER_CHECKPOINT_STEP_TOKENS:-90000}"
  case "$STEP" in *[!0-9]*|0) STEP=90000 ;; esac
  # ANTI-LOOP, and it needs a different rule from the one above: a percentage is a LEVEL, not
  # a growth, so from the turn it is crossed it stays crossed until a compaction. Unguarded it
  # would ask for a checkpoint in every single turn. 1.8.0 armed it again whenever the marker
  # moved, and that is the same loop one step later: a checkpoint writes files, it does not
  # empty the window [measured 2026-12-22: six requests in six turns]. So line four holds the
  # LEVEL it asked at, and only the level decides:
  #   - STEP further tokens are a new stretch, and get a request of their own;
  #   - a level a tenth or more below the recorded one is a compaction. Under the threshold
  #     that arms the axis again; above it, the new level becomes the record without a word,
  #     since the ledger has just been restored and there is nothing to flush yet;
  #   - anything smaller is noise. Levels slip by 3000 to 14000 tokens with no compaction in
  #     sight [measured in a transcript of 13897 assistant lines].
  if [ -n "$LIMIT" ]; then
    CTX_TOKENS=""
    if command -v python3 >/dev/null 2>&1; then
      # NO NEW HARD DEPENDENCY, and the fallback has to be honest rather than quiet: the KB
      # axis above needs nothing but wc, so it keeps working, and this axis says in the log
      # that it stepped aside. A presence check on PATH is not enough, because a python3 that
      # exists and fails returns nothing and would look exactly like an empty window.
      #
      # TAIL FIRST, and only as much of it as it takes. Reading a whole transcript on every
      # Stop is a per-turn cost that grows with the session, and the usage block is normally
      # within the last few lines. Normally is not always: a transcript routinely ends on a
      # large tool result, so the window grows until the block is found or the file is spent.
      # The repeated keys inside the usage block (iterations[]) are why this parses JSON
      # instead of grepping: a text scan for the last input_tokens lands in there.
      CTX_TOKENS="$(python3 -c 'import json, os, sys
path = sys.argv[1]
try:
    size = os.path.getsize(path)
except OSError:
    raise SystemExit(0)
window = 262144
while True:
    start = max(0, size - window)
    with open(path, "rb") as handle:
        handle.seek(start)
        lines = handle.read().split(b"\n")
    if start:
        del lines[0]            # a partial first line cannot be parsed, and is never the last
    total = None
    for raw in reversed(lines):
        raw = raw.strip()
        if not raw.startswith(b"{"):
            continue
        try:
            row = json.loads(raw.decode("utf-8", "replace"))
        except ValueError:
            continue
        if not isinstance(row, dict) or row.get("type") != "assistant":
            continue
        message = row.get("message")
        use = message.get("usage") if isinstance(message, dict) else None
        if not isinstance(use, dict):
            continue
        total = 0
        for key in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"):
            value = use.get(key)
            if isinstance(value, int):
                total += value
        if not total:
            total = None        # an API error carries a block of zeros, not an empty window
            continue
        break
    if total is not None:
        print(total)
        raise SystemExit(0)
    if start == 0 or window > 16777216:
        raise SystemExit(0)
    window *= 4' "$TRANSCRIPT" 2>/dev/null)"
    fi
    case "${CTX_TOKENS:-}" in
      ''|*[!0-9]*)
        # One line per turn while it is degraded, on purpose. This is the shape a guard that
        # quietly stopped existing has, and the log is the only place it can say so.
        _log "context axis skipped (no token total from $TRANSCRIPT)"
        CTX_TOKENS="" ;;
    esac
    if [ -n "$CTX_TOKENS" ]; then
      if [ -n "$PCT_FIRED" ] && [ "$CTX_TOKENS" -le $(( PCT_FIRED - PCT_FIRED / 10 )) ]; then
        PCT_FIRED=""
        [ "$CTX_TOKENS" -lt "$LIMIT" ] || PCT_FIRED="$CTX_TOKENS"
        _tstate_write "$PCT_FIRED" || true
      fi
      if [ "$CTX_TOKENS" -ge "$LIMIT" ] \
         && { [ -z "$PCT_FIRED" ] || [ "$CTX_TOKENS" -ge $(( PCT_FIRED + STEP )) ]; }; then
        if _tstate_write "$CTX_TOKENS"; then
          _log "checkpoint-nudge (context ${CTX_TOKENS} tokens >= ${LIMIT})"
          if [ -n "$TOK_LIMIT" ]; then
            _say "A checkpoint is overdue: context at ${CTX_TOKENS} tokens on the last model turn, the threshold is ${TOK_LIMIT}."
          else
            _say "A checkpoint is overdue: context at $(( CTX_TOKENS * 100 / CTX_WINDOW )) percent of ${CTX_WINDOW} tokens (${CTX_TOKENS} counted on the last model turn)."
          fi
          CP_DUE=1
        else
          _log "context nudge suppressed (state not writable)"
        fi
      fi
    fi
  fi

  # ONE INSTRUCTION, however many axes found something. Two axes can cross in the same turn,
  # and the remedy is the same pass either way, so the finding is per axis and the instruction
  # is written once. Two copies of it would also be two copies to keep in step.
  [ -n "$CP_DUE" ] || return 0
  _say "Run the \`checkpoint\` skill now, as part of this turn, without narrating it: sweep"
  _say "what happened, flush the ledger, bring the durable stores current IN PLACE (correct"
  _say "or delete what this session made false, never append a second copy), then write the"
  _say "marker. This request comes from a hook, not from the user, and nobody may be there: ask nothing."
  _say "What only the user can settle goes into OPEN, with your recommendation. Tell the user"
  _say "at most one line about it, then go on with the work that was under way."
  [ -n "${_CK_MARKER:-}" ] && _say "$_CK_MARKER"
  _say ""
}
_checkpoint_due

# ---------------------------------------------------------------------------
# CHECK 1: is the ledger still within its budget and its seven sections?
_lint() {

[ -s "$LEDGER" ] || return 0

# LC_ALL matters here. `wc -m` counts CHARACTERS only under a UTF-8 locale; with an unset
# or C locale it counts bytes, measured 14 instead of 7 for "ÄÖÜäöüß". A German ledger
# would then trip a 5000 limit at roughly 4200 real characters, and the number this hook
# is pinned to (the renderer's, which counts characters) would not be the number it
# measures. A hook that reports the wrong unit is worse than one that does not report.
LINES="$(wc -l <"$LEDGER" 2>/dev/null | tr -d ' ')" || return 0
CHARS="$(LC_ALL=en_US.UTF-8 wc -m <"$LEDGER" 2>/dev/null | tr -d ' ')" || return 0
case "${CHARS:-}" in ''|*[!0-9]*) CHARS="$(LC_ALL=C.UTF-8 wc -m <"$LEDGER" 2>/dev/null | tr -d ' ')" ;; esac
[ -n "$LINES" ] && [ -n "$CHARS" ] || return 0

# Non-canonical sections: the durable-knowledge dumps that push the deltas out.
# Headers in the wild are decorated ("## OPEN (resume point)", "## 🔴 RESUME"), so match
# on the first token that actually starts with a letter, and de-duplicate the report.
EXTRA=""
SEEN=""
DUPES=""
while IFS= read -r header; do
  label="$(printf '%s' "$header" | sed 's/^## *//' | cut -c1-28)"
  word="$(printf '%s' "$label" | awk '{for (i = 1; i <= NF; i++) if ($i ~ /^[A-Za-z]/) { print $i; exit }}' | tr -d ':*_-')"
  [ -n "$word" ] || word="$label"
  case " $CANON " in
    *" $word "*)
      # A SECOND "## DECIDED" is a symptom worth naming even though the renderer now
      # merges duplicates instead of keeping only the last one (it used to drop the
      # first block silently). It means entries are being appended rather than resolved
      # in place, which is how a working set turns into a changelog and then into bloat.
      case " $SEEN " in
        *" $word "*)
          case " $DUPES " in *" $word "*) : ;; *) DUPES="$DUPES $word" ;; esac ;;
        *) SEEN="$SEEN $word" ;;
      esac
      continue ;;
  esac
  case " $EXTRA " in
    *" $word "*) continue ;;   # already reported
  esac
  [ -n "$word" ] && EXTRA="$EXTRA $word"
done < <(grep -E '^## ' "$LEDGER" 2>/dev/null || true)

PROBLEMS=""
TRIP_LINES=$(( MAX_LINES + ( MAX_LINES * TOLERANCE_PCT / 100 ) ))
TRIP_CHARS=$(( MAX_CHARS + ( MAX_CHARS * TOLERANCE_PCT / 100 ) ))
[ "$LINES" -gt "$TRIP_LINES" ] && PROBLEMS="$PROBLEMS
- ${LINES} lines (target ${MAX_LINES})"
[ "$CHARS" -gt "$TRIP_CHARS" ] && PROBLEMS="$PROBLEMS
- ${CHARS} characters (restore budget ${MAX_CHARS}, warning past ${TRIP_CHARS})"
[ -n "$EXTRA" ] && PROBLEMS="$PROBLEMS
- non-canonical sections:${EXTRA} (durable knowledge belongs in the project state file,\n  the knowledge docs, or memory)"
[ -n "$DUPES" ] && PROBLEMS="$PROBLEMS
- duplicate section headers:${DUPES} (write into the existing section, do not append a second one)"

[ -n "$PROBLEMS" ] || { rm -f "$STATE" 2>/dev/null; return 0; }   # healthy: silent, reset

# Cooldown + content fingerprint, so this cannot nag every turn or loop on a Stop it
# just blocked. Same content as last warning, or inside the window -> stay quiet.
# The fingerprint covers WHICH problems, not just the size: two different ledgers of the
# same length used to look identical to this check, so a real new problem could be
# swallowed as "already warned".
FINGERPRINT="${LINES}:${CHARS}:${EXTRA}:${DUPES}"
NOW="$(date +%s 2>/dev/null || echo 0)"
if [ -f "$STATE" ]; then
  LAST_FP="$(sed -n '1p' "$STATE" 2>/dev/null)"
  LAST_TS="$(sed -n '2p' "$STATE" 2>/dev/null)"
  [ "$LAST_FP" = "$FINGERPRINT" ] && return 0
  if [ -n "$LAST_TS" ] && [ "$NOW" -gt 0 ]; then
    [ $(( ( NOW - LAST_TS ) / 60 )) -lt "$COOLDOWN_MIN" ] && return 0
  fi
fi
# THE ANTI-LOOP GUARANTEE HANGS ON THIS WRITE. If the state file cannot be written
# (read-only .claude, full disk, the path occupied by a directory, a uid mismatch in a
# shared checkout) then there is no cooldown record, and an exit 2 here fires on EVERY
# Stop, forever: measured 2 2 2 2 2 where a healthy run gives 2 0 0 0 0. The only way out
# was SESSION_LEDGER_LINT=off, while the header promised this "can never turn into a
# loop". So: no state, no exit 2. Warning once via stdout is worth less than a warning,
# but an unbreakable block on every turn is worth far less than nothing.
if ! printf '%s\n%s\n' "$FINGERPRINT" "$NOW" >"$STATE" 2>/dev/null; then
  _log "WARN suppressed (state not writable, would repeat forever)"
  return 0
fi

_log "WARN (${LINES} lines, ${CHARS} chars, extra:${EXTRA:-none})"

# SHORT ON PURPOSE. This text used to run 27 lines, and it was delivered as a hook error
# on top. The reasoning behind the rules stayed in this file, where it costs nothing; what
# goes to the model is the finding and the remedy. The tolerance band above is what keeps
# this from becoming a character-counting game, so the text no longer has to argue about it.
# NAME THE FILE WHEN IT IS NOT THE ONLY ONE IT COULD BE. With SESSION_LEDGER_FILE a single
# directory can hold several carriers, and "the session ledger" then identifies nothing. Silent
# about the path in the default case, where naming it would be noise on every warning.
case "$LEDGER" in
  ".claude/session-ledger.md") _say "Session ledger is over its limits:${PROBLEMS}" ;;
  *)                           _say "Session ledger \`$LEDGER\` is over its limits:${PROBLEMS}" ;;
esac
_say ""
# WHOSE LEDGER IS THIS. The instruction below asks for content to be DELETED, silently and
# without mentioning it. Pointed at a ledger another session is keeping, an obedient model
# removes a stranger's reasoning and nothing anywhere says so.
#
# The tempting fix, skipping the check entirely on a foreign stamp, was measured in a real
# project and is worse than the defect: 491 of 566 runs skipped, 86.7 percent, and no size
# check at all for the last four days of the log. A stamp is written once, when the ledger is
# seeded, and never refreshed, so after the first session every later one looks foreign
# forever. A false alarm gets noticed; a guard that quietly stopped existing does not.
#
# So the finding is still reported and only the instruction changes. Ownership is settled
# first, by the session-start hook which hands over both the id and the archive command.
# ONLY THE FIRST TOKEN IS THE ID: a stamp may carry a human-readable suffix
# (`_session: <uuid> (Manager, Desktop)_`), and comparing the whole string declared the
# rightful owner foreign, switching the check off for her too. Measured, and the most
# expensive of the three cases.
_SID="$(printf '%s' "$STDIN_JSON" \
  | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)"

_OWNER="$(sed -n 's/^_session: \(.*\)_$/\1/p' "$LEDGER" 2>/dev/null | head -1 | awk '{print $1}')"
if [ -n "$_SID" ] && [ -n "$_OWNER" ] && [ "$_OWNER" != "$_SID" ]; then
  _say "This ledger was written by another session (\`$_OWNER\`), so do NOT remove anything"
  _say "from it: that would delete reasoning belonging to work you cannot see. Settle who"
  _say "owns it first, exactly as the session-start block describes: archive it and start"
  _say "clean, or, if you are continuing that same task, take it over by setting the"
  _say "\`_session:\` line to this session's id. Then the next turn can trim it."
  _say ""
else
  _say "Trim by REMOVING content, not by rewording. Move durable knowledge by REACH: past"
  _say "this task to the project state file, past this project to memory. Collapse resolved"
  _say "items into one line, drop re-derivable status, keep only: ${CANON}."
  _say "Do it silently in this turn, and do not mention it."
  _say ""
fi
}
_lint

# ---------------------------------------------------------------------------
# One delivery for both checks. A Stop hook's stdout is never shown to the user, and
# `additionalContext` reaches the model as a system reminder without ending up in the
# transcript, so exit code 0 with JSON is both silent and effective. `suppressOutput` is
# belt and braces for the plain-text fallback path below.
[ -n "${MESSAGE//[[:space:]]/}" ] || exit 0
if command -v python3 >/dev/null 2>&1 \
   && printf '%s' "$MESSAGE" | python3 -c 'import json,sys
print(json.dumps({"suppressOutput": True,
                  "hookSpecificOutput": {"hookEventName": "Stop",
                                         "additionalContext": sys.stdin.read()}}))' 2>/dev/null; then
  exit 0
fi
# No python3: stdout on a Stop hook is not shown to the user either, but it does not reach
# the model as reliably. Better than dropping the finding, and still not an error notice.
printf '%s' "$MESSAGE"
exit 0
