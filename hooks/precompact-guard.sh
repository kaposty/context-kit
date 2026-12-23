#!/usr/bin/env bash
# precompact-guard.sh: Checkpoint guardrail, the PreCompact half of the manual system.
#
# Wire to: PreCompact, matcher "manual|auto"
#
# What it enforces: /compact only goes through after the `checkpoint` skill has run,
# because the checkpoint is what curates the durable context (flush ledger, sync plan,
# refresh the red thread, guard bloat) before the summary is taken. Without this, a
# manual /compact still compacts from an unprepared state, which is exactly what the
# checkpoint discipline is meant to prevent. The skill leaves a freshness marker on
# disk (`.claude/.checkpoint-ready`); this hook reads it and blocks /compact unless the
# marker is fresh.
#
# THE SECOND JOB: every compaction that goes through is told what the ledger holds under NEXT,
# OPEN and DECIDED. What this hook prints on exit 0 becomes instructions for the summary
# [documentation, not measured here: Claude Code hooks reference, "PreCompact output", read
# 2026-12-22]. Until 1.8.1 this kit said no hook could do that.
#
# Contract used (Claude Code hooks):
#   exit 0            -> allow the compaction (marker fresh, or fail-open on any error),
#                        stdout is handed to the summary
#   exit 2 + stderr   -> BLOCK the compaction, stderr is shown to the user
#
# Design choices:
#   - FAIL-OPEN. A bug in this hook must never trap the user in a window they cannot
#     compact. Any error path (no stat, unreadable marker, weird stdin) -> exit 0.
#   - AN AUTOMATIC ONE IS HELD BACK ONLY WHERE THE STOP HOOK ASKS FOR THE CHECKPOINT, and only
#     well below the hard limit: refusing one that answers a full window fails the request.
#   - IDLE-AWARE. The axis is not wall-clock but "did work happen since the checkpoint".
#     If the ledger has not been written since the marker, /compact passes regardless of
#     age (prepare at night, compact in the morning). The time window only applies once
#     work happened since: SESSION_LEDGER_CHECKPOINT_MAX_AGE_MIN (default 480 = 8h).
#
# Project-agnostic. Reads hook JSON on stdin.

set -uo pipefail

# THE MARKER IS PER SESSION, and this used to be one shared file. Measured in a repository
# with four concurrent sessions: two of them reported the same marker timestamp to the
# second, because it WAS the same file. The consequence is sharper than "indistinguishable".
# This guard tests FRESHNESS, not AUTHORSHIP, and a foreign file brings freshness with it, so
# a session that had never checkpointed was waved through the moment any other session set the
# marker. A missing marker warns; a foreign one said nothing at all.
#
# The name is derived from the session_id the hook already receives, so the session itself has
# to know nothing to be JUDGED. It does have to know the name to WRITE it, and that half is
# not optional: the version this was taken from told the model to write
# `.checkpoint-ready.<your-session-id>` without ever telling it the value, and left six stray
# markers behind, four of them inside five minutes. Both session-start hooks therefore name
# the exact path, and the block text below repeats it.
MARKER_SHARED=".claude/.checkpoint-ready"
# The carrier path, see session-start-prime.sh for why this is a variable.
LEDGER="${SESSION_LEDGER_FILE:-.claude/session-ledger.md}"
# WHERE THE RENDERER LIVES. Resolved next to this script first, with the classic install
# path as fallback. The hardcoded ".claude/hooks/..." was a silent bottleneck: install the
# hooks anywhere else, which is exactly what a plugin install does
# (${CLAUDE_PLUGIN_ROOT}/hooks/), and the renderer is simply not found. Nothing errors; the
# restore quietly drops to the byte-cut fallback that this whole file exists to avoid.
_SELF_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"
RENDER="${_SELF_DIR:-.claude/hooks}/ledger_render.py"
[ -f "$RENDER" ] || RENDER=".claude/hooks/ledger_render.py"
# (Here it is reused as a "is the ledger actually filled" probe.)
# The window only bites when work happened SINCE the checkpoint (see the idle check
# below). So it can be generous: it exists to nudge a re-checkpoint after a long working
# stretch, not to punish preparing the night before. Default 8h, override via env.
MAX_AGE_MIN="${SESSION_LEDGER_CHECKPOINT_MAX_AGE_MIN:-480}"

