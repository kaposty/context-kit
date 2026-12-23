#!/usr/bin/env bash
# _hook_env.sh: what every hook in this directory settles before it does anything.
#
# SOURCED, never wired. Expects STDIN_JSON to hold the hook input. One file rather than the
# same lines in seven hooks, because diverging copies were the most common defect in this kit.
# A hook that finds itself without this file runs as it did before 1.8.1.

# A HAND IS NOT THE SESSION IT WORKS FOR. Hooks run inside subagents too, and the input then
# carries `agent_id` next to the session's own id. Everything here speaks to the session or
# writes its files: a hand that is given the ledger takes a foreign task for its own, and one
# that is asked for a checkpoint writes one from a context that never saw the session. So the
# hook ends here, silently, without a log line. `agent_type` alone is not a hand: a session
# started with --agent carries it.
#
# The text match is only the cheap way out for the ordinary case. The word may stand further
# down in the payload, so a match is settled by a parser, and exit 3 is the one answer that
# lets the hook go on. No parser means a hand: silence is the smaller mistake.
#
# One hook asks to judge a hand as well, by setting _CK_HANDS before it sources this file: the
# guard over a foreign ledger, which protects a file and has nothing to say to the session.
_CK_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"    # before anything changes directory
case "${_CK_HANDS:-}${STDIN_JSON:-}" in
  judge*) ;;
  *'"agent_id"'*)
    printf '%s' "$STDIN_JSON" | python3 -I -c 'import json, sys
sys.exit(0 if json.load(sys.stdin).get("agent_id") else 3)' >/dev/null 2>&1
    [ $? -eq 3 ] || exit 0 ;;
esac

# THE PROJECT IS WHERE THE SESSION LIVES, not where it last changed directory to. Every path in
# these hooks is relative, and a hook inherits the directory the session is in: one
# `cd .claude` and the restore found no ledger, silently, while state and log went to
# .claude/.claude/. So the hook goes to the project first, and every path below holds again.
#
# CLAUDE_PROJECT_DIR says where that is. Without it, climb: the nearest directory with a .git
# or a .claude in it, never a directory that is itself called .claude, and never the home
# directory, whose .claude is the user's own configuration. Finding nothing leaves the hook
# where it stands, which is what every version before 1.8.1 did.
_ck_climb() {
  _d="$PWD"
  while [ -n "$_d" ] && [ "$_d" != "${HOME:-/}" ]; do
    if [ "${_d##*/}" != ".claude" ] && { [ -e "$_d/.git" ] || [ -d "$_d/.claude" ]; }; then
      printf '%s' "$_d"; return 0
    fi
    _d="${_d%/*}"
  done
}
_HERE="$(_ck_climb)"
_ROOT="${CLAUDE_PROJECT_DIR:-}"
[ -n "$_ROOT" ] && [ -d "$_ROOT" ] || _ROOT="$_HERE"

