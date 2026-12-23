#!/usr/bin/env bash
# foreign-ledger-guard.sh: with SESSION_LEDGER_FOREIGN=readonly, no write to a foreign ledger.
#
# Wire to: PreToolUse, matcher "Write|Edit|MultiEdit|Bash"
#
# WHY IT EXISTS. Short scheduled runs share a directory with a session that stays open for weeks.
# Each of them finds a ledger signed by somebody else, and one of them archived it [field case,
# 2026-12-19]. With the switch the other hooks no longer ask for that; this one refuses it when it
# comes anyway. Without the switch it ends on its first line, and nothing is as it was not before.
#
# WHAT IT REFUSES, only while the ledger carries the signature of another session:
# (under SESSION_LEDGER_FILE=auto: every ledger beside its own that another session signed)
#   - Write, Edit and MultiEdit on that file, whatever the path is spelled like;
#   - a Bash command whose text names that file, its directory as a whole, or a pattern that
#     matches one of them, unless it consists of a few reading commands and nothing is written
#     onto the file. Too strict on purpose: a refused `sort` costs one more call, a missed `mv`
#     costs the reasoning of a session. The list and the parsing are in foreign_ledger_guard.py.
#
# WHAT IT CANNOT SEE is what the text does not show: a path in a variable, a script that writes
# the file, `git clean` or `rm -rf` on the whole project, a tool of an MCP server.
#
# A HAND IS JUDGED LIKE ITS SESSION. Every other hook here leaves a subagent alone, because it has
# something to say to the session. This one protects a file, and a hand can clear it away as well.
#
# Exit 2 refuses the call and hands stderr to the model. Everything unexpected lets it through,
# except a python3 that is missing or fails: then the name of the file in the input decides.

set -uo pipefail
[ "${SESSION_LEDGER_FOREIGN:-}" = "readonly" ] || exit 0

STDIN_JSON="$(cat 2>/dev/null || true)"
_SELF_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"
_CK_HANDS="judge"
_ENV_SH="$(dirname "$0")/_hook_env.sh"
[ -f "$_ENV_SH" ] && . "$_ENV_SH"
command -v _ck_protected >/dev/null 2>&1 || exit 0
LEDGERS=()
while IFS= read -r _l; do [ -n "$_l" ] && LEDGERS+=("$_l"); done <<LIST
$(_ck_protected)
LIST
[ "${#LEDGERS[@]}" -gt 0 ] || exit 0

LEDGER="$(printf '%s' "$STDIN_JSON" | python3 -I "$_SELF_DIR/foreign_ledger_guard.py" "${LEDGERS[@]}" 2>/dev/null)"
case $? in
  0) exit 0 ;;
  10) ;;
  *) LEDGER=""
     for _l in "${LEDGERS[@]}"; do case "$STDIN_JSON" in *"${_l##*/}"*) LEDGER="$_l"; break ;; esac; done
     [ -n "$LEDGER" ] || exit 0 ;;
esac
_CK_OWNER="$(_ck_owner "$LEDGER")"
cat >&2 <<MSG
\`$LEDGER\` belongs to another session (\`$_CK_OWNER\`) and is read only for this one: do not edit, move, delete or re-sign it, and do not look for another way to.
Reading it is fine, with the Read tool or with cat, head, tail, grep, wc, ls, stat, shasum, diff and sed -n '...p', joined by |, && or ;, and with no output written onto it.
Something else entirely? Then leave the ledger and its whole directory out of the command.
MSG
exit 2