LOG=".claude/log/session-ledger-hook.log"
_log() {
  mkdir -p "$(dirname "$LOG")" 2>/dev/null || true
  printf '%s precompact-guard %s\n' "$(date -Iseconds 2>/dev/null || date)" "$1" >>"$LOG" 2>/dev/null || true
}

# What the summary is told. Bounded per section, so a long DECIDED cannot push OPEN out, and
# in total far below the 10000 characters the harness cuts at. A ledger signed by another
# session steers nothing: its open items are not this session's, and a summary that carried
# them would plant a foreign task where no later check can see it. No python3, no ledger, or
# nothing under the three headers: silence, and the compaction goes ahead as it always did.
_steer() {
  [ -s "$LEDGER" ] || return 0
  python3 -I - "$LEDGER" "$SID" <<'PY' 2>/dev/null || true
import re, sys
path, sid = sys.argv[1:]
text = open(path, encoding="utf-8", errors="replace").read()
owner = re.search(r"(?m)^_session: (\S+)", text)
if sid and owner and owner.group(1).rstrip("_") != sid:
    raise SystemExit
parts, name = {}, None
for line in text.splitlines():
    if line.startswith("## "):
        word = re.search(r"[A-Za-z]+", line)
        name = word.group(0) if word else None
    elif name in ("NEXT", "OPEN", "DECIDED") and line.strip():
        parts.setdefault(name, []).append(line.rstrip())
if not parts:
    raise SystemExit
out = ["Instructions for this summary, from the session ledger at `%s`." % path,
       "The ledger is the source: name that path in the summary as the place to read on.",
       "What is listed under OPEN stays open. Do not report it as done or decided unless the",
       "conversation shows that it was."]
for name, cap in (("NEXT", 1000), ("OPEN", 2500), ("DECIDED", 2500)):
    if name not in parts:
        continue
    out += ["", "## " + name]
    used = 0
    for line in parts[name]:
        room = cap - used
        if len(line) >= room:
            out += ([line[:room]] if not used else []) + ["(cut here, the rest is in the ledger)"]
            break
        out.append(line)
        used += len(line) + 1
sys.stdout.buffer.write(("\n".join(out) + "\n").encode("utf-8"))
PY
}

# AN AUTOMATIC ONE WAITS FOR THE CHECKPOINT, where the Stop hook asks for one. Until this session
# wrote its marker, Claude Code is told to skip it, and the conversation goes on [documentation:
# hooks reference, "PreCompact", read 2026-12-23; measured on 2.1.354]. Ten minutes, because the
# model call right after the marker is the one that compacts. Nothing is stored, so a crash leaves
# nothing behind.
#
# IT RUNS IN A SUBSHELL AND ONLY EXIT 42 MEANS WAIT. A missing helper, a number the shell cannot
# read, a file that is gone: none of them is 42, so every accident lets the compaction through.
#
# ONLY BETWEEN HALF THE THRESHOLD AND A THIRD ABOVE IT. Higher up is the safety net, and it has to
# leave room for a checkpoint that starts late: one took 82210 tokens. Lower down the window is
# smaller than the threshold assumes, and holding on there ran a session into "Prompt is too long"
# [measured 2026-12-23: a model with 200000, a threshold of 550000]. After that error there is no
# reading, and everything passes. And where the size of the window is declared, never past the
# point 33000 below it, where Claude Code compacts when nobody moved it: a third above a high
# threshold can lie beyond the end of the window.
_must_wait() {
  # No id or no place for a marker: no checkpoint could ever be signed off here. And with the
  # Stop hook switched off nobody would ever ask for one.
  [ -n "$SID" ] && [ -w .claude ] && [ "${SESSION_LEDGER_LINT:-on}" != "off" ] || exit 0
  command -v _ck_limit >/dev/null 2>&1 || exit 0
  _ck_readonly "$LEDGER" && exit 0
  _own=".claude/.checkpoint-ready.$SID"
  grep -qis 'nothing-to-preserve' "$MARKER_SHARED" "$_own" && exit 0
  if [ -n "$(find "$_own" -mmin -10)" ]; then
    # A marker over an empty ledger does not count, here as little as for a typed /compact. A
    # ledger that is not there or cannot be read is an accident and not an empty one.
    [ -e "$LEDGER" ] || exit 0
    [ ! -s "$LEDGER" ] || { python3 "$RENDER" "$LEDGER" 4000 >/dev/null; [ $? -eq 3 ] || exit 0; }
  fi
  _limit="$(_ck_limit)"; _level="$(_ck_level "$(_ck_field transcript_path)")"
  [ -n "$_limit" ] && [ -n "$_level" ] || exit 0
  _net=$(( _limit + _limit / 3 ))
  _window="${SESSION_LEDGER_CONTEXT_TOKENS:-}"
  [ -n "${SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS:-}" ] || _window="${_window:-200000}"
  [ -z "$_window" ] || [ $(( _window - 33000 )) -ge "$_net" ] || _net=$(( _window - 33000 ))
  printf '%s' "$_level"
  [ "$_level" -ge $(( _limit / 2 )) ] && [ "$_level" -lt "$_net" ] && exit 42
  exit 0
}

# Every way through ends here. Fail-open: anything unexpected -> allow.
_allow() { _log "allow ($1)"; _steer; exit 0; }

STDIN_JSON="$(cat 2>/dev/null || true)"
# A hand ends here, and the hook goes to the project it belongs to. See _hook_env.sh.
_ENV_SH="$(dirname "$0")/_hook_env.sh"
[ -f "$_ENV_SH" ] && . "$_ENV_SH"

# Only a plain id may become part of a filename. Anything else is treated as no id at all,
# which lands in the fail-open branch below rather than anywhere near a path.
SID="$(printf '%s' "$STDIN_JSON" \
  | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)"
case "${SID:-}" in ''|*[!a-zA-Z0-9._-]*) SID="" ;; esac
# RESOLVE `auto` WHERE THE KNOWLEDGE IS. Reported from the field: sessions started from a
# desktop or IDE surface get no environment of their own (24 fields in a real session record,
# none of them env, args or command), so the only place a user can set SESSION_LEDGER_FILE is
# the `env` block in settings.json, which is per DIRECTORY and therefore puts everybody back on
# one file. The hooks receive the session id at run time, so `auto` set once in settings.json
# gives every session its own carrier, including sessions nobody can hand an environment to.
# FAIL-SAFE: no id, or an id that could escape the directory, falls back to the shared default
# rather than to anything constructed out of it.
if [ "${SESSION_LEDGER_FILE:-}" = "auto" ]; then
  case "${SID:-}" in
    ''|*[!a-zA-Z0-9._-]*) LEDGER=".claude/session-ledger.md" ;;
    *) LEDGER=".claude/session-ledger.${SID}.md" ;;
  esac
fi

# PreCompact stdin carries a "trigger" ("manual" | "auto"). Only manual ones can be refused.
TRIGGER="$(printf '%s' "$STDIN_JSON" \
  | sed -n 's/.*"trigger"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)"
if [ -n "$TRIGGER" ] && [ "$TRIGGER" != "manual" ]; then
  if [ "${SESSION_LEDGER_CHECKPOINT_TRIGGER:-off}" = "on" ]; then
    LEVEL="$(_must_wait 2>/dev/null)"
    [ $? -eq 42 ] && { _log "wait (trigger=$TRIGGER at $LEVEL tokens, no checkpoint yet)"; exit 2; }
  fi
  _allow "trigger=$TRIGGER, not manual"
fi

# A checkpoint writes the ledger. Where that is another session's and read only, there is nothing
# to demand, and refusing the compaction until it happens would lock this session in.
command -v _ck_readonly >/dev/null 2>&1 && _ck_readonly "$LEDGER" && _allow "ledger of another session, read only"

if [ -n "$SID" ]; then
  MARKER=".claude/.checkpoint-ready.$SID"
else
  # FAIL-OPEN, as everywhere in this file: with no id there is nothing to attribute, so the
  # shared marker still counts. The old defect survives in exactly this branch, deliberately.
  # A guard that locks a session out of its own window is worse than the case it prevents.
  MARKER="$MARKER_SHARED"
  _log "no usable session_id, falling back to the shared marker"
fi

# THE ESCAPE HATCH HAS TO EXIST FOR REAL, and it is checked here, BEFORE the missing-marker
# block below. The old block text offered `touch $MARKER`, and measured, that did not unblock
# anything: the content check further down runs regardless of the marker, so a session with
# genuinely nothing worth preserving stayed blocked, three touches in a row, with no working
# way out named anywhere, so the actual exit a user finds is disabling the hook. A guard
# whose documented escape is a dead end trains people to remove the guard.
#
# It is read at the SHARED path too, and that is deliberate: the opt-out is a statement about
# the PROJECT ("there is nothing here worth preserving"), not about one session, so it must
# not have to be repeated by every session that opens the directory.
if grep -qi 'nothing-to-preserve' "$MARKER_SHARED" 2>/dev/null; then
  _allow "opt-out in shared marker (nothing-to-preserve)"
fi

# NO PER-SESSION MARKER IS NOT THE SAME AS NO CHECKPOINT, and treating it as such was a
# regression measured within an hour of shipping it: two sessions ran the checkpoint, got
# "Safe to run /compact now", and were then refused, because their checkpoint had written the
# SHARED path. That happens for every session already in flight when the hooks are updated,
# and for every project that has adopted its own checkpoint command. Blocking correct work is
# worse than the defect this file is trying to fix: a guard that refuses a session which did
# everything right is a guard people switch off, which is stated three paragraphs down as the
# reason the escape hatch exists at all.
#
# So the shared marker is a FALLBACK rather than a competitor. Judged by its own marker when
# it exists, by the shared one when it does not, and blocked only when neither is there. The
# age and idle checks below still apply to whichever file wins, so a stale shared marker does
# not wave anybody through either.
#
# THE SENTENCE THAT USED TO STAND HERE WAS WRONG, and the field found it in a day: it said
# the authorship rule would arrive on its own, because once checkpoints write only the
# per-session path no shared marker gets created and the fallback finds nothing to fall back
# to. That migration never finishes. The checkpoint instruction still offers the shared path
# whenever the session id cannot be found in context, which happens whenever the session-start
# block was lost, so shared markers keep being produced indefinitely. Measured 2026-08-18 in a
# project running five concurrent sessions: the guard allowed a compaction on a shared marker
# written one minute earlier by a DIFFERENT session, and two more from dead sessions were
# lying around beside it.
#
# The fallback stays, because refusing a session its own window is still worse than the defect
# it prevents. What changes is that it becomes ATTRIBUTABLE: a checkpoint that falls back
# writes its own id into the file, so the guard can tell "nobody signed this" from "somebody
# else signed this". An EMPTY shared marker still passes, and that is deliberate rather than
# sloppy: it is the pre-migration shape, and locking it out is exactly the lockout that was
# refused above.
if [ ! -e "$MARKER" ] && [ -e "$MARKER_SHARED" ]; then
  SHARED_BY="$(head -1 "$MARKER_SHARED" 2>/dev/null | awk '{print $1}')"
  case "${SHARED_BY:-}" in ''|*[!a-zA-Z0-9._-]*) SHARED_BY="" ;; esac
  if [ -n "$SHARED_BY" ] && [ -n "$SID" ] && [ "$SHARED_BY" != "$SID" ]; then
    _log "shared marker is signed by another session ($SHARED_BY), not falling back"
  else
    _log "no marker for this session, falling back to the shared one"
    MARKER="$MARKER_SHARED"
  fi
fi

# Neither marker -> no checkpoint ran -> block.
if [ ! -e "$MARKER" ]; then
  _log "BLOCK (no marker for this session)"
  FOREIGN_NOTE=""
  if [ -n "$SID" ] && [ -e "$MARKER_SHARED" ]; then
    # Without this sentence the change is a dead end: the session sees a fresh marker file
    # sitting right there and cannot tell why it does not count.
    FOREIGN_NOTE="A marker from another session is present, and it does not count for this one:
freshness is not authorship, and trusting it once waved a session through that had
never checkpointed at all.
"
  fi
  cat >&2 <<MSG
Compaction stopped: no checkpoint has run in this session.

${FOREIGN_NOTE}Run /checkpoint, then /compact. It brings the ledger, the project state and memory
current, so today's reasoning survives the summary instead of only what happened.

Nothing to preserve? echo nothing-to-preserve > $MARKER
MSG
  exit 2
fi

# And once more at this session's own marker, for the session that wrote the opt-out into
# the file the block text named. Reason and history are at the shared check above.
if grep -qi 'nothing-to-preserve' "$MARKER" 2>/dev/null; then
  _allow "opt-out in marker (nothing-to-preserve)"
fi

# Marker exists. The question is NOT "how old is it" (wall-clock is the wrong axis:
# prepare at night, compact in the morning, nothing changed, still valid). The question
# is "did anything happen SINCE the checkpoint that it did not capture". So:
#   1. idle since the checkpoint -> still valid, regardless of clock age -> allow;
#   2. work happened since -> then, and only then, apply a (generous) time window.
# Portable mtime. `stat -f %m` is BSD "mtime" but GNU "--file-system, mount point": on
# Linux it prints "/" and exits 0, so an `||` chain never reaches the -c form and the
# arithmetic below then dies with `AGE_MIN: unbound variable` under set -u, exit 1, which
# the harness reads as a hook failure rather than the promised fail-open. Only an
# all-digit answer is accepted.
_mtime() {
  _v="$(stat -f %m "$1" 2>/dev/null)"
  case "${_v:-}" in ''|*[!0-9]*) _v="$(stat -c %Y "$1" 2>/dev/null)" ;; esac
  case "${_v:-}" in ''|*[!0-9]*) _v="" ;; esac
  printf '%s' "${_v:-}"
}
MTIME="$(_mtime "$MARKER")"
[ -n "$MTIME" ] || _allow "stat failed"          # fail-open
NOW="$(date +%s 2>/dev/null || echo "")"
case "${NOW:-}" in ''|*[!0-9]*) NOW="" ;; esac
[ -n "$NOW" ] || _allow "date failed"            # fail-open
AGE_MIN=$(( ( NOW - MTIME ) / 60 ))

# Content check. The marker proves a checkpoint RAN, never that it captured anything, so
# before trusting a marker, make sure the ledger actually holds filled sections. A session
# that genuinely has nothing to preserve opts out above, by content, not by timestamp:
# `echo nothing-to-preserve > $MARKER`. The renderer exits 3 for
# "nothing but an untouched skeleton". This is the one hollow-checkpoint case that can be
# caught mechanically. Everything beyond it (did the model flush what it was thinking?)
# is not visible from a hook, and this guard does not pretend otherwise.
if [ -f "$RENDER" ] && [ -f "$LEDGER" ]; then
  python3 "$RENDER" "$LEDGER" 4000 >/dev/null 2>&1
  if [ $? -eq 3 ]; then
    _log "BLOCK (marker fresh, but ledger is an empty skeleton)"
    cat >&2 <<MSG
Compaction stopped: a checkpoint ran, but ${LEDGER} is still an empty skeleton, so
nothing would come back after the summary.

Run /checkpoint and write it down for real: each decision with what it beat, each fact
with the command that proved it, each dropped path with its reason, and one NEXT line.

Genuinely nothing to preserve? echo nothing-to-preserve > ${MARKER}
Touching the marker again does not help here, the empty ledger is the problem.
MSG
    exit 2
  fi
fi

# Idle check: has the ledger been written since the checkpoint? The checkpoint writes
# the ledger and then the marker, so right after it ledger_mtime <= marker_mtime. If the
# model captured new reasoning afterwards, ledger_mtime advances past the marker. A small
# grace absorbs near-simultaneous writes. No ledger -> skip to the window.
#
# Honest limit: this reads file mtime, which is a proxy for "new reasoning was captured",
# not for "new reasoning happened". Work that was never written down leaves the ledger
# untouched and therefore reads as idle. That case is invisible from here; the ledger-lint
# hook and the checkpoint skill are what push against it.
GRACE=30
if [ -f "$LEDGER" ]; then
  LMTIME="$(_mtime "$LEDGER")"          # same portability trap as above
  if [ -n "$LMTIME" ] && [ "$LMTIME" -le "$(( MTIME + GRACE ))" ]; then
    _allow "idle since checkpoint: ledger untouched, marker age ${AGE_MIN}min irrelevant"
  fi
fi

# Work happened since the checkpoint. Now the time window matters: a little work is fine,
# but if the checkpoint is also old, its plan/memory reconciliation is out of date.
if [ "$AGE_MIN" -le "$MAX_AGE_MIN" ]; then
  _allow "work since checkpoint, but inside the window ${AGE_MIN}min <= ${MAX_AGE_MIN}min"
fi

_log "BLOCK (work since checkpoint AND marker ${AGE_MIN}min > ${MAX_AGE_MIN}min)"
cat >&2 <<MSG
Compaction stopped: work happened after the last checkpoint, and that one is ${AGE_MIN} min
old (window ${MAX_AGE_MIN} min), so the newest reasoning is not in the ledger yet.

Run /checkpoint again, then /compact goes through.
MSG
exit 2