# A WORKTREE IS WHERE THE SESSION WRITES, and neither the process nor CLAUDE_PROJECT_DIR says so.
# In a worktree session of the desktop app both name the MAIN checkout, and Claude Code refuses
# the session every write to the .claude/ there [measured 2026-12-22, app 2.1.354]. The first
# version of this block asked only where the hook stands, so it never looked further.
#
# The folder of the transcript says where the session lives. It is named after that directory,
# with every other character turned into a hyphen [measured 2026-12-22], it does not move with a
# `cd`, and it does move when Claude enters a worktree it made [documentation, not measured here:
# code.claude.com/docs/en/worktrees, "Transcript location", read 2026-12-23]. If it names the
# project, the project stands. If not, the repository knows its checkouts, and the one it names
# is where this hook goes. Only a registered checkout that exists is ever chosen, so no .claude/
# appears in a directory that is not one. Where nothing matches, CLAUDE_PROJECT_DIR stands.
_ck_field() {   # arg: a key of the hook input whose value is a string
  printf '%s' "${STDIN_JSON:-}" \
    | sed -n 's/.*"'"$1"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1
}
_ck_owner() {   # arg: a ledger. The id that signed it; a stamp may carry a name after the id.
  sed -n 's/^_session: \(.*\)_$/\1/p' "$1" 2>/dev/null | head -1 | awk '{print $1}'
}
_ck_slug() {    # lines of paths in, folder names out. One hyphen per character, not per byte.
  LC_ALL=C tr -d '\200-\277' | LC_ALL=C tr -c 'A-Za-z0-9\n' '-'
}
_ck_checkout() {   # args: the project, the folder of the transcript, the cwd of the input
  _t="$1"
  while [ -n "$_t" ] && [ ! -e "$_t/.git" ]; do _t="${_t%/*}"; done
  [ -n "$_t" ] || return 0
  _git="$_t/.git"
  if [ -f "$_git" ]; then       # itself a worktree: the list hangs off the main checkout
    _l=""; IFS= read -r _l 2>/dev/null <"$_git"; _git="${_l#gitdir: }"
    case "$_git" in /*) ;; *) _git="$_t/$_git" ;; esac
    case "${_git%/*}" in */worktrees) _git="${_git%/worktrees/*}" ;; esac
  fi
  _git="$(cd "$_git" 2>/dev/null && pwd -P)"
  [ -n "$_git" ] && [ -d "$_git/worktrees" ] || return 0
  _all="${_git%/.git}"
  for _g in "$_git"/worktrees/*/gitdir; do
    _l=""; IFS= read -r _l 2>/dev/null <"$_g"
    case "$_l" in
      /*) ;;
      ?*) _l="$(cd "${_g%/*}" 2>/dev/null && cd "${_l%/.git}" 2>/dev/null && pwd -P)/.git" ;;
      *) continue ;;
    esac
    _all="$_all
${_l%/.git}"
  done
  set -f; IFS='
'
  _paths=($_all); _slugs=($(printf '%s\n' "$_all" | _ck_slug))
  _best=""; _len=0; _i=0
  while [ "$_i" -lt "${#_paths[@]}" ]; do
    _p="${_paths[$_i]}"; _s="${_slugs[$_i]:-}"; _i=$((_i + 1))
    [ -n "$_s" ] && [ -e "$_p/.git" ] || continue
    [ "$_s" = "$2" ] && { printf '%s' "$_p"; return 0; }
    # Started in a subfolder of it. A hyphen is every character, so the name alone could mean a
    # sibling, and the cwd has to stand inside as well.
    case "$2" in "$_s"-*) case "$3/" in "$_p"/*)
      [ "${#_s}" -gt "$_len" ] && { _best="$_p"; _len="${#_s}"; } ;; esac ;; esac
  done
  [ "$_best" -ef "$_t" ] || printf '%s' "$_best"
}

# Where the settings of this session were read from, with a trailing slash, and empty in every
# session whose hooks did not move: the main checkout, although the ledger is in the worktree.
_CK_CONF=""
_FOLDER="$(_ck_field transcript_path)"; _FOLDER="${_FOLDER%/*}"; _FOLDER="${_FOLDER##*/}"
if [ -n "$_FOLDER" ] && [ "$_FOLDER" != "$(printf '%s' "$_ROOT" | _ck_slug)" ]; then
  _LIVES="$(_ck_checkout "$_ROOT" "$_FOLDER" "$(_ck_field cwd)")"
  [ -z "$_LIVES" ] && [ -n "$_HERE" ] && [ "$_FOLDER" = "$(printf '%s' "$_HERE" | _ck_slug)" ] \
    && _LIVES="$_HERE"
  if [ -n "$_LIVES" ] && ! [ "$_LIVES" -ef "$_ROOT" ]; then
    # A SESSION THAT MOVED IN brings its reasoning along: its own ledger and its own marker are
    # copied once, while there is none at the new place. What another session signed stays.
    _sid="$(_ck_field session_id)"
    case "$_sid" in
      ''|*[!a-zA-Z0-9._-]*) _sid="" ;;
      *) for _f in ".claude/session-ledger.md" ".claude/session-ledger.$_sid.md" \
                   "${SESSION_LEDGER_FILE:-auto}" ".claude/.checkpoint-ready.$_sid"; do
           case "$_f" in /*|auto) continue ;; esac
           [ -f "$_ROOT/$_f" ] && [ ! -e "$_LIVES/$_f" ] || continue
           case "$_f" in
             *"/.checkpoint-ready.$_sid") ;;
             *) [ "$(_ck_owner "$_ROOT/$_f")" = "$_sid" ] || continue ;;
           esac
           # Hooks of one event run side by side, so the copy appears whole or not at all.
           mkdir -p "$(dirname "$_LIVES/$_f")" 2>/dev/null
           cp -p "$_ROOT/$_f" "$_LIVES/$_f.$$" 2>/dev/null && mv "$_LIVES/$_f.$$" "$_LIVES/$_f" 2>/dev/null
           rm -f "$_LIVES/$_f.$$" 2>/dev/null
         done ;;
    esac
    _CK_CONF="${_ROOT%/}/"; _ROOT="$_LIVES"
  fi
fi
[ -n "$_ROOT" ] && cd "$_ROOT" 2>/dev/null
# The marker path a session was told at its start leads into the checkout it left. Whoever asks
# for a checkpoint adds this line, which is empty in every session that did not move.
_CK_MARKER=""
[ -n "$_CK_CONF" ] && [ -n "${_sid:-}" ] \
  && _CK_MARKER="Checkpoint marker for this session: \`${PWD}/.claude/.checkpoint-ready.${_sid}\`"

# A FOREIGN LEDGER IS READ ONLY where SESSION_LEDGER_FOREIGN=readonly says so. Short scheduled
# runs share a directory with a session that stays open for weeks, and being told to archive what
# they find, one of them did [field case, 2026-12-19]. Every hook asks this one function, before
# it asks for anything that ends in a write to the ledger. Without the switch, without an id or
# without a signature the answer is no, and the hook says what it always said.
_ck_ledger() {     # the path of this session's ledger, for hooks that need it only for this
  case "${SESSION_LEDGER_FILE:-}" in
    auto) _i="$(_ck_field session_id)"
          case "$_i" in
            ''|*[!a-zA-Z0-9._-]*) printf '.claude/session-ledger.md' ;;
            *) printf '.claude/session-ledger.%s.md' "$_i" ;;
          esac ;;
    *) printf '%s' "${SESSION_LEDGER_FILE:-.claude/session-ledger.md}" ;;
  esac
}
_CK_OWNER=""
_ck_readonly() {   # arg: the ledger. True where it is not to be written; names the owner.
  [ "${SESSION_LEDGER_FOREIGN:-}" = "readonly" ] && [ -s "$1" ] || return 1
  _CK_OWNER="$(_ck_owner "$1")"; _i="$(_ck_field session_id)"
  [ -n "$_i" ] && [ -n "$_CK_OWNER" ] && [ "$_CK_OWNER" != "$_i" ]
}

# Under `auto` the foreign ledger lies BESIDE the one of this session, and _ck_predecessor below
# names it. So the switch covers those as well: every one that another session signed. One awk reads
# all the signatures, because the guard asks before every command.
_ck_protected() {  # the ledgers this session is not to write, one per line
  [ "${SESSION_LEDGER_FOREIGN:-}" = "readonly" ] || return 0
  _o="$(_ck_ledger)"; _ck_readonly "$_o" && printf '%s\n' "$_o"
  _i="$(_ck_field session_id)"
  [ "${SESSION_LEDGER_FILE:-}" = "auto" ] && [ -n "$_i" ] || return 0
  _beside=()
  for _f in .claude/session-ledger.md .claude/session-ledger.*.md; do
    [ "$_f" != "$_o" ] && [ -s "$_f" ] && _beside+=("$_f")
  done
  [ "${#_beside[@]}" -gt 0 ] || return 0
  LC_ALL=C awk -v me="$_i" 'FNR == 1 { seen = 0 }
    !seen && /^_session: .*_$/ { seen = 1; sub(/^_session: /, ""); sub(/_$/, "")
                                 if ($1 != "" && $1 != me) print FILENAME }' "${_beside[@]}" 2>/dev/null
}

# UNDER `auto` EVERY SESSION STARTS WITH AN EMPTY LEDGER, and nothing said that the work
# before it is written down one file further: a user had to ask for a lost session to be
# restored while its full ledger lay in the same directory [field case, 2026-12-04]. This prints
# one line naming the newest filled ledger beside this one, and nothing when this session's own
# is filled or there is no other. It NAMES and never restores: where sessions run side by side
# the newest one belongs to somebody still working. Filled means what it means to the
# renderer, text below a `## ` heading.
_ck_filled() {
  LC_ALL=C awk '/^## /{s=1; next} s && /[^[:space:]]/{f=1; exit} END{exit !f}' "$1" 2>/dev/null
}
_ck_predecessor() {   # arg: the path of this session's own ledger
  [ "${SESSION_LEDGER_FILE:-}" = "auto" ] || return 0
  [ -f "$1" ] && _ck_filled "$1" && return 0
  ls -t .claude/session-ledger.md .claude/session-ledger.*.md 2>/dev/null \
    | while IFS= read -r _l; do
        [ "$_l" != "$1" ] && _ck_filled "$_l" || continue
        _t="$(date -r "$_l" +%s 2>/dev/null)"
        case "$_t" in
          ''|*[!0-9]*) _age="at an unknown time" ;;
          *) _m=$(( ($(date +%s) - _t) / 60 ))
             if   [ "$_m" -lt 120 ];  then _age="$_m min ago"
             elif [ "$_m" -lt 2880 ]; then _age="$((_m / 60)) h ago"
             else _age="$((_m / 1440)) days ago"; fi ;;
        esac
        printf 'This session has no ledger entries yet. The newest filled ledger beside it is `%s`, last written %s: read it if this work continues that session, and write only to your own.' "$_l" "$_age"
        break
      done
}

# HOW FULL THE WINDOW IS, and the level at which a checkpoint is asked for. No hook is handed the
# first [measured 2026-12-23, 2.1.354: neither Stop nor PreCompact], so it is read out of the
# transcript. Two hooks need both numbers: the one that asks, and the one that holds an automatic
# compaction back until the checkpoint is written. Empty means unknown, never zero.
_ck_level() {   # arg: the transcript
  # -B: the import must not leave its bytecode in the kit, see ask-guard.sh.
  python3 -I -B -c 'import sys; sys.path.insert(0, sys.argv[2])
import transcript_tail
print(transcript_tail.context_tokens(sys.argv[1]) or "")' "$1" "$_CK_DIR" 2>/dev/null
}
_ck_limit() {
  case "${SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS:-}" in
    ''|*[!0-9]*) ;; *) printf '%s' "$SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS"; return ;;
  esac
  case "${SESSION_LEDGER_CHECKPOINT_TRIGGER_PCT:-60}/${SESSION_LEDGER_CONTEXT_TOKENS:-200000}" in
    *[!0-9/]*|/*|*/|*/0) ;;
    *) printf '%s' $(( ${SESSION_LEDGER_CONTEXT_TOKENS:-200000} * ${SESSION_LEDGER_CHECKPOINT_TRIGGER_PCT:-60} / 100 )) ;;
  esac
}
:
