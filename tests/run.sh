#!/usr/bin/env bash
# tests/run.sh: the regression net for the only real mechanics in this kit.
#
# WHY IT EXISTS. Every defect this file locks down was found by an adversarial review on
# 2026-07-25, in code that had shipped and looked healthy. Four of them lost content
# silently, and one of them (duplicate section headers) needed no budget pressure at all:
# a 252-character ledger with a 5000-character budget already dropped a verified fact and
# an abandoned path with no note anywhere. A five-line test would have caught it the day
# it was written. The kit's own lesson, that a prose instruction is not a mechanism,
# applies to the kit itself: this file is that mechanism.
#
# Run:  bash tests/run.sh          (from the kit root)
# Exit: 0 all green, 1 on the first failing assertion class (all are reported).
#
# No framework on purpose: the kit ships shell hooks and one python file, so the test
# harness stays shell and python too. Nothing here touches a real project.

set -uo pipefail

# WHATEVER THE CALLER HAS SET STAYS OUTSIDE. This suite is run from inside sessions, and a
# session exports the `env` block of its settings file: a declared window of a million tokens
# reached a check that computes with 200000 and turned it red, in the one repository that
# runs its own kit. The names are taken from the environment, never typed.
for _v in ${!SESSION_LEDGER_@}; do unset "$_v"; done
[ "${1:-}" = "--show-inherited" ] && { env | grep '^SESSION_LEDGER_' || echo none; exit 0; }

KIT="$(cd "$(dirname "$0")/.." && pwd)"
RENDER="$KIT/hooks/ledger_render.py"
TMP="$(mktemp -d 2>/dev/null || echo /tmp/ctxkit-tests-$$)"
mkdir -p "$TMP"
PASS=0
FAIL=0

ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad()  { FAIL=$((FAIL + 1)); printf '  FAIL %s\n     %s\n' "$1" "${2:-}"; }

# ---------------------------------------------------------------------------
echo "renderer: budget is a post-condition, not an intention"
# Regression: allocation charged headers and bodies while emitting separators, two
# footnotes and per-section notes on top. Measured overshoot on 4001 of 4001 budgets,
# up to +491 characters, which is how a block crosses the 10000 cap and silently
# becomes a file pointer instead of a restore.
RES="$(python3 - "$RENDER" "$TMP" <<'PY'
import subprocess, sys, os
render, tmp = sys.argv[1], sys.argv[2]
secs = [("TASK", "Goal.\n"), ("NEXT", "Step.\n"),
        ("OPEN", "- Question\n" * 20), ("DECIDED", "- Decision\n" * 20),
        ("VERIFIED", "- Fact via cmd\n" * 20), ("DROPPED", "- Path dropped\n" * 20),
        ("PLAN", "- Step\n" * 5),
        ("METHOD", "- bloat\n" * 40), ("DICTIONARY", "- bloat\n" * 40)]
path = os.path.join(tmp, "budget.md")
open(path, "w", encoding="utf-8").write(
    "# Session Ledger\n\n" + "".join("## %s\n%s\n" % (n, b) for n, b in secs))
over = 0
for b in range(60, 6001, 7):
    n = len(subprocess.run([sys.executable, render, path, str(b)],
                           capture_output=True, text=True).stdout)
    if n > b:
        over += 1
print(over)
PY
)"
[ "$RES" = "0" ] && ok "no budget overshoot across 850 budgets" \
                 || bad "budget overshoot" "$RES budgets exceeded their cap"

# ---------------------------------------------------------------------------
echo "renderer: duplicate canonical headers merge instead of overwriting"
# Regression: by_name was a dict comprehension, so a second "## VERIFIED" replaced the
# first. Silent, no note, and unrelated to budget pressure.
cat > "$TMP/dup.md" <<'EOF'
# Session Ledger

## VERIFIED
- FACT-ONE proven

## DROPPED
- PATH-ONE dropped

## VERIFIED
- FACT-TWO proven

## DROPPED
- PATH-TWO dropped
EOF
OUT="$(python3 "$RENDER" "$TMP/dup.md" 5000)"
MISS=""
for token in FACT-ONE FACT-TWO PATH-ONE PATH-TWO; do
  printf '%s' "$OUT" | grep -q -- "$token" || MISS="$MISS $token"
done
[ -z "$MISS" ] && ok "all four entries survive a duplicated header" \
               || bad "duplicate headers lose content" "missing:$MISS"

# ---------------------------------------------------------------------------
echo "renderer: the floor is a floor for everyone, not for whoever came first"
# Regression: pass 1 gave the full 320-character floor to the first section in PRIORITY
# and left the rest with nothing, so at budget 500 to 700 OPEN, DECIDED and PLAN were
# evicted entirely, reintroducing the very failure this file was written to stop.
SURV="$(python3 "$RENDER" "$TMP/budget.md" 700 | grep -cE '^## ')"
[ "${SURV:-0}" -ge 7 ] && ok "all 7 canonical sections present at a 700 budget" \
                       || bad "floor not honoured" "only $SURV sections at budget 700"

# ---------------------------------------------------------------------------
echo "renderer: exit code reports completeness (this is what gates the canary)"
COMPLETE_RC=0; PARTIAL_RC=0
python3 "$RENDER" "$TMP/dup.md" 5000 >/dev/null 2>&1; COMPLETE_RC=$?
python3 "$RENDER" "$TMP/budget.md" 700 >/dev/null 2>&1; PARTIAL_RC=$?
[ "$COMPLETE_RC" -eq 0 ] && ok "complete restore exits 0" \
                         || bad "complete restore exit code" "got $COMPLETE_RC, want 0"
[ "$PARTIAL_RC" -eq 4 ] && ok "clipped restore exits 4" \
                        || bad "partial restore exit code" "got $PARTIAL_RC, want 4"

# ---------------------------------------------------------------------------
echo "renderer: an empty or impossible restore stays silent"
# Regression: budget 0 returned exit 0 with 497 characters of pure footnote, so the
# caller injected noise and, worse, printed a success canary over it.
printf '# Session Ledger\n\n## TASK\n\n## NEXT\n\n' > "$TMP/skel.md"
python3 "$RENDER" "$TMP/skel.md" 5000 >/dev/null 2>&1
[ $? -eq 3 ] && ok "untouched skeleton exits 3" || bad "skeleton exit code" "want 3"
python3 "$RENDER" "$TMP/budget.md" 0 >/dev/null 2>&1
[ $? -eq 3 ] && ok "budget 0 exits 3" || bad "budget 0 exit code" "want 3"
python3 "$RENDER" "$TMP/budget.md" -500 >/dev/null 2>&1
[ $? -eq 3 ] && ok "negative budget exits 3" || bad "negative budget exit code" "want 3"

# ---------------------------------------------------------------------------
echo "renderer: UTF-8 seams stay valid (characters, never bytes)"
python3 - "$RENDER" "$TMP" <<'PY'
import subprocess, sys, os
render, tmp = sys.argv[1], sys.argv[2]
path = os.path.join(tmp, "utf8.md")
open(path, "w", encoding="utf-8").write(
    "# L\n\n## TASK\n" + "ÄÖÜäöüß🔴🟢 " * 200 +
    "\n\n## DROPPED\n" + "Path ü dropped 🚨 " * 200 + "\n")
bad = 0
for b in range(60, 4001, 11):
    raw = subprocess.run([sys.executable, render, path, str(b)], capture_output=True).stdout
    try:
        if "�" in raw.decode("utf-8"):
            bad += 1
    except UnicodeDecodeError:
        bad += 1
sys.exit(1 if bad else 0)
PY
[ $? -eq 0 ] && ok "no mojibake at any cut point" || bad "UTF-8 seam" "broken characters found"

# ---------------------------------------------------------------------------
echo "renderer: a fenced code block is content, not a section header"
# Regression: a VERIFIED line quoting markdown split its own section, the tail was
# re-sorted to the end as a phantom non-canonical section, and the lint then reported a
# section that did not exist and could only be "fixed" by destroying real content.
printf '# L\n\n## VERIFIED\n- belegt via:\n```\n## Ledger restored\n```\n- zweiter Fakt\n' > "$TMP/fence.md"
OUT="$(python3 "$RENDER" "$TMP/fence.md" 3000)"
printf '%s' "$OUT" | grep -q "non-canonical" \
  && bad "fenced header treated as section" "phantom section reported" \
  || ok "fenced ## stays inside its section"

# ---------------------------------------------------------------------------
echo "renderer: output is deterministic"
H1="$(python3 "$RENDER" "$TMP/budget.md" 1500 | shasum | cut -d' ' -f1)"
H2="$(python3 "$RENDER" "$TMP/budget.md" 1500 | shasum | cut -d' ' -f1)"
H3="$(python3 "$RENDER" "$TMP/budget.md" 1500 | shasum | cut -d' ' -f1)"
[ "$H1" = "$H2" ] && [ "$H2" = "$H3" ] && ok "three runs, one hash" \
                                       || bad "non-deterministic output" "hashes differ"

# ---------------------------------------------------------------------------
echo "hooks: the canary is a verdict, never a decoration"
# Regression: the canary was printed unconditionally, including on the degraded byte-cut
# fallback that had just lost VERIFIED and DROPPED entirely. Since the project
# instruction file treats a present canary as "no need to read the file", every restore
# defect suppressed its own remedy while showing a success signal.
LAB="$TMP/lab"; mkdir -p "$LAB/.claude/hooks" "$LAB/fakebin"
cp "$KIT/hooks/session-start-reinject.sh" "$KIT/hooks/ledger_render.py" "$LAB/.claude/hooks/"
python3 - "$LAB" <<'PY'
import sys, os
lab = sys.argv[1]
head = "# Session Ledger\n\n## TASK\nX\n\n## NEXT\nY\n\n## BLOAT\n" + ("fuell " * 900) + "\n"
tail = "\n## VERIFIED\n- DELTA-FACT proven\n\n## DROPPED\n- DELTA-PATH dropped\n"
open(os.path.join(lab, ".claude", "session-ledger.md"), "w", encoding="utf-8").write(head + tail)
PY
printf '#!/bin/sh\nexit 127\n' > "$LAB/fakebin/python3"; chmod +x "$LAB/fakebin/python3"
OUT="$(cd "$LAB" && echo '{"source":"compact"}' \
  | PATH="$LAB/fakebin:$PATH" bash .claude/hooks/session-start-reinject.sh 2>/dev/null)"
if printf '%s' "$OUT" | grep -q "CTX-LEDGER-RESTORED"; then
  bad "canary on a degraded restore" "fallback lost the delta sections and still claimed success"
else
  printf '%s' "$OUT" | grep -qi "INCOMPLETE" \
    && ok "degraded restore says INCOMPLETE and sends the reader to the file" \
    || bad "degraded restore is silent about its own damage" "neither canary nor warning"
fi
OUT="$(cd "$LAB" && echo '{"source":"compact"}' \
  | bash .claude/hooks/session-start-reinject.sh 2>/dev/null)"
printf '%s' "$OUT" | grep -q "CTX-LEDGER-RESTORED" \
  && ok "healthy restore does print the canary" \
  || bad "healthy restore lacks the canary" "the fallback would never be switched off"

# ---------------------------------------------------------------------------
echo "hooks: a forked session is restored, in the wiring and in the hook itself"
# A regression from outside, not from this repo. Up to v2.1.213 a forked session reported
# SessionStart source "resume", so the matcher "compact|resume" covered it. From v2.1.214
# the harness reports "fork" instead, and the same wiring silently stopped covering
# /branch, /fork and --fork-session. Nothing here changed; the platform did, which is why
# this is a test and not a comment. Two halves, because either one alone loses the restore
# with exit 0 and no output: the matcher decides whether the hook is called at all, and the
# case guard inside the hook decides whether it does anything once called.
LABF="$TMP/lab-fork"; mkdir -p "$LABF/.claude/hooks"
cp "$KIT/hooks/session-start-reinject.sh" "$KIT/hooks/ledger_render.py" "$LABF/.claude/hooks/"
printf '# Session Ledger\n\n## TASK\nFORK-PROBE\n\n## NEXT\nweiter\n' \
  > "$LABF/.claude/session-ledger.md"
OUTF="$(cd "$LABF" && echo '{"source":"fork"}' \
  | bash .claude/hooks/session-start-reinject.sh 2>/dev/null)"
WIREF="$(python3 - "$KIT" <<'PY'
import json, os, sys
kit = sys.argv[1]
need = {"compact", "resume", "fork"}
bad = []
# Both shipped wirings, because they are edited separately and drifted apart before:
# hooks.json is the plugin path, settings-snippet.json the standalone one. Read as JSON
# rather than grepped, so splitting one entry into three (which the snippet already does)
# stays correct.
for rel in ("hooks/hooks.json", "settings-snippet.json"):
    doc = json.load(open(os.path.join(kit, rel), encoding="utf-8"))
    hooks = doc.get("hooks", doc)
    covered = set()
    for entry in hooks.get("SessionStart", []):
        cmds = " ".join(h.get("command", "") for h in entry.get("hooks", []))
        if "session-start-reinject" not in cmds:
            continue
        covered |= set(entry.get("matcher", "").split("|"))
    missing = sorted(need - covered)
    if missing:
        bad.append("%s-misses-%s" % (os.path.basename(rel), "+".join(missing)))
print(",".join(bad) if bad else "OK")
PY
)"
if printf '%s' "$OUTF" | grep -q "FORK-PROBE" && [ "$WIREF" = "OK" ]; then
  ok "a forked session reaches the hook, and the hook restores"
else
  bad "a forked session loses the restore" \
      "hook-restored=$(printf '%s' "$OUTF" | grep -c FORK-PROBE) wiring=$WIREF"
fi

# ---------------------------------------------------------------------------
echo "hooks: the lint cannot become an unbreakable block"
# Regression: the whole anti-loop guarantee hung on one state write whose failure was
# swallowed. With the state path unwritable the hook returned exit 2 on every Stop
# forever (measured 2 2 2 2 2), and the only escape was disabling it.
# Exit 2 is gone now (see the silence test below), so the codes alone no longer prove
# anything: what is asserted is that an unwritable state produces NO warning at all,
# rather than one on every single turn.
LAB2="$TMP/lab2"; mkdir -p "$LAB2/.claude/hooks/" "$LAB2/.claude/.ledger-lint-state"
cp "$KIT/hooks/ledger-lint.sh" "$KIT/hooks/_hook_env.sh" "$KIT/hooks/transcript_tail.py" "$LAB2/.claude/hooks/"
python3 -c "
import sys
open(sys.argv[1],'w').write('# L\n\n## TASK\nx\n\n## BLOAT\n'+'y'*9000+'\n')" \
  "$LAB2/.claude/session-ledger.md"
CODES=""
EMITTED=0
for _ in 1 2 3 4; do
  OUT="$(cd "$LAB2" && echo '{}' | bash .claude/hooks/ledger-lint.sh 2>/dev/null)"
  CODES="$CODES$?"
  [ -n "$OUT" ] && EMITTED=$((EMITTED + 1))
done
[ "$CODES" = "0000" ] && ok "unwritable state never blocks the turn" \
                      || bad "lint blocks on unwritable state" "exit codes: $CODES (want 0000)"
[ "$EMITTED" -eq 0 ] && ok "unwritable state suppresses the warning instead of repeating it" \
                     || bad "lint nags on unwritable state" "$EMITTED of 4 calls warned with no cooldown record"

# ---------------------------------------------------------------------------
echo "hooks: the lint counts characters, not bytes"
# Regression: `wc -m` counts bytes without a UTF-8 locale (14 instead of 7 for ÄÖÜäöüß),
# so a German ledger tripped a 5000 limit at roughly 4200 real characters and the hook
# did not measure the same unit as the renderer it is pinned to.
LAB3="$TMP/lab3"; mkdir -p "$LAB3/.claude/hooks"
cp "$KIT/hooks/ledger-lint.sh" "$KIT/hooks/_hook_env.sh" "$KIT/hooks/transcript_tail.py" "$LAB3/.claude/hooks/"
python3 -c "
import sys
open(sys.argv[1],'w',encoding='utf-8').write('# L\n\n## TASK\n'+'ÄÖÜäöüß'*400+'\n')" \
  "$LAB3/.claude/session-ledger.md"
# 2800 characters, but 5600 bytes: must stay silent under a 5000 limit.
(cd "$LAB3" && rm -f .claude/.ledger-lint-state && echo '{}' \
  | SESSION_LEDGER_MAX_CHARS=5000 bash .claude/hooks/ledger-lint.sh >/dev/null 2>&1)
[ $? -eq 0 ] && ok "2800 umlaut characters do not trip a 5000 character limit" \
             || bad "lint counts bytes" "a German ledger trips the limit early"

# ---------------------------------------------------------------------------
echo "lint: the warning fires before the restore starts cutting, not after"
# THE INVARIANT WAS WRITTEN DOWN WRONG, and the field paid for it. ledger-lint.sh says its
# MAX_CHARS must equal the smallest restore budget, "any higher and this check goes green on
# a ledger that the restore then clips". True as far as it goes, but the warning does not
# fire at MAX_CHARS, it fires at MAX_CHARS plus the tolerance band, and the band was added
# later without moving the number. Shipped defaults were 6000 and 15 percent, so the ledger
# could sit at 6899 characters against a 6000 restore budget with nothing said.
#
# Measured across two dogfooded projects, 217 restores: 11 came back INCOMPLETE, and every
# single one emitted between 6480 and 6593 bytes, that is inside the silent band
# [`grep -c 'complete=0' .claude/log/session-ledger-hook.log`, which every install of this
# kit can run on itself]. Canonical reasoning was dropped at exactly the moment it was
# needed, and the one mechanism meant to prevent it reported nothing.
#
# So the real invariant is MAX_CHARS * (1 + TOLERANCE) <= smallest restore budget: a warning
# that only fires once the loss has happened is too late to be one. Derived from the shipped
# files rather than typed here, and the SHIPPED SNIPPET is checked too, because settings that
# ride along in settings-snippet.json override the hook default on every real install.
BAND_PROBLEMS="$(python3 - "$KIT" <<'PY'
import os, re, sys
kit = sys.argv[1]
def num(path, pattern):
    m = re.search(pattern, open(os.path.join(kit, path), encoding="utf-8").read(), re.M)
    return int(m.group(1)) if m else None
budget = num("hooks/session-start-prime.sh", r"^RESTORE_BUDGET=(\d+)")
dflt_c = num("hooks/ledger-lint.sh",         r'MAX_CHARS="\$\{SESSION_LEDGER_MAX_CHARS:-(\d+)\}"')
dflt_t = num("hooks/ledger-lint.sh",         r'TOLERANCE_PCT="\$\{SESSION_LEDGER_TOLERANCE_PCT:-(\d+)\}"')
snip_c = num("settings-snippet.json",        r'"SESSION_LEDGER_MAX_CHARS":\s*"(\d+)"')
snip_t = num("settings-snippet.json",        r'"SESSION_LEDGER_TOLERANCE_PCT":\s*"(\d+)"')
# The example manifest is the third copy of these two numbers and was the one nobody looked
# at: it still said 6000 after the hook and the snippet had been corrected. A number that is
# written in three places and checked in two drifts in the third, every time.
yml_c  = num("context-manifest.example.yaml", r"^  budget_chars: (\d+)\s+# budget_chars")
yml_t  = num("context-manifest.example.yaml", r"^  tolerance_pct: (\d+)")
bad = []
for label, c, t in (("hook-default", dflt_c, dflt_t), ("shipped-snippet", snip_c, snip_t),
                    ("example-manifest", yml_c, yml_t)):
    if c is None or t is None:
        bad.append("%s-unreadable" % label)          # a broken extractor must not read as a pass
        continue
    trip = c + c * t // 100
    if budget is None:
        bad.append("restore-budget-unreadable")
    elif trip > budget:
        bad.append("%s-warns-at-%d-but-the-restore-cuts-at-%d" % (label, trip, budget))
print(",".join(bad) if bad else "OK:%s/%s+%s%%" % (budget, dflt_c, dflt_t))
PY
)"
case "$BAND_PROBLEMS" in
  OK:*) ok "the tolerance band ends below the restore budget ($BAND_PROBLEMS)" ;;
  *)    bad "the warning fires after the restore already cut" "$BAND_PROBLEMS" ;;
esac
# And the same thing once more as behaviour, because the arithmetic above would stay green if
# the renderer started cutting earlier than its budget for some other reason. A ledger sitting
# exactly on the trip line must still render COMPLETE: the warning precedes the loss.
LAB_BAND="$TMP/lab-band"; mkdir -p "$LAB_BAND"
BAND_RC="$(python3 - "$KIT" "$LAB_BAND" <<'PY'
import os, re, subprocess, sys
kit, tmp = sys.argv[1], sys.argv[2]
src = open(os.path.join(kit, "hooks/ledger-lint.sh"), encoding="utf-8").read()
c = int(re.search(r'MAX_CHARS="\$\{SESSION_LEDGER_MAX_CHARS:-(\d+)\}"', src).group(1))
t = int(re.search(r'TOLERANCE_PCT="\$\{SESSION_LEDGER_TOLERANCE_PCT:-(\d+)\}"', src).group(1))
budget = int(re.search(r"^RESTORE_BUDGET=(\d+)", open(
    os.path.join(kit, "hooks/session-start-prime.sh"), encoding="utf-8").read(), re.M).group(1))
trip = c + c * t // 100
# Seven canonical sections with real bullets, which is the shape the renderer is tuned for.
# One giant TASK block would not exercise the priority order at all.
names = ["TASK", "NEXT", "OPEN", "DECIDED", "VERIFIED", "DROPPED", "PLAN"]
body = "# Session Ledger\n\n"
i = 0
while len(body) < trip:
    body += "## %s\n" % names[i % 7]
    for k in range(6):
        body += "- entry %d in section %s carrying a sentence of reasoning\n" % (k, names[i % 7])
    body += "\n"
    i += 1
    if i > 400: break
path = os.path.join(tmp, "trip.md")
open(path, "w", encoding="utf-8").write(body[:trip])
rc = subprocess.run([sys.executable, os.path.join(kit, "hooks/ledger_render.py"), path, str(budget)],
                    capture_output=True, text=True).returncode
print("%s:%s" % (rc, len(body[:trip])))
PY
)"
case "$BAND_RC" in
  0:*) ok "a ledger on the trip line still restores complete (${BAND_RC#0:} characters)" ;;
  *)   bad "the restore already cuts at the trip line" "renderer returned ${BAND_RC%%:*} at ${BAND_RC#*:} characters" ;;
esac

# ---------------------------------------------------------------------------
echo "hooks: the size warning has a tolerance band, so nobody plays character golf"
# Regression: with a hard limit and a warning on the first character over, a real session
# rewrote entries and stripped markup to land at 4999 of 5000. It burned a turn and
# carried exactly the same content. A limit that makes the model optimise the counter
# instead of the content is set wrong, so the warning now needs a real overrun.
LAB6="$TMP/lab6"; mkdir -p "$LAB6/.claude/hooks"
cp "$KIT/hooks/ledger-lint.sh" "$KIT/hooks/_hook_env.sh" "$KIT/hooks/transcript_tail.py" "$LAB6/.claude/hooks/"
_ledger_of() {
  python3 -c "
import sys
n = int(sys.argv[2])
body = '# L\n\n## TASK\n'
open(sys.argv[1], 'w', encoding='utf-8').write(body + 'x' * (n - len(body)) + '\n')" \
    "$LAB6/.claude/session-ledger.md" "$1"
}
# The lint no longer signals by exit code (it never blocks), so the band is measured on
# whether anything was emitted at all.
_lint_emits() {
  OUT="$(cd "$LAB6" && rm -f .claude/.ledger-lint-state && echo '{}' \
    | SESSION_LEDGER_MAX_CHARS=5000 SESSION_LEDGER_TOLERANCE_PCT=15 \
      SESSION_LEDGER_CHECKPOINT_TRIGGER=off \
      bash .claude/hooks/ledger-lint.sh 2>/dev/null)"
  [ -n "$OUT" ] && echo yes || echo no
}
_ledger_of 5200   # 4 percent over: inside the band, must stay silent
[ "$(_lint_emits)" = "no" ] && ok "a few percent over stays silent" \
                            || bad "warns on a trivial overrun" "this is what caused the golfing"
_ledger_of 6500   # 30 percent over: a real overrun, must warn
[ "$(_lint_emits)" = "yes" ] && ok "a real overrun still warns" \
                             || bad "band swallows a real overrun" "the guard stopped guarding"

# ---------------------------------------------------------------------------
echo "hooks: the documented escape hatch actually unblocks"
# Regression: the block text offered `touch $MARKER`, which did not unblock, because the
# marker was never the problem, so the real escape people find is deleting the hook.
LAB4="$TMP/lab4"; mkdir -p "$LAB4/.claude/hooks"
cp "$KIT/hooks/precompact-guard.sh" "$KIT/hooks/ledger_render.py" "$LAB4/.claude/hooks/"
printf '# Session Ledger\n\n## TASK\n\n## NEXT\n\n' > "$LAB4/.claude/session-ledger.md"
(cd "$LAB4" && touch .claude/.checkpoint-ready && echo '{"trigger":"manual"}' \
  | bash .claude/hooks/precompact-guard.sh >/dev/null 2>&1)
[ $? -eq 2 ] && ok "a hollow checkpoint is still blocked" \
             || bad "hollow checkpoint passes" "the content check no longer bites"
(cd "$LAB4" && echo nothing-to-preserve > .claude/.checkpoint-ready \
  && echo '{"trigger":"manual"}' | bash .claude/hooks/precompact-guard.sh >/dev/null 2>&1)
[ $? -eq 0 ] && ok "the explicit opt-out unblocks" \
             || bad "escape hatch is a dead end" "documented opt-out still exits 2"

# ---------------------------------------------------------------------------
echo "hooks: an unreadable timestamp must not eat the ledger"
# Regression: `stat -f %m` is BSD mtime but GNU "mount point", so on Linux it printed "/"
# with exit 0, the arithmetic aborted the enclosing block under set -u, and prime did
# nothing at all: no restore, no rotate, no log line, exit 0.
LAB5="$TMP/lab5"; mkdir -p "$LAB5/.claude/hooks" "$LAB5/gnu"
cp "$KIT/hooks/session-start-prime.sh" "$KIT/hooks/ledger_render.py" "$LAB5/.claude/hooks/"
printf '# Session Ledger\n_session: S-OLD_\n\n## VERIFIED\n- CROWN-JEWEL proven\n' \
  > "$LAB5/.claude/session-ledger.md"
printf '#!/bin/sh\nif [ "$1" = "-f" ]; then echo "/"; exit 0; fi\nexec /usr/bin/stat "$@"\n' \
  > "$LAB5/gnu/stat"; chmod +x "$LAB5/gnu/stat"
OUT="$(cd "$LAB5" && echo '{"source":"startup","session_id":"S-NEU"}' \
  | PATH="$LAB5/gnu:$PATH" bash .claude/hooks/session-start-prime.sh 2>/dev/null)"
printf '%s' "$OUT" | grep -q CROWN-JEWEL \
  && ok "prime still restores when stat has GNU semantics" \
  || bad "prime dies silently on a GNU stat" "the ledger was not restored"

# ---------------------------------------------------------------------------
echo "hooks: chats are timeless, so no clock may retire a ledger"
# Regression: prime archived any ledger older than SESSION_LEDGER_STALE_HOURS (12) on the
# assumption that age means "previous task". A conversation picked up a week later has
# exactly the context it had, and worse: opening a NEW session in the same directory
# archived the ledger of an OLD session that was still alive, so resuming that conversation
# found its carrier gone. Age now decides nothing; ownership is flagged and the model
# decides on the first turn.
LAB10="$TMP/lab10"; mkdir -p "$LAB10/.claude/hooks"
cp "$KIT/hooks/session-start-prime.sh" "$KIT/hooks/ledger_render.py" "$LAB10/.claude/hooks/"
printf '# Session Ledger\n_session: S-OLD_\n\n## TASK\nold work\n\n## VERIFIED\n- CROWN-JEWEL proven\n' \
  > "$LAB10/.claude/session-ledger.md"
touch -t 202501010000 "$LAB10/.claude/session-ledger.md"   # roughly a year untouched
_restored() {   # <session-id> -> yes/no, plus whether the task check was raised
  (cd "$LAB10" && printf '{"source":"startup","session_id":"%s"}' "$1" \
    | bash .claude/hooks/session-start-prime.sh 2>/dev/null)
}
OUT="$(_restored S-OLD)"
case "$OUT" in *CROWN-JEWEL*) ok "a year-old ledger of this session is still restored" ;;
               *) bad "old ledger not restored" "a clock is still retiring live reasoning" ;; esac
case "$OUT" in *"Task check"*) bad "task check on its own ledger" "the owning session must not be questioned" ;;
               *) ok "no task check when the ledger belongs to this session" ;; esac
[ -d "$LAB10/.claude/session-ledger.archive" ] \
  && bad "ledger archived by age" "opening a new session would strand a live conversation" \
  || ok "nothing is archived by age"
OUT="$(_restored S-NEU)"
case "$OUT" in *CROWN-JEWEL*) ok "another session's ledger is restored, not discarded" ;;
               *) bad "foreign ledger dropped" "the decision belongs to the model, not the hook" ;; esac
case "$OUT" in *"Task check"*) ok "and it is flagged as belonging to another session" ;;
               *) bad "foreign ledger not flagged" "a mixed ledger restores the wrong decisions" ;; esac

# ---------------------------------------------------------------------------
echo "hooks: what the kit says to the model is not said to the user"
# Regression: plain stdout from a SessionStart hook is added to the context AND rendered in
# the transcript, so 3357 characters of maintenance protocol appeared as a message at every
# single session start, and the lint announced routine housekeeping through exit 2, which
# the harness surfaces as a hook error notice. A kit that asks to be read every few turns
# has become the work. The documented cure is a JSON result: suppressOutput keeps it out of
# the transcript, additionalContext still delivers it to the model.
LAB7="$TMP/lab7"; mkdir -p "$LAB7/.claude/hooks"
cp "$KIT/hooks/session-start-prime.sh" "$KIT/hooks/session-start-reinject.sh" \
   "$KIT/hooks/ledger-lint.sh" "$KIT/hooks/ledger_render.py" "$LAB7/.claude/hooks/"
_silent_json() {   # <output> <expected hookEventName> -> length of additionalContext, or -1
  printf '%s' "$1" | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
    h = d["hookSpecificOutput"]
    ok = d.get("suppressOutput") is True and h["hookEventName"] == sys.argv[1]
    print(len(h["additionalContext"]) if ok else -1)
except Exception:
    print(-1)
' "$2" 2>/dev/null || echo -1
}
# This measures the tax a correctly configured project pays at every session start.
OUT="$(cd "$LAB7" && echo '{"source":"startup","session_id":"S1"}' \
  | bash .claude/hooks/session-start-prime.sh 2>/dev/null)"
PROTO_LEN="$(_silent_json "$OUT" SessionStart)"
[ "${PROTO_LEN:-0}" -gt 0 ] && ok "prime delivers a suppressed SessionStart result" \
                            || bad "prime output is not a suppressed JSON result" "the protocol lands in the transcript"
# 880, raised from 800 on 2026-08-24, and again only for a fact the session cannot derive.
# 700 -> 800 bought the checkpoint marker: it is per session, so its filename carries an id
# that only the harness knows, and a marker nobody can name is a marker nobody writes.
# 800 -> 880 buys the refused write. This block instructs an append on every event, and the
# harness can refuse that append while a plan is in flight, with a message that names no
# cause at all ("Permission to use Write has been denied"). Measured across two projects on
# 2026-08-24: the model read the refusal as a rule about the path and went hunting, four
# routes to disk in one turn, then a question to a sleeping user, while the events it was
# holding went nowhere. Nothing in the session can derive this. Raise it again only for
# something equally unavoidable.
# 1280 -> 1240, and a cap that comes DOWN is the point of having one. `1.6.14` added a fact
# (the plan file is the harness's, written from the ExitPlanMode argument) and still came out
# 53 characters shorter, because the five append triggers were spelled out twice over: "a
# decision locked (DECIDED, ...)" says once what "DECIDED" says. The ratchet only works if it
# is re-tightened after a pass like that, or the next addition spends room nobody measured.
# 1210 -> 1280 bought the shell route by name. The rule already said "no second route" and lost
# to a system reminder that says the opposite: measured 2026-08-30, a session met the refusal,
# wrote that the harness itself points at Bash, and took the heredoc. It was not wrong about
# the harness. bypassPermissions mode asks for file changes through sed and heredocs, which is
# right for normal work and is permission laundering on a refusal. A rule that contradicts a
# system reminder without naming it loses to it, and no session can work that out from a
# refusal that names no cause.
# 1150 -> 1210 buys the half of the refused write that keeps costing turns: the approval
# does not lift the gate. Measured five times across two projects and three harness versions,
# most recently 2026-08-30, plan approved at 10:01:18 and writes refused at 10:02:25 and
# 10:03:57; the user was then asked whether the refusal was intended, answered, and the
# identical write was refused again at 10:05:20, because an answer inside the turn is a tool
# result and not a new turn. Ending the turn at the approval avoids the window entirely,
# which no session can work out from a refusal that names no cause. 58 characters.
# 880 -> 1150 buys the one rule that had no carrier of its own. It also lives in
# CLAUDE.example.md, which somebody has to append by hand, and in two commands, which only a
# slash command reaches. A normal turn in a project that never appended the block has
# nothing: measured 2026-08-26 in the largest project here, `grep -c AskUserQuestion
# CLAUDE.md` returned 0 and a session listed four decisions that were the user's as prose,
# in a reply that was not a briefing. That is the same test as the two raises above, a fact
# no session can derive from anything it can see. It cost 261 characters after the wording
# was cut twice; the whole SessionStart result is capped at 10000 and the loaded case
# measures well under it, so this trades against reasoning only in the extreme.
# Since 1.8.1 the marker path is given whole, so the block carries the project's own path once.
# That part is as long as the directory is, not something the wording can answer for.
case "$OUT" in *"$LAB7/.claude/.checkpoint-ready."*) PROTO_LEN=$((PROTO_LEN - ${#LAB7} - 1)) ;; esac
{ [ "${PROTO_LEN:-0}" -gt 0 ] && [ "$PROTO_LEN" -le 1240 ]; } \
  && ok "the primed protocol stays under 1240 characters ($PROTO_LEN)" \
  || bad "primed protocol too fat or unreadable" "$PROTO_LEN characters at every session start"

printf '# Session Ledger\n\n## TASK\nX\n\n## DROPPED\n- PATH-A dropped: "quoted" and \\ escaped\n' \
  > "$LAB7/.claude/session-ledger.md"
OUT="$(cd "$LAB7" && echo '{"source":"compact"}' \
  | bash .claude/hooks/session-start-reinject.sh 2>/dev/null)"
[ "$(_silent_json "$OUT" SessionStart)" -gt 0 ] \
  && printf '%s' "$OUT" | python3 -c '
import json, sys
sys.exit(0 if "PATH-A" in json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"] else 1)' \
  && ok "reinject delivers the restore suppressed, escaping intact" \
  || bad "reinject is not silent or mangles the payload" "quotes and backslashes must survive json encoding"

# A canary inside the LEDGER must never reach the output. It is a verdict this hook issues,
# and the project instruction keys off it: no canary means read the file. A restored block is
# exactly the kind of text that ends up pasted into a ledger, and once it is there an
# INCOMPLETE restore would carry a canary nobody vouched for, suppressing the fallback in
# precisely the case that needs it.
printf '# L\n\n## TASK\nX\n\n## DECIDED\n- FORGE-A decided\n_Canary CTX-LEDGER-RESTORED: pasted in by hand._\n' \
  > "$LAB7/.claude/session-ledger.md"
FORGE="$(cd "$LAB7" && echo '{"source":"compact"}' \
  | bash .claude/hooks/session-start-reinject.sh 2>/dev/null)"
FORGE_TXT="$(printf '%s' "$FORGE" | python3 -c 'import json,sys
try: sys.stdout.write(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])
except Exception: pass' 2>/dev/null)"
FORGE_PROBLEMS=""
case "$FORGE_TXT" in *FORGE-A*) ;; *) FORGE_PROBLEMS="$FORGE_PROBLEMS,the-strip-took-the-content-with-it" ;; esac
[ "$(printf '%s' "$FORGE_TXT" | grep -c 'CTX-LEDGER-RESTORED')" = "1" ] \
  || FORGE_PROBLEMS="$FORGE_PROBLEMS,a-canary-from-the-file-survived-into-the-restore"
[ -z "$FORGE_PROBLEMS" ] && ok "a canary pasted into the ledger cannot reach the restored block" \
  || bad "the canary is forgeable" "${FORGE_PROBLEMS#,}"

python3 -c "
import sys
open(sys.argv[1],'w').write('# L\n\n## TASK\nx\n\n## BLOAT\n'+'y'*9000+'\n')" \
  "$LAB7/.claude/session-ledger.md"
ERR="$LAB7/lint.err"
OUT="$(cd "$LAB7" && echo '{}' | bash .claude/hooks/ledger-lint.sh 2>"$ERR")"
RC=$?
LINT_LEN="$(_silent_json "$OUT" Stop)"
{ [ "$RC" -eq 0 ] && [ ! -s "$ERR" ] && [ "$LINT_LEN" -gt 0 ]; } \
  && ok "the lint warns through additionalContext, never through an error notice" \
  || bad "lint still surfaces as an error" "rc=$RC stderr=$( [ -s "$ERR" ] && echo nonempty || echo empty ) json=$LINT_LEN"
{ [ "${LINT_LEN:-0}" -gt 0 ] && [ "$LINT_LEN" -le 600 ]; } \
  && ok "the lint warning stays under 600 characters ($LINT_LEN)" \
  || bad "lint text too long or unreadable" "$LINT_LEN characters of sermon"

# ---------------------------------------------------------------------------
echo "lint: a ledger belonging to another session is not silently trimmed"
# The size warning asks the model to REMOVE content, silently and without mentioning it. Point
# that at a ledger another session is keeping and an obedient model deletes a stranger reasoning,
# with nothing said anywhere. Same defect as the shared marker, one level up: the hook had no
# notion of who a ledger belongs to.
#
# THE OBVIOUS FIX IS WORSE THAN THE DEFECT, and that is measured, not feared. A version that
# simply SKIPPED the size check on a foreign stamp ran 566 times in a real project and skipped
# 491 of them, 86.7 percent, and stopped checking at all four days before it was read. A stamp
# is written once, when the ledger is seeded, and never refreshed, so after the first session
# every later one looks foreign forever. A false alarm gets noticed; a guard that quietly
# stopped existing does not.
#
# So the warning stays, and only its INSTRUCTION changes: settle who owns this ledger before
# removing anything from it. The session-start hook hands over the means to settle it. And only
# the FIRST TOKEN of the stamp is the id, because a human-readable suffix
# (`_session: <uuid> (Manager, Desktop)_`) otherwise compares 55 characters against 36 and
# declares the rightful owner foreign, which is the same silent-failure trap again.
LAB_OW="$TMP/labowner"; rm -rf "$LAB_OW"; mkdir -p "$LAB_OW/.claude/hooks"
cp "$KIT/hooks/ledger-lint.sh" "$KIT/hooks/_hook_env.sh" "$KIT/hooks/transcript_tail.py" "$LAB_OW/.claude/hooks/"
python3 -c "
import sys
open(sys.argv[1],'w',encoding='utf-8').write(
    '# L\n_session: OWNER-1 (Manager, Desktop)_\n\n## TASK\n' + 'x'*9000 + '\n')" \
  "$LAB_OW/.claude/session-ledger.md"
_lint_for() {   # $1 = session id -> the warning text, or empty
  (cd "$LAB_OW" && rm -f .claude/.ledger-lint-state && printf '{"session_id":"%s"}' "$1" \
    | bash .claude/hooks/ledger-lint.sh 2>/dev/null) \
    | python3 -c 'import json,sys
try: sys.stdout.write(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])
except Exception: pass' 2>/dev/null
}
OW_PROBLEMS=""
OWN="$(_lint_for OWNER-1)"
case "$OWN" in
  *"over its limits"*) ;; *) OW_PROBLEMS="$OW_PROBLEMS,the-owner-gets-no-size-warning-at-all" ;;
esac
case "$OWN" in
  *"REMOVING content"*) ;; *) OW_PROBLEMS="$OW_PROBLEMS,the-owner-is-not-told-to-trim" ;;
esac
FOREIGN_OUT="$(_lint_for OTHER-2)"
case "$FOREIGN_OUT" in
  *"over its limits"*) ;; *) OW_PROBLEMS="$OW_PROBLEMS,a-foreign-stamp-silences-the-check-entirely" ;;
esac
case "$FOREIGN_OUT" in
  *"REMOVING content"*) OW_PROBLEMS="$OW_PROBLEMS,a-foreign-ledger-is-still-told-to-be-trimmed" ;;
esac
case "$FOREIGN_OUT" in
  *"another session"*) ;; *) OW_PROBLEMS="$OW_PROBLEMS,the-foreign-case-is-not-explained" ;;
esac
# No id on either side means nothing can be attributed, and the check must not go quiet for it.
case "$(_lint_for '')" in
  *"REMOVING content"*) ;; *) OW_PROBLEMS="$OW_PROBLEMS,no-id-turns-the-check-off" ;;
esac
[ -z "$OW_PROBLEMS" ] && ok "the size warning reaches the owner, and asks a stranger to settle ownership first" \
  || bad "the lint misjudges who owns the ledger" "${OW_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "hooks: the checkpoint fires itself before the guardrail has to block"
# The PreCompact guardrail can only ever say no, and only to the user: PreCompact output
# never reaches the model, so by compaction time nothing can still be prepared. The Stop
# hook can, because there the model still has a turn. Measured here: silent until real work
# piled up, one nudge, then silent again until the next stretch.
LAB9="$TMP/lab9"; mkdir -p "$LAB9/.claude/hooks"
cp "$KIT/hooks/ledger-lint.sh" "$KIT/hooks/_hook_env.sh" "$KIT/hooks/transcript_tail.py" "$LAB9/.claude/hooks/"
printf '# L\n\n## TASK\nsmall and healthy\n' > "$LAB9/.claude/session-ledger.md"
TRANSCRIPT="$LAB9/transcript.jsonl"
python3 -c "import sys;open(sys.argv[1],'w').write('x'*10000)" "$TRANSCRIPT"
_nudge() {
  OUT="$(cd "$LAB9" && printf '{"transcript_path":"%s"}' "$TRANSCRIPT" \
    | SESSION_LEDGER_CHECKPOINT_TRIGGER=on SESSION_LEDGER_CHECKPOINT_TRIGGER_KB=50 \
      bash .claude/hooks/ledger-lint.sh 2>/dev/null)"
  case "$OUT" in *"checkpoint is overdue"*) echo yes ;; *) echo no ;; esac
}
_grow() { python3 -c "import sys;open(sys.argv[1],'a').write('y'*int(sys.argv[2]))" "$TRANSCRIPT" "$1"; }
FIRST="$(_nudge)"          # takes the baseline
_grow 20000; SMALL="$(_nudge)"
_grow 60000; FIRED="$(_nudge)"
AGAIN="$(_nudge)"
[ "$FIRST" = "no" ] && [ "$SMALL" = "no" ] && ok "no nudge before real work has piled up" \
                                           || bad "nudge fires too eagerly" "first=$FIRST small=$SMALL"
[ "$FIRED" = "yes" ] && ok "past the threshold the checkpoint is triggered once" \
                     || bad "nudge never fires" "the guardrail is left as the only mechanism"
[ "$AGAIN" = "no" ] && ok "it does not repeat on the next turn" \
                    || bad "nudge repeats" "a self-firing checkpoint every turn is worse than a late one"
# The default is the assertion here. A self-firing checkpoint interrupts work nobody asked
# to interrupt, so it must stay silent unless someone opts in. Threshold set to 1 KB, which
# every transcript passes: if the default were on, this would nudge.
OFF="$(cd "$LAB9" && printf '{"transcript_path":"%s"}' "$TRANSCRIPT" \
  | SESSION_LEDGER_CHECKPOINT_TRIGGER_KB=1 bash .claude/hooks/ledger-lint.sh 2>/dev/null)"
case "$OFF" in *"checkpoint is overdue"*) bad "self-firing checkpoint is on by default" "it nudged without an opt-in" ;;
               *) ok "the checkpoint never fires itself unless asked to" ;; esac

# Every session writes its own transcript, so a baseline carried over from the previous
# one is compared against a file that starts small again. Measured before the fix: the
# growth came out negative for the rest of the day and the nudge never fired again, which
# is the worst kind of defect, a mechanism that silently stops being one.
TRANSCRIPT="$LAB9/transcript-session-2.jsonl"
python3 -c "import sys;open(sys.argv[1],'w').write('x'*5000)" "$TRANSCRIPT"
NEW_FIRST="$(_nudge)"
_grow 80000
[ "$NEW_FIRST" = "no" ] && [ "$(_nudge)" = "yes" ] \
  && ok "a new session's transcript resets the baseline instead of muting the nudge" \
  || bad "nudge dies after the first session" "the baseline is still measured against the old transcript"

# ---------------------------------------------------------------------------
echo "hooks: the checkpoint also fires on how full the window is, not only on growth"
# THE SECOND AXIS, and the reason it is a second one rather than a replacement: the KB axis
# above measures work done since the last checkpoint, which is a proxy for "something
# happened". It says nothing about how much room is left. A session can do 400 KB of small
# turns at a fifth of the window, and it can sit at nine tenths having done almost nothing
# since the last pass.
#
# NO HOOK IS HANDED THE FILL LEVEL [measured 2026-10-03 against the shipped binary 2.1.278:
# the embedded hook documentation names a token count in exactly one place, the model-change
# notification (context_tokens), and a Stop payload does not carry it]. It is derivable from
# transcript_path, which every hook does get: the last usage block on an assistant line,
# input_tokens + cache_creation_input_tokens + cache_read_input_tokens. In a live session that
# came to 320062 tokens on claude-opus-5.
#
# THE WINDOW SIZE IS IN NEITHER THE TRANSCRIPT NOR THE PAYLOAD, which is why it is a knob and
# not a derivation, and why the nudge has to name its base: 320062 tokens is 160 percent of
# 200000 and 32 percent of 1000000, so the denominator decides the verdict completely.
LAB_PCT="$TMP/lab-pct"; rm -rf "$LAB_PCT"; mkdir -p "$LAB_PCT/.claude/hooks"
cp "$KIT/hooks/ledger-lint.sh" "$KIT/hooks/_hook_env.sh" "$KIT/hooks/transcript_tail.py" "$LAB_PCT/.claude/hooks/"
printf '# L\n\n## TASK\nsmall and healthy\n' > "$LAB_PCT/.claude/session-ledger.md"
PCT_TR="$LAB_PCT/transcript.jsonl"
PCT_STATE="$LAB_PCT/.claude/.checkpoint-trigger-state"
# LOADED ON PURPOSE, in the one way that matters to a reader of transcripts: the last
# assistant line is followed by a 400 KB tool result, which is an ordinary end to a real
# transcript (one file read). A parser that looks at a fixed tail window never sees the usage
# block in that case, and one that reads the whole file pays for it on every single turn.
_pct_transcript() {   # $1 = context tokens on the LAST assistant line
  python3 - "$PCT_TR" "$1" <<'PY'
import json, sys
path, total = sys.argv[1], int(sys.argv[2])
rows = [{"type": "user", "message": {"role": "user", "content": "start"}},
        # An earlier, much smaller usage block. Taking the first one, or the largest, is not
        # the same as taking the last, and only the last is the current fill level.
        {"type": "assistant", "message": {"role": "assistant", "usage": {
            "input_tokens": 3, "cache_creation_input_tokens": 100,
            "cache_read_input_tokens": 900, "output_tokens": 50}}},
        {"type": "assistant", "message": {"role": "assistant", "usage": {
            "input_tokens": 2, "cache_creation_input_tokens": 471,
            "cache_read_input_tokens": total - 473, "output_tokens": 925,
            # The real shape repeats the same keys inside iterations[], so a text scan for the
            # last input_tokens in the line lands in there instead of on the block itself.
            "iterations": [{"input_tokens": 999999, "cache_creation_input_tokens": 1,
                            "cache_read_input_tokens": 1, "output_tokens": 925}]}}}]
with open(path, "w", encoding="utf-8") as fh:
    for r in rows:
        fh.write(json.dumps(r) + "\n")
    fh.write(json.dumps({"type": "user", "message": {"role": "user", "content": [
        {"type": "tool_result", "content": "x" * 400000}]}}) + "\n")
PY
}
# THE PROBE MUST NOT INHERIT THE SUBJECT. This repository runs the kit on itself, so its own
# settings.json exports SESSION_LEDGER_CHECKPOINT_TRIGGER=off into every run of this suite
# [measured 2026-10-03: the gate traced as "off = on" under a hook whose default had been
# mutated to on]. Both new knobs are therefore cleared rather than set, so what is measured
# below is the SHIPPED default of 60 percent of 200000 tokens and not a value typed here.
_pct_env() { env -u SESSION_LEDGER_CHECKPOINT_TRIGGER_PCT -u SESSION_LEDGER_CONTEXT_TOKENS \
  SESSION_LEDGER_CHECKPOINT_TRIGGER=on SESSION_LEDGER_CHECKPOINT_TRIGGER_KB=1000000 "$@"; }
# TRIGGER_KB sits at 1000000 in every run below, so the KB axis can never be the one
# speaking here and the two axes are measured apart.
_pct_say() {   # the text delivered to the model, through the channel it really uses
  (cd "$LAB_PCT" && printf '{"transcript_path":"%s"}' "$PCT_TR" \
    | _pct_env bash .claude/hooks/ledger-lint.sh 2>/dev/null) \
    | python3 -c 'import json,sys
try: sys.stdout.write(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])
except Exception: pass' 2>/dev/null
}
_pct_fired() { case "$(_pct_say)" in *"context at"*) echo yes ;; *) echo no ;; esac; }

# THE SILENT SIDE FIRST, both halves of it. A nudge at 50 percent is one nobody keeps switched
# on, and an axis that ships on is the sensory overload the whole trigger was switched off for.
# The second half had nothing measuring it: the existing default-off assertion runs against a
# transcript with no usage block, so it stays green with this axis wired on by default.
_pct_transcript 100000          # 50 percent of the default 200000
PCT_SILENT=""
# NO WARM-UP RUN HERE, and that was a defect in this probe before it was measured: one
# discarded run to take the KB baseline also spends the single nudge a cycle allows, so a
# wrong threshold fired into the discarded output and the measured run came back silent from
# the anti-loop. With no state file the one nudge is unspent, which is the only state in
# which silence means the threshold and not the rate limit.
rm -f "$PCT_STATE"
[ "$(_pct_fired)" = "no" ] || PCT_SILENT="$PCT_SILENT,fires-at-half-a-window"
[ "$(_pct_fired)" = "no" ] || PCT_SILENT="$PCT_SILENT,fires-at-half-a-window-one-turn-later"
_pct_transcript 199000          # a window all but full, and still no opt-in
case "$(cd "$LAB_PCT" && printf '{"transcript_path":"%s"}' "$PCT_TR" \
  | env -u SESSION_LEDGER_CHECKPOINT_TRIGGER SESSION_LEDGER_CHECKPOINT_TRIGGER_KB=1000000 \
        SESSION_LEDGER_CHECKPOINT_TRIGGER_PCT=1 SESSION_LEDGER_CONTEXT_TOKENS=200000 \
    bash .claude/hooks/ledger-lint.sh 2>/dev/null)" in
  *"context at"*) PCT_SILENT="$PCT_SILENT,fires-without-an-opt-in" ;;
esac
[ -z "$PCT_SILENT" ] && ok "half a window is not an overdue checkpoint, and a full one needs the opt-in" \
  || bad "the context axis speaks where it must not" "${PCT_SILENT#,}"

# Over the threshold, the nudge, and it has to carry the base along with the percentage.
_pct_transcript 122000
PCT_PROBLEMS=""
# THE DENOMINATOR DECIDES, and it is measured before anything has fired: the same 122000
# tokens are 61 percent of 200000 and 12 percent of 1000000. This run has to come first, or
# the anti-loop below would be the reason for the silence instead of the window size.
case "$(cd "$LAB_PCT" && printf '{"transcript_path":"%s"}' "$PCT_TR" \
  | env SESSION_LEDGER_CHECKPOINT_TRIGGER=on SESSION_LEDGER_CHECKPOINT_TRIGGER_KB=1000000 \
        SESSION_LEDGER_CONTEXT_TOKENS=1000000 bash .claude/hooks/ledger-lint.sh 2>/dev/null)" in
  *"context at"*) PCT_PROBLEMS="$PCT_PROBLEMS,a-window-five-times-larger-nudges-the-same" ;;
esac
PCT_OVER="$(_pct_say)"
case "$PCT_OVER" in *"61 percent"*) ;; *) PCT_PROBLEMS="$PCT_PROBLEMS,no-percentage" ;; esac
case "$PCT_OVER" in *"200000 tokens"*) ;; *) PCT_PROBLEMS="$PCT_PROBLEMS,the-percentage-has-no-base" ;; esac
case "$PCT_OVER" in *"122000"*) ;; *) PCT_PROBLEMS="$PCT_PROBLEMS,does-not-say-what-was-counted" ;; esac
case "$PCT_OVER" in *"checkpoint"*) ;; *) PCT_PROBLEMS="$PCT_PROBLEMS,never-asks-for-the-pass" ;; esac
[ -z "$PCT_PROBLEMS" ] && ok "a filled window nudges, naming the percentage and its base" \
  || bad "the context axis is silent or unreadable" "${PCT_PROBLEMS#,}"

# ANTI-LOOP. A percentage is a LEVEL, not a growth, so from the turn it is crossed it stays
# crossed until a compaction. Unguarded it would ask for a checkpoint in every single turn,
# which is the one failure the KB axis was built to avoid.
PCT_REPEAT="$(_pct_fired)"
[ "$PCT_REPEAT" = "no" ] && ok "a level that stays crossed does not nudge twice in one cycle" \
  || bad "the context axis repeats" "a nudge on every turn is worse than a late checkpoint"

# AND A CHECKPOINT MUST NOT ARM IT AGAIN, which is the opposite of what stood here for one
# release. A checkpoint writes files, it does not empty the window: the level it was asked for
# is still there one turn later. Arming on the marker therefore asked again in the very next
# turn, and again after that one, six requests in six turns, until a compaction. The old
# assertion pinned that loop as the intended behaviour. The level decides now, not the marker.
: > "$LAB_PCT/.claude/.checkpoint-ready"
PCT_AFTER="$(_pct_fired)"
[ "$PCT_AFTER" = "no" ] && ok "a checkpoint at a level that stays high does not ask for the next one" \
  || bad "the context axis loops" "the marker moved, the window did not, and it asked again"

# THE CYCLE, driven the way a session drives it: one state per session, a level that climbs,
# a checkpoint that writes one marker or both, a compaction that drops the level. TRIGGER_KB is
# "off" throughout, which is also the assertion that it switches off ONE axis: it used to
# return before the other one was ever looked at.
LAB_CYC="$TMP/lab-cycle"; rm -rf "$LAB_CYC"
_cyc_lab() {   # $1 = name, a fresh project
  CYC="$LAB_CYC/$1"; mkdir -p "$CYC/.claude/hooks"; cp "$KIT/hooks/ledger-lint.sh" "$KIT/hooks/_hook_env.sh" "$KIT/hooks/transcript_tail.py" "$CYC/.claude/hooks/"
  CYC_T=0
}
_cyc_at() {    # $1 = session, $2 = level, $3.. = extra env; prints yes or no
  _c_sid="$1"; _c_lvl="$2"; shift 2
  printf '{"type":"assistant","message":{"usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":%s}}}\n' \
    "$_c_lvl" >> "$CYC/$_c_sid.jsonl"
  case "$(cd "$CYC" && printf '{"session_id":"%s","transcript_path":"%s"}' "$_c_sid" "$CYC/$_c_sid.jsonl" \
    | env -u SESSION_LEDGER_CHECKPOINT_TRIGGER_PCT -u SESSION_LEDGER_CONTEXT_TOKENS \
          -u SESSION_LEDGER_CHECKPOINT_STEP_TOKENS -u SESSION_LEDGER_FILE \
          SESSION_LEDGER_CHECKPOINT_TRIGGER=on SESSION_LEDGER_CHECKPOINT_TRIGGER_KB=off \
          SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS=460000 "$@" \
      bash .claude/hooks/ledger-lint.sh 2>/dev/null)" in
    *"context at"*) echo yes ;; *) echo no ;; esac
}
_cyc_mark() {  # $1.. = marker names, each with a time of its own so an mtime really moves
  for _c_m in "$@"; do CYC_T=$((CYC_T + 1))
    touch -t "$(printf '2026010112%02d.00' "$CYC_T")" "$CYC/.claude/$_c_m"; done
}

# Both ways a checkpoint is known to sign off: the shipped skill writes the session marker, and
# adopted copies write the shared one as well.
CYC_PROBLEMS=""
for CYC_KIND in session both; do
  _cyc_lab "$CYC_KIND"
  [ "$(_cyc_at s1 459000)" = "no" ] || CYC_PROBLEMS="$CYC_PROBLEMS,$CYC_KIND:asks-below-the-threshold"
  CYC_SEQ=""; CYC_LVL=461000
  for _ in 1 2 3 4 5 6; do
    CYC_R="$(_cyc_at s1 "$CYC_LVL")"; CYC_SEQ="$CYC_SEQ$CYC_R "
    if [ "$CYC_R" = "yes" ]; then
      case "$CYC_KIND" in session) _cyc_mark .checkpoint-ready.s1 ;;
                          both) _cyc_mark .checkpoint-ready.s1 .checkpoint-ready ;; esac
    fi
    CYC_LVL=$((CYC_LVL + 10000))
  done
  [ "$CYC_SEQ" = "yes no no no no no " ] || CYC_PROBLEMS="$CYC_PROBLEMS,$CYC_KIND:six-turns-gave:$(printf '%s' "$CYC_SEQ" | tr ' ' '-')"
  # THE COUNTER-DIRECTION: silence after a checkpoint is only right for a while. 90000 further
  # tokens are a new stretch of work, and so is the climb after a compaction.
  [ "$(_cyc_at s1 552000)" = "yes" ] || CYC_PROBLEMS="$CYC_PROBLEMS,$CYC_KIND:90000-more-tokens-and-not-a-word"
  [ "$(_cyc_at s1 84000)" = "no" ] || CYC_PROBLEMS="$CYC_PROBLEMS,$CYC_KIND:asks-right-after-a-compaction"
  [ "$(_cyc_at s1 461000)" = "yes" ] || CYC_PROBLEMS="$CYC_PROBLEMS,$CYC_KIND:never-asks-again-after-a-compaction"
done
[ -z "$CYC_PROBLEMS" ] && ok "one request per stretch: not per checkpoint, again after 90000 tokens and after a compaction" \
  || bad "the checkpoint cycle loops or goes quiet for good" "${CYC_PROBLEMS#,}"

# TWO SESSIONS IN ONE DIRECTORY. With one state file for both, the small one replaced the big
# one's record at every turn end and the big one asked every time. And an id that is not a
# plain name must never become a path.
CYC_PROBLEMS=""
_cyc_lab two
CYC_SEQ=""
for CYC_LVL in 461000 462000 463000 464000; do
  CYC_SEQ="$CYC_SEQ$(_cyc_at big "$CYC_LVL") "; _cyc_at small 20000 >/dev/null
done
[ "$CYC_SEQ" = "yes no no no " ] || CYC_PROBLEMS="$CYC_PROBLEMS,a-second-session-rearms-the-first:$(printf '%s' "$CYC_SEQ" | tr ' ' '-')"
_cyc_lab escape; mkdir -p "$CYC/x"; cp "$LAB_CYC/two/big.jsonl" "$CYC/t.jsonl"
(cd "$CYC" && printf '{"session_id":"/../../x/out","transcript_path":"%s"}' "$CYC/t.jsonl" \
  | SESSION_LEDGER_CHECKPOINT_TRIGGER=on bash .claude/hooks/ledger-lint.sh >/dev/null 2>&1)
[ -z "$(ls "$CYC/x")" ] || CYC_PROBLEMS="$CYC_PROBLEMS,an-id-with-slashes-left-the-directory"
[ -f "$CYC/.claude/.checkpoint-trigger-state" ] || CYC_PROBLEMS="$CYC_PROBLEMS,an-unusable-id-has-no-state-at-all"
[ -z "$CYC_PROBLEMS" ] && ok "each session keeps its own record, and only a plain id becomes a file name" \
  || bad "the trigger state is shared or escapes" "${CYC_PROBLEMS#,}"

# WHAT A LEVEL DOES BESIDES CLIMBING, each measured in a real transcript of 13897 assistant
# lines: 16 of them carried a usage block of zeros (an API error, for one), and the level
# slipped by 3000 to 14000 tokens without any compaction. Neither is an emptied window. The
# third case is a compaction that lands ABOVE the threshold, which a low threshold produces:
# compared against the old record alone it stays silent until the window is fuller than ever.
CYC_PROBLEMS=""
_cyc_lab wobble
CYC_SEQ="$(_cyc_at s1 461000) "
_cyc_at s1 0 >/dev/null;       CYC_SEQ="$CYC_SEQ$(_cyc_at s1 463000) "
_cyc_at s1 457000 >/dev/null;  CYC_SEQ="$CYC_SEQ$(_cyc_at s1 464000) "
[ "$CYC_SEQ" = "yes no no " ] || CYC_PROBLEMS="$CYC_PROBLEMS,an-empty-usage-block-or-a-small-dip-rearms-it:$(printf '%s' "$CYC_SEQ" | tr ' ' '-')"
_cyc_lab high
CYC_LOW="SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS=120000"
CYC_SEQ="$(_cyc_at s1 500000 $CYC_LOW) $(_cyc_at s1 130000 $CYC_LOW) $(_cyc_at s1 215000 $CYC_LOW) $(_cyc_at s1 221000 $CYC_LOW)"
[ "$CYC_SEQ" = "yes no no yes" ] || CYC_PROBLEMS="$CYC_PROBLEMS,a-compaction-above-the-threshold:$(printf '%s' "$CYC_SEQ" | tr ' ' '-')"
[ -z "$CYC_PROBLEMS" ] && ok "an empty usage block and a small dip are not a compaction, one above the threshold is" \
  || bad "the level is misread" "${CYC_PROBLEMS#,}"

# THE THRESHOLD AS A NUMBER OF TOKENS. The percentage needs a declared window and ships
# declaring 200000, so on a window of a million it asks at 120000. A token count has no
# denominator to get wrong. It wins over the percentage, the spacing is a knob of its own, and
# a value that is not a number must be reported rather than swallowed.
CYC_PROBLEMS=""
_cyc_lab tokens
[ "$(_cyc_at s1 300000)" = "no" ] || CYC_PROBLEMS="$CYC_PROBLEMS,the-percentage-still-decides"
CYC_SEQ="$(_cyc_at s1 470000 SESSION_LEDGER_CHECKPOINT_STEP_TOKENS=20000) $(_cyc_at s1 489000 SESSION_LEDGER_CHECKPOINT_STEP_TOKENS=20000) $(_cyc_at s1 491000 SESSION_LEDGER_CHECKPOINT_STEP_TOKENS=20000)"
[ "$CYC_SEQ" = "yes no yes" ] || CYC_PROBLEMS="$CYC_PROBLEMS,the-spacing-knob:$(printf '%s' "$CYC_SEQ" | tr ' ' '-')"
_cyc_lab typo
[ "$(_cyc_at s1 125000 SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS=460k)" = "yes" ] || CYC_PROBLEMS="$CYC_PROBLEMS,an-unreadable-number-mutes-the-axis"
grep -q "460k" "$CYC/.claude/log/session-ledger-hook.log" 2>/dev/null || CYC_PROBLEMS="$CYC_PROBLEMS,an-unreadable-number-is-not-logged"
[ -z "$CYC_PROBLEMS" ] && ok "the threshold can be a token count, and it needs no window size" \
  || bad "the absolute threshold does not hold" "${CYC_PROBLEMS#,}"

# THE KB AXIS READS THE SAME MARKER THE GUARD READS: this session's own where it exists. Its
# baseline used to follow the shared marker alone, so the checkpoint this kit ships, which
# writes the session one, did not reset it, and a stranger's shared marker did.
CYC_PROBLEMS=""
_cyc_lab kb
_cyc_kb() { case "$(cd "$CYC" && printf '{"session_id":"s1","transcript_path":"%s"}' "$CYC/s1.jsonl" \
  | env SESSION_LEDGER_CHECKPOINT_TRIGGER=on SESSION_LEDGER_CHECKPOINT_TRIGGER_KB=50 \
        SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS=99999999 bash .claude/hooks/ledger-lint.sh 2>/dev/null)" in
  *"KB of transcript"*) echo yes ;; *) echo no ;; esac; }
_cyc_grow() { python3 -c "import sys;open(sys.argv[1],'a').write('y'*int(sys.argv[2]))" "$CYC/s1.jsonl" "$1"; }
_cyc_grow 1000; _cyc_kb >/dev/null
_cyc_grow 40000; _cyc_mark .checkpoint-ready.s1; _cyc_kb >/dev/null
_cyc_grow 20000; [ "$(_cyc_kb)" = "no" ] || CYC_PROBLEMS="$CYC_PROBLEMS,a-checkpoint-of-this-session-does-not-count"
_cyc_mark .checkpoint-ready
_cyc_grow 40000; [ "$(_cyc_kb)" = "yes" ] || CYC_PROBLEMS="$CYC_PROBLEMS,a-strangers-marker-resets-the-count"
[ -z "$CYC_PROBLEMS" ] && ok "transcript growth is counted from this session's checkpoint, not from somebody else's" \
  || bad "the KB axis follows the wrong marker" "${CYC_PROBLEMS#,}"

# The state is per session now, so somebody has to collect it. Same rule as the markers beside
# it: old ones go, the current session's stays.
_cyc_lab reap; cp "$KIT/hooks/session-start-prime.sh" "$CYC/.claude/hooks/"
for CYC_S in old s1; do : > "$CYC/.claude/.checkpoint-trigger-state.$CYC_S"; touch -t 202001010000 "$CYC/.claude/.checkpoint-trigger-state.$CYC_S"; done
: > "$CYC/.claude/.checkpoint-trigger-state.fresh"
(cd "$CYC" && printf '{"source":"startup","session_id":"s1"}' | SESSION_LEDGER_KIT_INTEGRITY=off bash .claude/hooks/session-start-prime.sh >/dev/null 2>&1)
CYC_LEFT="$(cd "$CYC/.claude" && ls -A | grep '^\.checkpoint-trigger-state' | tr '\n' ' ')"
[ "$CYC_LEFT" = ".checkpoint-trigger-state.fresh .checkpoint-trigger-state.s1 " ] \
  && ok "old trigger states are collected, the current session's is not" \
  || bad "trigger states pile up or a live one is deleted" "left: $CYC_LEFT"

# THE TRANSITION. A state file written before this release has exactly three lines, and a
# session that upgrades mid-flight brings one along. Derived rather than typed: take the file
# this hook just wrote and cut the fourth line off, which is precisely that shape.
sed -n '1,3p' "$PCT_STATE" > "$LAB_PCT/legacy" 2>/dev/null
cp "$LAB_PCT/legacy" "$PCT_STATE"
OLD_PROBLEMS=""
[ "$(wc -l <"$LAB_PCT/legacy" | tr -d ' ')" = "3" ] || OLD_PROBLEMS="$OLD_PROBLEMS,the-fixture-is-not-three-lines"
OLD_RC=0
OLD_OUT="$(_pct_say)" || OLD_RC=$?
[ "$OLD_RC" = "0" ] || OLD_PROBLEMS="$OLD_PROBLEMS,an-old-state-file-breaks-the-hook"
case "$OLD_OUT" in *"context at"*) ;; *) OLD_PROBLEMS="$OLD_PROBLEMS,the-nudge-never-reaches-an-upgraded-session" ;; esac
case "$(_pct_fired)" in no) ;; *) OLD_PROBLEMS="$OLD_PROBLEMS,an-old-state-file-nudges-every-turn" ;; esac
[ -z "$OLD_PROBLEMS" ] && ok "a three-line state file from before this release nudges once, not twice" \
  || bad "the upgrade path is broken or loops" "${OLD_PROBLEMS#,}"

# DEGRADATION, and the honest kind: the token total needs a JSON parser, the KB axis does not.
# Without python3 the context axis has to step aside and SAY SO in the hook log, while the
# axis that still works keeps working. The fake python3 EXISTS and fails, which is the harder
# case: a presence check on PATH waves it through and every extraction then returns nothing.
LAB_NOPY="$TMP/lab-pct-nopy"; rm -rf "$LAB_NOPY"; mkdir -p "$LAB_NOPY/.claude/hooks" "$LAB_NOPY/fakebin"
cp "$KIT/hooks/ledger-lint.sh" "$KIT/hooks/_hook_env.sh" "$KIT/hooks/transcript_tail.py" "$LAB_NOPY/.claude/hooks/"
printf '#!/bin/sh\nexit 127\n' > "$LAB_NOPY/fakebin/python3"; chmod +x "$LAB_NOPY/fakebin/python3"
NOPY_TR="$LAB_NOPY/transcript.jsonl"
cp "$PCT_TR" "$NOPY_TR"    # 122000 tokens, and a 1 percent threshold below: it would fire
_nopy_run() {
  (cd "$LAB_NOPY" && printf '{"transcript_path":"%s"}' "$NOPY_TR" \
    | env PATH="$LAB_NOPY/fakebin:$PATH" SESSION_LEDGER_CHECKPOINT_TRIGGER=on \
          SESSION_LEDGER_CHECKPOINT_TRIGGER_KB=50 SESSION_LEDGER_CHECKPOINT_TRIGGER_PCT=1 \
          SESSION_LEDGER_CONTEXT_TOKENS=200000 \
      bash .claude/hooks/ledger-lint.sh 2>/dev/null)
}
NOPY_PROBLEMS=""
_nopy_run >/dev/null       # takes the baseline, with the real python3 already out of reach
python3 -c "import sys;open(sys.argv[1],'a').write('z'*80000)" "$NOPY_TR"
NOPY_RC=0
NOPY_OUT="$(_nopy_run)" || NOPY_RC=$?
[ "$NOPY_RC" = "0" ] || NOPY_PROBLEMS="$NOPY_PROBLEMS,the-hook-fails-without-a-parser"
case "$NOPY_OUT" in *"KB of transcript"*) ;; *) NOPY_PROBLEMS="$NOPY_PROBLEMS,the-axis-that-needs-no-parser-died-too" ;; esac
case "$NOPY_OUT" in *"context at"*) NOPY_PROBLEMS="$NOPY_PROBLEMS,it-reports-a-fill-level-it-cannot-have-read" ;; esac
grep -q "context axis skipped" "$LAB_NOPY/.claude/log/session-ledger-hook.log" 2>/dev/null \
  || NOPY_PROBLEMS="$NOPY_PROBLEMS,the-skip-is-not-written-down-anywhere"
[ -z "$NOPY_PROBLEMS" ] && ok "without a parser the context axis steps aside and logs it, the KB axis runs on" \
  || bad "degradation takes the working axis with it" "${NOPY_PROBLEMS#,}"

# NO STATE, NO NUDGE, AND NOT A WORD ON STDERR. The rate limit for both axes hangs on one
# write, so an unwritable state file has to mean silence rather than a nudge in every turn.
# That half was already true. The other half was not: `printf ... >"$FILE" 2>/dev/null`
# suppresses printf's stderr, and "Is a directory" is not printf's. The SHELL reports a failed
# redirection, before printf runs, to the stderr of the enclosing command, so the one channel
# this whole hook is built to stay out of got a line whenever the write failed. Measured
# against a state path occupied by a directory, which is the case the lint already covers one
# file over, and the refactor that gave both axes a single write site would otherwise have
# doubled it.
LAB_NW="$TMP/lab-nowrite"; rm -rf "$LAB_NW"
mkdir -p "$LAB_NW/.claude/hooks" "$LAB_NW/.claude/.checkpoint-trigger-state"
cp "$KIT/hooks/ledger-lint.sh" "$KIT/hooks/_hook_env.sh" "$KIT/hooks/transcript_tail.py" "$LAB_NW/.claude/hooks/"
printf '# L\n\n## TASK\nsmall and healthy\n' > "$LAB_NW/.claude/session-ledger.md"
cp "$PCT_TR" "$LAB_NW/transcript.jsonl"   # 122000 tokens: past the threshold, so it wants to fire
NW_ERR="$LAB_NW/stderr"
NW_RC=0
NW_OUT="$(cd "$LAB_NW" && printf '{"transcript_path":"%s"}' "$LAB_NW/transcript.jsonl" \
  | _pct_env bash .claude/hooks/ledger-lint.sh 2>"$NW_ERR")" || NW_RC=$?
NW_PROBLEMS=""
[ "$NW_RC" = "0" ] || NW_PROBLEMS="$NW_PROBLEMS,the-hook-fails-on-an-unwritable-state"
[ -s "$NW_ERR" ] && NW_PROBLEMS="$NW_PROBLEMS,writes-to-stderr:$(head -1 "$NW_ERR" | tr -d ' ,')"
case "$NW_OUT" in
  *"context at"*) NW_PROBLEMS="$NW_PROBLEMS,nudges-with-a-rate-limit-it-cannot-keep" ;;
esac
grep -q "suppressed (state not writable)" "$LAB_NW/.claude/log/session-ledger-hook.log" 2>/dev/null \
  || NW_PROBLEMS="$NW_PROBLEMS,the-suppression-is-not-written-down"
[ -z "$NW_PROBLEMS" ] && ok "an unwritable state file silences the nudge quietly, stderr included" \
  || bad "the write path is loud or unguarded" "${NW_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "hooks: a hand is not the session it works for"
# Hooks from a plugin or a settings file also run inside subagents, and the input then carries
# `agent_id` beside the session's own id [documentation, not measured here: Claude Code hooks
# reference, "common input fields", read 2026-12-22]. A hand that is handed the ledger reads
# somebody else's task as its own, and one that is asked for a checkpoint writes the
# session's files from a context that never saw the session.
#
# THE LIST IS THE WIRING, not a list typed here: every command in hooks.json is driven with the
# event it is wired to, in a project where it has something to say. The session has to hear it,
# and so does a session started with --agent, which carries `agent_type` and no `agent_id`,
# and one whose payload merely mentions the word further down. The hand gets silence, exit 0,
# and a project in which not one byte changed.
#
# ONE EXCEPTION, by event and with its reason: a PreToolUse guard has nothing to say to a session,
# it protects a file, and a hand can clear that file away as well. So it has to give the hand the
# very answer it gives the session, and still leave no byte behind.
HAND_RES="$(python3 - "$KIT" "$TMP/lab-hand" <<'PY'
import json, os, re, subprocess, sys
kit, base = sys.argv[1:]
wired = []
for event, groups in json.load(open(os.path.join(kit, "hooks/hooks.json")))["hooks"].items():
    for group in groups:
        for hook in group["hooks"]:
            wired.append((event, group.get("matcher", "*").split("|")[0],
                          re.search(r"([\w-]+\.sh)", hook["command"]).group(1)))
turn = [{"type": "user", "message": {"content": "go"}},
        {"type": "attachment", "attachment": {"type": "plan_mode_exit"}},
        {"type": "assistant", "message": {"content": [
            {"type": "tool_use", "id": "w1", "name": "Write", "input": {"file_path": "/x/a"}}],
            "usage": {"input_tokens": 500000}}},
        {"type": "user", "toolDenialKind": "permission-rule", "message": {"content": [
            {"type": "tool_result", "tool_use_id": "w1", "is_error": True, "content": "no"}]}},
        {"type": "assistant", "message": {"content": [
            {"type": "text", "text": "This is your call:\n- keep the old name\n- take the new one\n"}],
            "usage": {"input_tokens": 500000}}}]
env = {k: v for k, v in os.environ.items() if not k.startswith(("SESSION_LEDGER_", "CLAUDE_"))}
env.update(SESSION_LEDGER_CHECKPOINT_TRIGGER="on", SESSION_LEDGER_KIT_INTEGRITY="off")
def tree(root):
    return {os.path.join(d, f): open(os.path.join(d, f), "rb").read()
            for d, _, files in os.walk(root) for f in files}
def drive(event, matcher, script, name, extra):
    lab = os.path.join(base, script + "-" + matcher.strip("*") + "-" + name)
    os.makedirs(os.path.join(lab, ".claude"))
    guards = event == "PreToolUse"
    open(os.path.join(lab, ".claude/session-ledger.md"), "w").write(
        "# L\n_session: %s_\n\n## TASK\nLEDGER-OF-THE-SESSION\n\n## NEXT\nstep\n" % ("other" if guards else "s1"))
    path = os.path.join(lab, "t.jsonl")
    open(path, "w").write("".join(json.dumps(r) + "\n" for r in turn))
    data = {"session_id": "s1", "transcript_path": path, "cwd": lab, "hook_event_name": event,
            "source": matcher, "trigger": matcher, "prompt": "prepare for compact"}
    if guards: data.update(tool_name=matcher, tool_input={"file_path": lab + "/.claude/session-ledger.md"})
    data.update(extra)
    before = tree(lab)
    run = subprocess.run(["bash", os.path.join(kit, "hooks", script)], cwd=lab,
                         env=dict(env, SESSION_LEDGER_FOREIGN="readonly") if guards else env,
                         input=json.dumps(data), capture_output=True, text=True)
    return bool((run.stdout + run.stderr).strip()), run.returncode, tree(lab) != before
problems = []
for event, matcher, script in wired:
    tag = script + "@" + matcher
    for name, extra in (("session", {}), ("agent-flag", {"agent_type": "manager"}),
                        ("mention", {"background_tasks": [{"id": "1", "agent_id": "a1"}]})):
        spoke, code, wrote = drive(event, matcher, script, name, extra)
        if not spoke: problems.append(tag + ":silent-for-" + name)
    spoke, code, wrote = drive(event, matcher, script, "hand",
                               {"agent_id": "agent-1", "agent_type": "Explore"})
    if event == "PreToolUse":
        if code != 2: problems.append(tag + ":a-hand-gets-through")
    else:
        if spoke: problems.append(tag + ":speaks-to-a-hand")
        if code: problems.append(tag + ":exit-%d-for-a-hand" % code)
    if wrote: problems.append(tag + ":writes-for-a-hand")
print("%d wired %s" % (len(wired), ",".join(problems)))
PY
)"
case "$HAND_RES" in
  [1-9]*" wired ") ok "every wired hook speaks to the session and leaves a hand alone" ;;
  *) bad "a hand is treated as the session" "$HAND_RES" ;;
esac

# ---------------------------------------------------------------------------
echo "hooks: a compaction is told what is still open, and an automatic one is never refused"
# What a PreCompact hook prints on exit 0 becomes instructions for the summary, and the matcher
# `auto` covers the auto-compact window and idle compaction [documentation, not measured here:
# Claude Code hooks reference, "PreCompact output" and "PreCompact", read 2026-12-22]. This kit
# said the opposite in three places and was wired to `manual` alone, so the summary was written
# by something that had never heard of the ledger. What is measured below is this side of the
# contract: what is printed, when, how much of it, and that `auto` always passes.
LAB_ST="$TMP/lab-steer"; rm -rf "$LAB_ST"
_st_lab() {   # $1 = name, $2 = owner of the ledger; a filled ledger with DECIDED first and large
  ST="$LAB_ST/$1"; mkdir -p "$ST/.claude"
  python3 - "$ST/.claude/session-ledger.md" "$2" <<'PY'
import sys
path, owner = sys.argv[1:]
open(path, "w", encoding="utf-8").write(
    "# Session Ledger\n_session: %s_\n\n## DECIDED\n- DECIDED-FIRST über Grün\n%s\n"
    "## VERIFIED\n- VERIFIED-FACT\n\n## OPEN (resume point)\n- OPEN-ITEM größer\n\n"
    "## NEXT\nNEXT-STEP\n\n## TASK\nTASK-LINE\n"
    % (owner, "".join("- decision %04d, taken over the other one\n" % n for n in range(1000))))
PY
}
_st_run() {   # $1 = trigger; prints stdout, leaves the exit code in $ST/rc and stderr in $ST/err
  (cd "$ST" && printf '{"session_id":"s1","trigger":"%s","custom_instructions":null}' "$1" \
    | env -u SESSION_LEDGER_FILE ${ST_ENV:-} bash "$KIT/hooks/precompact-guard.sh" 2>"$ST/err"; echo $? >"$ST/rc")
}
ST_PROBLEMS=""
_st_judge() {   # $1 = label, $2 = output: the three sections, the source, and nothing else
  for ST_W in NEXT-STEP "OPEN-ITEM größer" "DECIDED-FIRST über Grün" "stays open" ".claude/session-ledger.md"; do
    case "$2" in *"$ST_W"*) ;; *) ST_PROBLEMS="$ST_PROBLEMS,$1:lacks:$(printf '%s' "$ST_W" | tr ' ' '-')" ;; esac
  done
  case "$2" in *VERIFIED-FACT*) ST_PROBLEMS="$ST_PROBLEMS,$1:carries-a-section-nobody-asked-for" ;; esac
  ST_N="$(printf '%s' "$2" | wc -c | tr -d ' ')"
  [ "$ST_N" -le 8000 ] || ST_PROBLEMS="$ST_PROBLEMS,$1:$ST_N-bytes-against-a-cap-of-10000"
  [ "$(cat "$ST/rc")" = "0" ] || ST_PROBLEMS="$ST_PROBLEMS,$1:exit-$(cat "$ST/rc")"
}
_st_lab auto s1;                                        _st_judge auto "$(_st_run auto)"
_st_lab clocale s1; ST_ENV="LC_ALL=C LANG=C";           _st_judge c-locale "$(_st_run auto)"; ST_ENV=""
_st_lab manual s1; : > "$ST/.claude/.checkpoint-ready.s1"; _st_judge manual "$(_st_run manual)"
[ -z "$ST_PROBLEMS" ] && ok "NEXT, OPEN and DECIDED reach the summary, bounded, on a manual and an automatic compaction" \
  || bad "the summary is not told what is open" "${ST_PROBLEMS#,}"

# THE REFUSALS. A manual compaction without a checkpoint is still refused, and says nothing on
# the channel that would steer it. An automatic one passes in every state that would stop a
# manual one: no marker, a stale marker with newer work, an empty skeleton.
ST_PROBLEMS=""
_st_lab refused s1; ST_OUT="$(_st_run manual)"
[ "$(cat "$ST/rc")" = "2" ] && [ -s "$ST/err" ] || ST_PROBLEMS="$ST_PROBLEMS,an-unprepared-manual-compaction-passes"
[ "${#ST_OUT}" = "0" ] || ST_PROBLEMS="$ST_PROBLEMS,a-refusal-prints-instructions"
_st_lab stale s1; touch -t 202001010000 "$ST/.claude/.checkpoint-ready.s1"
_st_run manual >/dev/null; [ "$(cat "$ST/rc")" = "2" ] || ST_PROBLEMS="$ST_PROBLEMS,a-stale-manual-compaction-passes"
_st_run auto >/dev/null;   [ "$(cat "$ST/rc")" = "0" ] || ST_PROBLEMS="$ST_PROBLEMS,auto-refused-on-a-stale-marker"
_st_lab empty s1; : > "$ST/.claude/.checkpoint-ready.s1"
printf '# Session Ledger\n_session: s1_\n\n## TASK\n\n## NEXT\n\n## OPEN\n\n## DECIDED\n' > "$ST/.claude/session-ledger.md"
_st_run manual >/dev/null; [ "$(cat "$ST/rc")" = "2" ] || ST_PROBLEMS="$ST_PROBLEMS,an-empty-ledger-passes-by-hand"
ST_OUT="$(_st_run auto)";  [ "$(cat "$ST/rc")" = "0" ] || ST_PROBLEMS="$ST_PROBLEMS,auto-refused-on-an-empty-ledger"
[ "${#ST_OUT}" = "0" ] || ST_PROBLEMS="$ST_PROBLEMS,an-empty-ledger-gives-instructions"
[ -z "$ST_PROBLEMS" ] && ok "an unprepared manual compaction is refused as before, an automatic one never" \
  || bad "the guard refuses the wrong ones" "${ST_PROBLEMS#,}"

# SOMEBODY ELSE'S LEDGER steers nothing. Its open items are not this session's, and a summary
# told to carry them would plant a foreign task where no later check can see it.
_st_lab foreign s2; ST_OUT="$(_st_run auto)"
case "$ST_OUT" in
  *OPEN-ITEM*|*NEXT-STEP*) bad "a foreign ledger steers the summary" "signed by s2, handed to s1" ;;
  *) [ "$(cat "$ST/rc")" = "0" ] && ok "a ledger signed by another session steers nothing" \
       || bad "a foreign ledger refuses an automatic compaction" "exit $(cat "$ST/rc")" ;;
esac

ST_WIRE="$(python3 - "$KIT" <<'PY'
import json, os, sys
bad = []
for name in ("hooks/hooks.json", "settings-snippet.json"):
    groups = json.load(open(os.path.join(sys.argv[1], name)))["hooks"]["PreCompact"]
    have = {m for g in groups for m in g.get("matcher", "").split("|")
            if any("precompact-guard" in h["command"] for h in g["hooks"])}
    for want in ("manual", "auto"):
        if want not in have:
            bad.append(name + ":not-wired-to-" + want)
print(",".join(bad) if bad else "OK")
PY
)"
[ "$ST_WIRE" = "OK" ] && ok "both wirings cover the manual and the automatic compaction" \
  || bad "a compaction the hook never hears of" "$ST_WIRE"

# ---------------------------------------------------------------------------
echo "hooks: where the checkpoint asks for itself, an automatic compaction waits for it"
# Asked for at one level and compacted at another, a session either lost work to a summary nobody
# prepared or carried a finished checkpoint on for tens of thousands of tokens. Claude Code skips
# an automatic compaction a hook refuses, so the marker decides, and there is no second threshold.
GT="$TMP/lab-gate"; rm -rf "$GT"; mkdir -p "$GT/.claude"
printf '# Session Ledger\n_session: s1_\n\n## NEXT\nNEXT-STEP\n' > "$GT/.claude/session-ledger.md"
_gt_level() { printf '{"type":"assistant","message":{"usage":{"input_tokens":%s},"content":[]}}\n' "$1" > "$GT/t.jsonl"; }
_gt_at() {   # $1 = tokens, the rest = env: wait, through, or loud
  _gt_level "$1"; shift
  GT_OUT="$(cd "$GT" && printf '{"session_id":"s1","trigger":"auto","transcript_path":"%s"}' "$GT/${GT_FILE:-t.jsonl}" \
    | env SESSION_LEDGER_CHECKPOINT_TRIGGER=on SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS=550000 "$@" \
      bash "$KIT/hooks/precompact-guard.sh" 2>&1)"
  case "$?:${#GT_OUT}" in 2:0) echo wait ;; 0:*) echo through ;; *) echo loud ;; esac
}
GT_PROBLEMS=""
_gt_want() { [ "$2" = "$3" ] || GT_PROBLEMS="$GT_PROBLEMS,$1:$3"; }   # label, wanted, got
_gt_want no-checkpoint-yet        wait    "$(_gt_at 560000)"
: > "$GT/.claude/.checkpoint-ready.s2"
_gt_want somebody-elses-marker    wait    "$(_gt_at 560000)"
: > "$GT/.claude/.checkpoint-ready.s1"
_gt_want right-after-the-marker   through "$(_gt_at 560000)"
mv "$GT/.claude/session-ledger.md" "$GT/full.md"
: > "$GT/.claude/session-ledger.md"
_gt_want a-marker-over-no-byte     wait   "$(_gt_at 560000)"
printf '# Session Ledger\n_session: s1_\n\n## TASK\n\n## NEXT\n' > "$GT/.claude/session-ledger.md"
_gt_want a-marker-over-an-empty-one wait  "$(_gt_at 560000)"
mv "$GT/full.md" "$GT/.claude/session-ledger.md"
touch -t 202601010000 "$GT/.claude/.checkpoint-ready.s1"
_gt_want the-marker-of-last-time  wait    "$(_gt_at 560000)"
_gt_want room-for-a-late-one      wait    "$(_gt_at 732000)"
_gt_want the-safety-net           through "$(_gt_at 734000)"
_gt_want no-reading               through "$(GT_FILE=missing.jsonl _gt_at 560000)"
_gt_want the-switch-is-off        through "$(_gt_at 560000 SESSION_LEDGER_CHECKPOINT_TRIGGER=off)"
_gt_want a-smaller-window          through "$(_gt_at 168000)"
_gt_want default-on-a-200k-window through "$(_gt_at 167000 SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS=)"
_gt_level 560000; { cat "$GT/t.jsonl"; printf '{"type":"assistant","isApiErrorMessage":true,"message":{"usage":{"input_tokens":0},"content":[{"type":"text","text":"Prompt is too long"}]}}\n'; } > "$GT/full.jsonl"
_gt_want after-the-hard-limit      through "$(GT_FILE=full.jsonl _gt_at 560000)"
sed -i.bak 's/_session: s1_/_session: s9_/' "$GT/.claude/session-ledger.md"
_gt_want a-foreign-ledger         through "$(_gt_at 560000 SESSION_LEDGER_FOREIGN=readonly)"
mv "$GT/.claude/session-ledger.md.bak" "$GT/.claude/session-ledger.md"
[ -z "$GT_PROBLEMS" ] && ok "it waits for this session's fresh marker, silently, and never past the safety net" \
  || bad "an automatic compaction does not wait, or waits for good" "${GT_PROBLEMS#,}"

# WHATEVER BREAKS IN THERE LETS THE COMPACTION THROUGH. The draft of this gate ran in the hook
# itself, and an arithmetic error in it dropped an automatic compaction into the rules for a typed
# one, which refuse without any upper limit. Every case below starts where the gate would wait.
GT_PROBLEMS=""
rm -f "$GT/.claude/.checkpoint-ready.s1"
_gt_want it-would-wait-here        wait    "$(_gt_at 560000)"
_gt_want nobody-asks-for-one       through "$(_gt_at 560000 SESSION_LEDGER_LINT=off)"
_gt_want a-number-it-cannot-read   through "$(_gt_at 560000 SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS=0890000)"
_gt_want beyond-a-declared-window  through "$(_gt_at 170000 SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS=167000 SESSION_LEDGER_CONTEXT_TOKENS=200000)"
_gt_want below-the-declared-window wait    "$(_gt_at 560000 SESSION_LEDGER_CONTEXT_TOKENS=1000000)"
_gt_want beyond-the-default-window through "$(_gt_at 170000 SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS= SESSION_LEDGER_CHECKPOINT_TRIGGER_PCT=80)"
for GT_S in "Context limit reached" "input length and \`max_tokens\` exceed context limit: 1 + 2 > 3"; do
  _gt_level 560000; { cat "$GT/t.jsonl"; printf '{"type":"assistant","isApiErrorMessage":true,"message":{"usage":{"input_tokens":0},"content":[{"type":"text","text":"%s"}]}}\n' "$GT_S"; } > "$GT/full.jsonl"
  _gt_want a-full-window           through "$(GT_FILE=full.jsonl _gt_at 560000)"
done
_gt_level 560000; { cat "$GT/t.jsonl"; printf '{"type":"assistant","isApiErrorMessage":true,"message":{"usage":{"input_tokens":0},"content":[{"type":"text","text":"Overloaded"}]}}\n'; } > "$GT/full.jsonl"
_gt_want an-error-that-passes      wait    "$(GT_FILE=full.jsonl _gt_at 560000)"
echo nothing-to-preserve > "$GT/.claude/.checkpoint-ready"
_gt_want nothing-to-preserve       through "$(_gt_at 560000)"
rm -f "$GT/.claude/.checkpoint-ready"; : > "$GT/.claude/.checkpoint-ready.s1"
mv "$GT/.claude/session-ledger.md" "$GT/full.md"
_gt_want the-ledger-is-gone        through "$(_gt_at 560000)"
mv "$GT/full.md" "$GT/.claude/session-ledger.md"; rm -f "$GT/.claude/.checkpoint-ready.s1"
chmod 555 "$GT/.claude"
_gt_want no-place-for-a-marker     through "$(_gt_at 560000)"
chmod 755 "$GT/.claude"
GT_ALONE="$TMP/lab-gate-alone"; mkdir -p "$GT_ALONE/.claude"; cp "$KIT/hooks/precompact-guard.sh" "$KIT/hooks/ledger-lint.sh" "$GT_ALONE/"
for GT_S in precompact-guard ledger-lint; do
  _gt_level 560000
  GT_OUT="$(cd "$GT_ALONE" && printf '{"session_id":"s1","trigger":"auto","transcript_path":"%s"}' "$GT/t.jsonl" \
    | env SESSION_LEDGER_CHECKPOINT_TRIGGER=on SESSION_LEDGER_CHECKPOINT_TRIGGER_KB=off SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS=550000 bash "$GT_ALONE/$GT_S.sh" 2>&1)"
  _gt_want "$GT_S-without-its-helpers" "0:" "$?:$GT_OUT"
done
[ -z "$GT_PROBLEMS" ] && ok "whatever breaks in the gate lets the compaction through" \
  || bad "an accident locks a session out of its own window" "${GT_PROBLEMS#,}"

# THE REQUEST WAITS TOO, for an agent that still has something to hand in, and not for a shell.
_gt_stop() {   # $1 = tokens, $2 = type of the task that is running, $3 = how the answer ends
  rm -f "$GT/.claude/.checkpoint-trigger-state.s1"; _gt_level "$1"
  case "$(cd "$GT" && printf '{"session_id":"s1","transcript_path":"%s","last_assistant_message":"%s","background_tasks":[{"id":"1","type":"%s","status":"running"}]}' \
      "$GT/t.jsonl" "${3:-Done.}" "$2" | env SESSION_LEDGER_CHECKPOINT_TRIGGER=on SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS=550000 \
      SESSION_LEDGER_CHECKPOINT_TRIGGER_KB=off bash "$KIT/hooks/ledger-lint.sh" 2>/dev/null)" in
    *"/.checkpoint-ready.s1'"*) echo asks ;; '') echo silent ;; *) echo without-a-path ;; esac
}
GT_PROBLEMS=""
_gt_want an-agent-at-work          silent "$(_gt_stop 560000 subagent)"
_gt_want a-shell                   asks   "$(_gt_stop 560000 shell)"
_gt_want an-agent-that-never-ends  asks   "$(_gt_stop 620000 workflow)"
_gt_want an-open-question          silent "$(_gt_stop 560000 shell 'Shall I take **A or B?**')"
_gt_want a-question-nobody-answers asks   "$(_gt_stop 620000 shell 'Shall I take A or B?')"
_gt_want plan-mode                 silent "$(_gt_stop 560000 shell 'Done.","permission_mode":"plan')"
[ -z "$GT_PROBLEMS" ] && ok "the request waits for an agent and for an answer, not for a shell, and names the marker" \
  || bad "the request comes at the wrong moment" "${GT_PROBLEMS#,}"

# AND THEN SOMEBODY HAS TO SAY WHAT COMES NEXT, because nobody typed anything.
_gt_wake() { (cd "$GT" && printf '{"session_id":"s1","source":"%s"}' "$1" \
  | env SESSION_LEDGER_CHECKPOINT_TRIGGER="$2" bash "$KIT/hooks/session-start-reinject.sh" 2>/dev/null) \
  | python3 -c 'import json, sys; print(" ".join(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"].split()))' 2>/dev/null; }
GT_PROBLEMS=""
GT_W="$(_gt_wake compact on)"
for GT_S in "NEXT-STEP" "just compacted" "comes first and replaces all of this" "Think before you act" "at most three short lines" \
  "only into its \`##\` sections" "Leave the marker alone, it belongs to the next checkpoint"; do
  case "$GT_W" in *"$GT_S"*) ;; *) GT_PROBLEMS="$GT_PROBLEMS,lacks:$(printf '%s' "$GT_S" | tr ' ' '-')" ;; esac
done
# The last line of the block names the marker, and a session that had just been woken wrote it again
# unasked, and copied the canary into the file [seen 2026-12-23, app 2.1.354]. The two sentences
# against it are paid for elsewhere in the text: 1228 characters is what it had before them.
GT_S="${GT_W#*This window was}"; GT_S="${GT_S%%open no dialog*}"
[ "${#GT_S}" -gt 500 ] && [ "${#GT_S}" -le 1228 ] || GT_PROBLEMS="$GT_PROBLEMS,the-text-grew-to:${#GT_S}"
case "$GT_W" in *AskUserQuestion*) GT_PROBLEMS="$GT_PROBLEMS,sends-it-into-a-dialog-nobody-answers" ;; esac
case "$(_gt_wake compact off)" in *"just compacted"*) GT_PROBLEMS="$GT_PROBLEMS,wakes-where-the-switch-is-off" ;; esac
printf '1\n1\nx\n560000\n' > "$GT/.claude/.checkpoint-trigger-state.s1"
case "$(_gt_wake resume on)" in *"just compacted"*) GT_PROBLEMS="$GT_PROBLEMS,wakes-a-resumed-session" ;; esac
[ -e "$GT/.claude/.checkpoint-trigger-state.s1" ] && GT_PROBLEMS="$GT_PROBLEMS,a-crash-during-the-pass-is-never-asked-again"
[ -z "$GT_PROBLEMS" ] && ok "after it the session is told to think and go on, without a dialog; a resumed one is asked anew" \
  || bad "nobody wakes the session" "${GT_PROBLEMS#,}"

# ONE MARKER RELEASES ONE COMPACTION. It outlived the one it was written for, and two more went
# through in the middle of new work because it was still younger than ten minutes [measured
# 2026-12-23 in the app, 2.1.354].
_gt_typed() { (cd "$GT" && printf '{"session_id":"s1","trigger":"manual"}' \
  | env SESSION_LEDGER_CHECKPOINT_TRIGGER="$1" bash "$KIT/hooks/precompact-guard.sh" >/dev/null 2>&1); [ $? -eq 0 ] && echo through || echo wait; }
_gt_marks() { (cd "$GT/.claude" && ls -d .checkpoint-ready* 2>/dev/null | tr '\n' ' '); }
GT_PROBLEMS=""
rm -f "$GT/.claude/.checkpoint-ready"*; : > "$GT/.claude/.checkpoint-ready.s1"
_gt_want the-one-it-was-written-for through "$(_gt_at 560000)"
_gt_wake resume on >/dev/null
_gt_want a-resume-uses-nothing-up  through "$(_gt_at 560000)"
_gt_wake compact off >/dev/null
_gt_want typed-with-the-switch-off through "$(_gt_typed off)"
: > "$GT/.claude/.checkpoint-ready.s2"
_gt_wake compact on >/dev/null
_gt_want the-one-after-it          wait    "$(_gt_at 560000)"
_gt_want only-its-own-is-used-up   ".checkpoint-ready.s2 " "$(_gt_marks)"
: > "$GT/.claude/.checkpoint-ready.s1"
_gt_want after-the-next-checkpoint through "$(_gt_at 560000)"
echo nothing-to-preserve > "$GT/.claude/.checkpoint-ready.s1"
_gt_wake compact on >/dev/null
_gt_want an-opt-out-is-no-checkpoint through "$(_gt_at 560000)"
rm -f "$GT/.claude/.checkpoint-ready"*
[ -z "$GT_PROBLEMS" ] && ok "a marker lets one compaction through, and the next one waits for the next checkpoint" \
  || bad "a marker outlives the compaction it was written for" "${GT_PROBLEMS#,}"

# THE WAKE-UP COMES ON TOP OF A FULL RESTORE, and the harness cuts what a hook says at 10000
# characters. What would be cut is the end, which is the wake-up itself.
python3 - "$GT/.claude/session-ledger.md" <<'PY'
import sys
body = "".join("\n## %s\n%s" % (name, "- a line of an ordinary ledger, with an umlaut: \u00fc\n" * 17)
               for name in ("TASK", "PLAN", "DECIDED", "VERIFIED", "DROPPED", "OPEN", "NEXT"))
open(sys.argv[1], "w", encoding="utf-8").write("# Session Ledger\n_session: s1_\n" + body)
PY
GT_W="$(cd "$GT" && printf '{"session_id":"s1","source":"compact"}' | env SESSION_LEDGER_CHECKPOINT_TRIGGER=on \
  bash "$KIT/hooks/session-start-reinject.sh" 2>/dev/null | python3 -c 'import json, sys
text = json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"]
print(len(text), "just compacted" in text and "open no dialog" in text, text.count("ordinary ledger"))' 2>/dev/null)"
case "$GT_W" in
  [6-9][0-9][0-9][0-9]" True "*) ok "a full ledger and the wake-up fit into what the harness hands over (${GT_W%% *} characters)" ;;
  *) bad "the wake-up falls off the end of a full restore" "characters, wake-up whole, lines: ${GT_W:-nothing}" ;;
esac

# ---------------------------------------------------------------------------
echo "checkpoint: it does not wait for a user who is not there"
# The marker used to come after the question to the user, so an unanswered question left the
# pass without a marker: measured in one project, 22 of 73 checkpoints asked first and the
# longest waited 150 minutes. A pass the hook asked for has no user in front of it at all.
# Two carriers drive the pass, so the order is read out of both: the phase that writes the
# marker has to stand before the phase that asks.
AWAY_PROBLEMS="$(python3 - "$KIT" <<'PY'
import os, re, sys
bad = []
for rel, split in (("skills/checkpoint/SKILL.md", r"(?m)^### (?=\d+\. )"),
                   ("commands/checkpoint.md", r"(?m)^(?=\d+\. )")):
    text = open(os.path.join(sys.argv[1], rel), encoding="utf-8").read()
    phases = re.split(split, text)[1:]
    mark = [i for i, p in enumerate(phases) if ".checkpoint-ready.<" in p]
    ask = [i for i, p in enumerate(phases) if "in one `AskUserQuestion`" in " ".join(p.split())
           or "into one `AskUserQuestion`" in " ".join(p.split())]
    if len(mark) != 1 or len(ask) != 1:
        bad.append("%s:marker-phases-%d-question-phases-%d" % (rel, len(mark), len(ask)))
        continue
    if mark[0] > ask[0]:
        bad.append(rel + ":asks-before-the-marker")
    phase = " ".join(phases[ask[0]].split())
    if not ("hook" in phase and "`OPEN`" in phase and "ask nothing" in phase):
        bad.append(rel + ":asks-even-when-the-hook-called")
    if "at most one line" not in " ".join(text.split()):
        bad.append(rel + ":a-pass-nobody-asked-for-reports-in-full")
    # 1.9.0 cut the hand-off down to that line and lost the one thing the user waits for: a user
    # had to ask whether the compaction can run [seen 2026-12-24]. Both answers have to be there.
    flat = " ".join(text.split())
    if not ("line of its own" in flat and "`/compact` can run now" in flat and "not ready" in flat):
        bad.append(rel + ":does-not-say-whether-compact-can-run")
print(",".join(bad) if bad else "OK")
PY
)"
[ "$AWAY_PROBLEMS" = "OK" ] && ok "both carriers write the marker first and ask nobody when the hook called" \
  || bad "a checkpoint hangs on the user" "$AWAY_PROBLEMS"

# What the hook itself says, taken from the channel that delivers it. It is the only text a
# session is sure to have in front of it when nobody typed the command.
LAB_AW="$TMP/lab-away"; rm -rf "$LAB_AW"; mkdir -p "$LAB_AW/.claude"
python3 - "$LAB_AW/t.jsonl" <<'PY'
import json, sys
open(sys.argv[1], "w").write("".join(json.dumps(r) + "\n" for r in (
    {"type": "user", "message": {"content": "go"}},
    {"type": "assistant", "message": {"usage": {"input_tokens": 500000}, "content": [
        {"type": "text", "text": "This is your call:\n- keep the old name\n- take the new one\n"}]}})))
PY
_aw_run() { (cd "$LAB_AW" && printf '{"session_id":"s1","transcript_path":"%s"}' "$LAB_AW/t.jsonl" \
  | env -u SESSION_LEDGER_ASK_GUARD SESSION_LEDGER_CHECKPOINT_TRIGGER=on bash "$KIT/hooks/$1" 2>/dev/null) \
  | python3 -c 'import json, sys
d = json.load(sys.stdin); print(" ".join((d.get("reason") or d["hookSpecificOutput"]["additionalContext"]).split()))' 2>/dev/null; }
AW_PROBLEMS=""
AW_NUDGE="$(_aw_run ledger-lint.sh)"
for AW_W in "checkpoint" "not from the user" "ask nothing" "OPEN" "No text to the user" "leave the marker alone"; do
  case "$AW_NUDGE" in *"$AW_W"*) ;; *) AW_PROBLEMS="$AW_PROBLEMS,the-request-lacks:$(printf '%s' "$AW_W" | tr ' ' '-')" ;; esac
done
case "$AW_NUDGE" in *"/compact is due"*) AW_PROBLEMS="$AW_PROBLEMS,the-request-sends-the-user-to-compact" ;; esac
# Both can fire at the same stop. The question belongs to the turn and still goes to the user,
# but the marker must not wait for the answer.
AW_ASK="$(_aw_run ask-guard.sh)"
case "$AW_ASK" in *AskUserQuestion*) ;; *) AW_PROBLEMS="$AW_PROBLEMS,the-ask-guard-no-longer-asks" ;; esac
case "$AW_ASK" in *"checkpoint"*"marker"*"first"*) ;; *) AW_PROBLEMS="$AW_PROBLEMS,the-ask-guard-puts-the-question-before-the-marker" ;; esac
[ -z "$AW_PROBLEMS" ] && ok "a request from the hook says so, asks nobody, and reports nothing" \
  || bad "the hook asks for a pass that waits for a user" "${AW_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "hooks: the project is where the session lives, not where it last changed directory to"
# Every path in these hooks is relative, and a hook inherits the directory the session is in.
# After one `cd .claude` the restore found no ledger and said nothing, and state, log and
# markers went to .claude/.claude/, which real projects were found carrying. Driven from the
# wiring, as above: each command, from inside .claude and from a subdirectory, with
# CLAUDE_PROJECT_DIR and without it, has to leave its files in the project and nowhere else.
ROOT_RES="$(python3 - "$KIT" "$TMP/lab-root" <<'PY'
import json, os, re, subprocess, sys
kit, base = sys.argv[1], os.path.realpath(os.path.dirname(sys.argv[2])) + "/lab-root"
wired = []
for event, groups in json.load(open(os.path.join(kit, "hooks/hooks.json")))["hooks"].items():
    for group in groups:
        for hook in group["hooks"]:
            wired.append((event, group.get("matcher", "*").split("|")[0],
                          re.search(r"([\w-]+\.sh)", hook["command"]).group(1)))
turn = [{"type": "user", "message": {"content": "go"}},
        {"type": "attachment", "attachment": {"type": "plan_mode_exit"}},
        {"type": "assistant", "message": {"content": [
            {"type": "tool_use", "id": "w1", "name": "Write", "input": {"file_path": "/x/a"}}],
            "usage": {"input_tokens": 500000}}},
        {"type": "user", "toolDenialKind": "permission-rule", "message": {"content": [
            {"type": "tool_result", "tool_use_id": "w1", "is_error": True, "content": "no"}]}},
        {"type": "assistant", "message": {"content": [
            {"type": "text", "text": "This is your call:\n- keep the old name\n- take the new one\n"}],
            "usage": {"input_tokens": 500000}}}]
clean = {k: v for k, v in os.environ.items()
         if not k.startswith(("SESSION_LEDGER_", "CLAUDE_", "GIT_"))}
clean.update(SESSION_LEDGER_CHECKPOINT_TRIGGER="on", SESSION_LEDGER_KIT_INTEGRITY="off")
LEDGER = "# L\n_session: s1_\n\n## TASK\nLEDGER-OF-THE-SESSION\n\n## NEXT\nstep\n"
def put(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "w").write(text)
def files(root):
    return {os.path.relpath(os.path.join(d, f), root) for d, _, fs in os.walk(root) for f in fs
            if "/.git/" not in d + "/"}
def drive(event, matcher, script, cwd, project=None, home=None, transcript=None):
    env = dict(clean)
    if project: env["CLAUDE_PROJECT_DIR"] = project
    if home: env["HOME"] = home
    data = {"session_id": "s1", "transcript_path": transcript, "cwd": cwd, "hook_event_name": event,
            "source": matcher, "trigger": matcher, "prompt": "prepare for compact"}
    return subprocess.run(["bash", os.path.join(kit, "hooks", script)], cwd=cwd, env=env,
                          input=json.dumps(data), capture_output=True, text=True)
problems = []
for event, matcher, script in wired:
    for sub in (".claude", ".claude/hooks", "src/deep"):
        for given in (True, False):
            tag = "%s@%s:from-%s:%s" % (script, matcher, sub, "given" if given else "climbing")
            lab = os.path.join(base, re.sub(r"\W+", "-", tag))
            put(lab + "/.claude/session-ledger.md", LEDGER)
            put(lab + "/t.jsonl", "".join(json.dumps(r) + "\n" for r in turn))
            os.makedirs(os.path.join(lab, sub), exist_ok=True)
            # The litter an older version left behind must not be taken for the project.
            os.makedirs(lab + "/.claude/.claude", exist_ok=True)
            run = drive(event, matcher, script, os.path.join(lab, sub), lab if given else None,
                        base, lab + "/t.jsonl")
            stray = [f for f in files(lab) if not re.match(r"(\.claude/(?!\.claude/|hooks/)|t\.jsonl)", f)]
            if stray: problems.append(tag + ":stray:" + stray[0])
            if event == "SessionStart":
                if "LEDGER-OF-THE-SESSION" not in run.stdout: problems.append(tag + ":no-restore")
                if lab + "/.claude/.checkpoint-ready.s1" not in run.stdout:
                    problems.append(tag + ":the-marker-path-depends-on-the-directory")
# WORKTREES. A session started in one lives there. A session that only ran `cd` into one keeps
# the ledger it began with. Told apart by the folder of its transcript, which is named after the
# directory it lives in; where that says nothing, CLAUDE_PROJECT_DIR stands. The desktop app and
# a session that moves into a worktree have a check of their own below.
def git(*args, cwd):
    subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", *args], cwd=cwd, env=clean,
                   check=True, capture_output=True)
def where(name, cwd_of, project_of, slug_of, expect):
    home = os.path.join(base, "wt-" + name); main = home + "/main"
    put(main + "/a", "a"); git("init", "-q", cwd=main); git("add", "a", cwd=main)
    git("commit", "-qm", "a", cwd=main); git("worktree", "add", "-q", main + "/.claude/worktrees/w", cwd=main)
    at = {"main": main, "tree": main + "/.claude/worktrees/w", "sub": main + "/.claude/worktrees/w/src",
          "plain": home + "/plain/dir", None: None}
    put(home + "/.claude/settings.json", "{}")
    for d in ("sub", "plain"): os.makedirs(at[d], exist_ok=True)
    slug = re.sub(r"[^A-Za-z0-9]", "-", at[slug_of] or "none")
    drive("SessionStart", "startup", "session-start-prime.sh", at[cwd_of], at[project_of], home,
          home + "/transcripts/" + slug + "/s1.jsonl")
    got = [k for k in ("main", "tree", "plain") if os.path.exists(at[k] + "/.claude/session-ledger.md")]
    if os.path.exists(home + "/.claude/session-ledger.md"): got.append("home")
    if got != [expect]: problems.append("%s:ledger-in-%s-not-%s" % (name, "+".join(got) or "nowhere", expect))
where("started-in-it", "sub", "tree", "tree", "tree")
where("only-changed-directory", "sub", "main", "main", "main")
where("started-in-it-but-told-main", "sub", "main", "tree", "tree")
where("nothing-given", "sub", None, None, "tree")
where("a-folder-without-a-project", "plain", None, None, "plain")
print("%d wired %s" % (len(wired), " ".join(problems)))
PY
)"
case "$ROOT_RES" in
  [1-9]*" wired ") ok "from any directory of the project, and in a worktree, the hooks find its ledger" ;;
  *) bad "the hooks follow a cd instead of the project" "$ROOT_RES" ;;
esac

# ---------------------------------------------------------------------------
echo "hooks: in a worktree session of the desktop app, hooks and session use one ledger"
# Measured 2026-12-22 in the desktop app 2.1.354. The hooks of a worktree session run in the MAIN
# checkout and CLAUDE_PROJECT_DIR names it too, while Claude Code refuses the session every write
# to that .claude/. So the session wrote its ledger and its marker in the worktree, and the hooks
# restored the other ledger, judged the other marker and named a path nobody could write. Only the
# input tells: the folder of `transcript_path`, and `cwd`. Every wired hook is driven that way,
# from a real `git worktree add` beside the repository, and three things are held against it: the
# main checkout stays untouched, what comes out is the ledger of the worktree, and no path in the
# output leads into the main checkout.
APP_RES="$(python3 - "$KIT" "$TMP/lab-app" <<'PY'
import json, os, re, shutil, subprocess, sys
kit, base = sys.argv[1], os.path.realpath(os.path.dirname(sys.argv[2])) + "/lab-app"
clean = {k: v for k, v in os.environ.items()
         if not k.startswith(("SESSION_LEDGER_", "CLAUDE_", "GIT_"))}
clean.update(SESSION_LEDGER_CHECKPOINT_TRIGGER="on", SESSION_LEDGER_KIT_INTEGRITY="off")
wired = []
for event, groups in json.load(open(os.path.join(kit, "hooks/hooks.json")))["hooks"].items():
    for group in groups:
        for hook in group["hooks"]:
            for matcher in group.get("matcher", "*").split("|"):
                wired.append((event, matcher, re.search(r"([\w-]+\.sh)", hook["command"]).group(1)))
turn = [{"type": "user", "message": {"content": "go"}},
        {"type": "attachment", "attachment": {"type": "plan_mode_exit"}},
        {"type": "assistant", "message": {"content": [
            {"type": "tool_use", "id": "w1", "name": "Write", "input": {"file_path": "/x/a"}}],
            "usage": {"input_tokens": 500000}}},
        {"type": "user", "toolDenialKind": "permission-rule", "message": {"content": [
            {"type": "tool_result", "tool_use_id": "w1", "is_error": True, "content": "no"}]}},
        {"type": "assistant", "message": {"content": [
            {"type": "text", "text": "This is your call:\n- keep the old name\n- take the new one\n"}],
            "usage": {"input_tokens": 500000}}}]
def ledger(owner, word):
    return "# L\n_session: %s_\n\n## TASK\n%s\n\n## NEXT\nstep-%s\n" % (owner, word, word)
def put(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "w").write(text)
def git(*args, cwd, env=clean):
    subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", *args], cwd=cwd, env=env,
                   check=True, capture_output=True)
def slug(path): return re.sub(r"[^A-Za-z0-9]", "-", path)
def repo(name, tree="trees/proj/busy-name"):
    home = os.path.join(base, name); main, wt = home + "/proj", home + "/" + tree
    put(main + "/src/a", "a"); git("init", "-q", cwd=main); git("add", ".", cwd=main)
    git("commit", "-qm", "a", cwd=main); git("worktree", "add", "-q", wt, cwd=main)
    return home, main, wt
def snapshot(root):
    return {os.path.join(d, f): os.stat(os.path.join(d, f)).st_mtime_ns
            for d, _, fs in os.walk(root) for f in fs if "/.git/" not in d + "/"}
def drive(event, matcher, script, home, lives, cwd, project, process=None, **extra):
    """lives: the directory the transcript is filed under. cwd: the field in the input."""
    transcript = "%s/transcripts/%s/s1.jsonl" % (home, slug(lives))
    put(transcript, "".join(json.dumps(r) + "\n" for r in turn))
    env = dict(clean, HOME=home, CLAUDE_PROJECT_DIR=project)
    env.update(extra.pop("env", {}))
    data = {"session_id": "s1", "transcript_path": transcript, "cwd": cwd, "hook_event_name": event,
            "source": matcher, "trigger": matcher, "prompt": "prepare for compact"}
    data.update(extra.pop("data", {}))
    path = extra.pop("path", os.path.join(kit, "hooks", script))
    return subprocess.run(["bash", path], cwd=process or project, env=env,
                          input=json.dumps(data), capture_output=True, text=True)
problems = []

# 1. EVERY WIRED HOOK, as the app calls it.
for event, matcher, script in wired:
    tag = "%s@%s" % (script, matcher)
    home, main, wt = repo("each-" + re.sub(r"\W+", "-", tag))
    put(main + "/.claude/session-ledger.md", ledger("other", "MAIN-LEDGER"))
    put(wt + "/.claude/session-ledger.md", ledger("s1", "TREE-LEDGER"))
    before = snapshot(main)
    run = drive(event, matcher, script, home, wt, wt, main)
    if snapshot(main) != before: problems.append(tag + ":wrote-into-the-main-checkout")
    said = run.stdout + run.stderr
    if "MAIN-LEDGER" in said: problems.append(tag + ":hands-out-the-main-ledger")
    if main + "/" in said: problems.append(tag + ":names-a-path-in-the-main-checkout")
    if event in ("SessionStart", "PreCompact") and matcher != "manual" and "TREE-LEDGER" not in said:
        problems.append(tag + ":the-worktree-ledger-is-missing")
    if event == "SessionStart" and wt + "/.claude/.checkpoint-ready.s1" not in said:
        problems.append(tag + ":the-marker-path-is-not-the-worktree")
# The guardrail judges the marker of the worktree, and without one it still refuses.
for name, marker, want in (("written", True, 0), ("missing", False, 2)):
    home, main, wt = repo("marker-" + name)
    put(main + "/.claude/session-ledger.md", ledger("other", "x"))
    put(main + "/.claude/.checkpoint-ready", "other")
    put(wt + "/.claude/session-ledger.md", ledger("s1", "x"))
    if marker: put(wt + "/.claude/.checkpoint-ready.s1", "")
    got = drive("PreCompact", "manual", "precompact-guard.sh", home, wt, wt, main).returncode
    if got != want: problems.append("marker-%s:exit-%d-not-%d" % (name, got, want))

# 2. WHERE THE LEDGER LANDS, case by case, the neighbours included.
def lands(name, expect, tree="trees/proj/busy-name", lives="tree", cwd="tree", project="main", process=None, prep=None):
    home, main, wt = repo("lands-" + name, tree)
    at = {"main": main, "tree": wt, "tree-sub": wt + "/src", "main-sub": main + "/src",
          "main-deep": main + "/src/deep", "elsewhere": home + "/elsewhere",
          "second": home + "/trees/proj/second"}
    for d in ("elsewhere", "main-deep"): os.makedirs(at[d], exist_ok=True)
    if prep: prep(home, main, wt)
    drive("SessionStart", "startup", "session-start-prime.sh", home, at[lives], at[cwd], at[project],
          at[process] if process else None)
    got = [k for k in ("main", "tree", "tree-sub", "main-sub", "main-deep", "elsewhere", "second")
           if any(os.path.exists(at[k] + "/.claude/" + f) for f in ("session-ledger.md", "log"))
           or (k not in ("main", expect) and os.path.exists(at[k] + "/.claude"))]
    if got != [expect]: problems.append("%s:in-%s-not-%s" % (name, "+".join(got) or "nowhere", expect))
second = lambda home, main, wt: git("worktree", "add", "-q", home + "/trees/proj/second", cwd=main)
lands("app", "tree")
lands("app-after-a-cd", "tree", cwd="elsewhere")
lands("app-in-a-subfolder", "tree", lives="tree-sub", cwd="tree-sub")
# <project>/.claude/worktrees/ is where the app puts them unless told otherwise.
lands("app-default-place", "tree", tree="proj/.claude/worktrees/w")
lands("app-default-place-in-a-subfolder", "tree", tree="proj/.claude/worktrees/w", lives="tree-sub", cwd="tree-sub")
lands("app-umlaut-path", "tree", tree="trees/pr\u00fcf ung/busy-name")
relative = lambda home, main, wt: git("-c", "worktree.useRelativePaths=true", "worktree", "add", "-q",
                                      home + "/trees/proj/second", cwd=main)
lands("app-relative-links", "second", lives="second", cwd="second", prep=relative)
lands("from-one-worktree-into-another", "second", lives="second", cwd="second", project="tree", prep=second)
# The right behaviour of the same shape: nothing moves a session that lives in the main checkout.
lands("main-session", "main", lives="main", cwd="main")
lands("main-session-after-cd-into-the-tree", "main", lives="main", cwd="tree", process="tree")
lands("subfolder-named-like-a-tree", "main-sub", tree="proj-src", lives="main-sub", cwd="main-sub", project="main-sub")
lands("subfolder-that-starts-like-a-tree", "main", tree="proj-src", lives="main-deep", cwd="main-deep")
lands("deeper-than-the-project", "main-sub", lives="main-deep", cwd="main-deep", project="main-sub")
# /cd takes the session to another project, and the transcript goes with it.
other = lambda home, main, wt: git("init", "-q", cwd=home + "/elsewhere")
lands("moved-to-another-project", "elsewhere", lives="elsewhere", cwd="elsewhere", process="elsewhere", prep=other)
# A folder that names no checkout of this repository is no reason to create a .claude/ there.
lands("not-a-checkout-of-this-repository", "main", lives="elsewhere", cwd="elsewhere")
def gone(home, main, wt): shutil.rmtree(wt); os.makedirs(wt)
lands("the-tree-is-gone", "main", cwd="main", prep=gone)

# 3. A SESSION THAT MOVES INTO A WORKTREE takes its ledger and its marker along, once.
def moved(name, own, there=None):
    home, main, wt = repo("moved-" + name)
    put(main + "/.claude/session-ledger.md", ledger(own, "BEFORE-THE-MOVE"))
    put(main + "/.claude/.checkpoint-ready.s1", "")
    if there: put(wt + "/.claude/session-ledger.md", ledger("s1", there))
    before = snapshot(main)
    # As a resume: a compaction where the checkpoint asks for itself uses the marker up, see below.
    said = drive("SessionStart", "resume", "session-start-reinject.sh", home, wt, wt, main, wt).stdout
    if snapshot(main) != before: problems.append("moved-%s:touched-the-ledger-it-left" % name)
    return said, os.path.exists(wt + "/.claude/.checkpoint-ready.s1")
said, marker = moved("own", "s1")
if "BEFORE-THE-MOVE" not in said: problems.append("moved:the-reasoning-stayed-behind")
if not marker: problems.append("moved:the-marker-stayed-behind")
# Used up means at both places, or the next hook brings it along from the checkout once more.
home, main, wt = repo("moved-used-up")
put(main + "/.claude/session-ledger.md", ledger("s1", "x")); put(main + "/.claude/.checkpoint-ready.s1", "")
drive("SessionStart", "compact", "session-start-reinject.sh", home, wt, wt, main, wt,
      env={"SESSION_LEDGER_CHECKPOINT_TRIGGER": "on"})
drive("SessionStart", "resume", "session-start-reinject.sh", home, wt, wt, main, wt)
if os.path.exists(wt + "/.claude/.checkpoint-ready.s1"): problems.append("moved:a-used-marker-came-back")
if open(main + "/.claude/session-ledger.md").read() != ledger("s1", "x"): problems.append("moved-used-up:touched-the-ledger-it-left")
if "BEFORE-THE-MOVE" in moved("foreign", "other")[0]: problems.append("moved:took-a-foreign-ledger-along")
if "WRITTEN-THERE" not in moved("twice", "s1", "WRITTEN-THERE")[0]: problems.append("moved:overwrote-the-ledger-there")

# The path it was told at its start is one it can no longer write, so whoever asks for the
# checkpoint names the new one. A session that did not move is told nothing it already knows.
for event, script in (("Stop", "ledger-lint.sh"), ("UserPromptSubmit", "prompt-checkpoint.sh")):
    for name, lives in (("moved", "tree"), ("stayed", "main")):
        home, main, wt = repo("asks-%s-%s" % (script, name))
        at = {"tree": wt, "main": main}[lives]
        put(main + "/.claude/session-ledger.md", ledger("s1", "x"))
        said = drive(event, "*", script, home, at, at, main, at).stdout
        if "checkpoint" not in said: problems.append("%s:%s:did-not-ask" % (script, name))
        if (wt + "/.claude/.checkpoint-ready.s1" in said) != (name == "moved"):
            problems.append("%s:%s:the-marker-path" % (script, name))

# 4. ONE WIRING IS ONE WIRING. The app runs the project copy out of the main checkout, so the hook
# does not stand in the directory it works for. That is not a second installation. A plugin next to
# a wired project still is.
WIRE = json.dumps({"hooks": {"SessionStart": [{"hooks": [{"type": "command",
       "command": "bash .claude/hooks/session-start-prime.sh"}]}]}})
for name, copy, want in (("project-copy", True, False), ("plugin-and-project", False, True)):
    home, main, wt = repo("wiring-" + name)
    put(main + "/.claude/settings.json", WIRE)
    put(wt + "/.claude/settings.json", WIRE)
    shutil.copytree(os.path.join(kit, "hooks"), main + "/.claude/hooks")
    run = drive("SessionStart", "startup", "session-start-prime.sh", home, wt, wt, main,
                **({"path": main + "/.claude/hooks/session-start-prime.sh"} if copy else {}))
    if ("wired more than once" in run.stdout) != want:
        problems.append("wiring:%s:%s" % (name, "not-reported" if want else "false-alarm"))
print("%d wired %s" % (len(wired), " ".join(problems)))
PY
)"
case "$APP_RES" in
  [1-9]*" wired ") ok "a worktree session of the app: one ledger, one marker, nothing in the main checkout" ;;
  *) bad "the hooks use a ledger the session cannot write" "$APP_RES" ;;
esac

# ---------------------------------------------------------------------------
echo "hooks: a transcript is read from its end, however long it is"
# Two Stop hooks read and parsed the whole transcript at the end of every turn, for the sake of
# the last one or two. A session of 387 MB paid 4.4 seconds and 1.4 GB per hook, and 13891 of
# its Stop hooks were cancelled, so the guard was not even there. Memory is what is measured,
# because a time limit depends on the machine: 300 MB stand in front of the turn (a sparse
# file, no disk), and a hook that reads them cannot stay under a third of that. The verdict
# has to be the same one, and a turn too long to read is reported, not passed as clean.
TAIL_RES="$(python3 - "$KIT" "$TMP/lab-tail" <<'PY'
import json, os, resource, subprocess, sys
kit, base = sys.argv[1:]
MB = 1048576
def user(text): return {"type": "user", "message": {"content": text}}
def says(*blocks): return {"type": "assistant", "message": {"content": list(blocks)}}
LIST = says({"type": "text", "text": "This is your call:\n- keep the old name\n- take the new one\n"})
ASKED = says({"type": "tool_use", "name": "AskUserQuestion", "id": "q", "input": {}})
BULK = {"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "z", "content": "x" * (3 * MB)}]}}
PLAN = {"type": "attachment", "attachment": {"type": "plan_mode_exit"}}
WRITE = says({"type": "tool_use", "id": "w", "name": "Write", "input": {"file_path": "/x/a"}})
def result(error):
    rec = {"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "w", "is_error": error, "content": "r"}]}}
    if error: rec["toolDenialKind"] = "permission-rule"
    return rec
FEEDBACK = user("Stop hook feedback: go on")
def run(script, name, rows, front=300 * MB):
    lab = os.path.join(base, script + "-" + name)
    os.makedirs(lab + "/.claude")
    path = lab + "/t.jsonl"
    with open(path, "wb") as fh:
        if front:
            fh.truncate(front); fh.seek(front); fh.write(b"\n")
        fh.write("\n".join(json.dumps(r) for r in rows).encode())      # no newline at the end
    env = {k: v for k, v in os.environ.items() if not k.startswith(("SESSION_LEDGER_", "CLAUDE_"))}
    env["CLAUDE_PROJECT_DIR"] = lab
    out = subprocess.run(["bash", os.path.join(kit, "hooks", script)], cwd=lab, env=env, capture_output=True,
                         text=True, input=json.dumps({"session_id": "s", "transcript_path": path})).stdout
    logs = "".join(open(os.path.join(d, f)).read() for d, _, fs in os.walk(lab + "/.claude") for f in fs if f.endswith(".log"))
    return '"block"' in out, logs
bad = []
def expect(script, name, rows, want, **kw):
    got, logs = run(script, name, rows, **kw)
    if got != want: bad.append("%s:%s:%s" % (script, name, "blocks" if got else "silent"))
    return logs
A, W = "ask-guard.sh", "write-gate-probe.sh"
expect(A, "handover", [user("a"), says(), user("b"), BULK, LIST], True)
expect(A, "asked-this-turn", [user("a"), user("b"), ASKED, BULK, LIST], False)
expect(A, "asked-the-turn-before", [user("a"), ASKED, BULK, user("b"), BULK, LIST], False)
expect(A, "asked-two-turns-before", [user("0"), ASKED, user("a"), says(), user("b"), LIST], True)
expect(A, "the-only-turn", [LIST], True, front=0)
LONG = says({"type": "text", "text": "This is your call:\n- one\n- two\n" + "y" * (3 * MB // 2)})
expect(A, "a-line-longer-than-a-block", [user("0"), says(), user("a"), LONG], True)
LONG_ASK = says({"type": "tool_use", "name": "AskUserQuestion", "id": "q", "input": {"pad": "y" * (3 * MB // 2)}})
expect(A, "a-question-that-begins-a-block-earlier", [user("0"), says(), user("a"), LONG_ASK, LIST], False)
expect(W, "refused", [user("a"), PLAN, WRITE, result(True), BULK], True)
expect(W, "refused-then-feedback", [user("a"), PLAN, WRITE, result(True), FEEDBACK, says()], True)
expect(W, "refused-then-written", [user("a"), PLAN, WRITE, result(True), WRITE, result(False)], False)
expect(W, "refused-a-turn-ago", [user("a"), PLAN, WRITE, result(True), user("b"), says()], False)
peak = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss * (1 if sys.platform == "darwin" else 1024) // MB
if peak > 100: bad.append("reads-what-it-does-not-need:%d-MB" % peak)
for script in (A, W):
    if "not examined" not in expect(script, "no-end-in-sight", [LIST], False):
        bad.append(script + ":a-turn-it-could-not-read-looks-clean")
print(",".join(bad) if bad else "OK")
PY
)"
[ "$TAIL_RES" = "OK" ] && ok "both transcript readers stop at the turn they need, with the same verdict" \
  || bad "a Stop hook reads the whole session" "$TAIL_RES"

# ---------------------------------------------------------------------------
echo "hooks: the restore arrives inside the time the harness gives it"
# Measured 2026-12-22: a ledger near its size limit, with umlauts, under the locale a German
# macOS terminal sets, took 13.8 s in the reinject hook and 25.5 s in the prime hook. The
# harness cancels at 10 s, so the session came back without its reasoning. The cause was an
# emptiness test through `${X//[[:space:]]/}`, which is quadratic in bash 3.2 and hides in
# every short fixture. Two bounds. The clock stops at the 10 s of the harness. The processor
# time may not pass 1.5 s, because one such test alone costs 2 to 18 s and five of them hid
# behind each other, and because processor time does not go red on a busy machine. The hooks
# need about a tenth of a second. Many short words on purpose: the cost grows with the spaces.
# Under the C locale too, where a hook without a locale runs, and with SESSION_LEDGER_FOREIGN=readonly
# over a foreign ledger, which takes a path of its own through both hooks.
if locale -a 2>/dev/null | grep -x 'de_DE.UTF-8' >/dev/null; then
  SLOW="$(python3 - "$KIT" "$TMP/lab-slow" <<'PY'
import json, os, resource, subprocess, sys, time
kit, lab = sys.argv[1], sys.argv[2]
line = "- ü ist es, wo die Übergabe läuft, ob er es je so an uns gab, wär es ab da zu tun [c]\n"
text = "# Session Ledger\n_session: S1_\n\n"
for name, n in (("TASK", 2), ("NEXT", 2), ("OPEN", 15), ("DECIDED", 15), ("VERIFIED", 15),
                ("DROPPED", 15), ("PLAN", 2)):
    text += "## %s\n%s\n" % (name, line * n)
env = {k: v for k, v in os.environ.items() if not k.startswith(("LC_", "CLAUDE_"))}
env.update(CLAUDE_CONFIG_DIR=lab + "/cfg", SESSION_LEDGER_KIT_INTEGRITY="off")
shell = "/bin/bash" if os.path.exists("/bin/bash") else "bash"
bad = [] if 5700 <= len(text) <= 6000 else ["fixture-is-%d-characters" % len(text)]
for hook, source, lang, switch in [(h, s, l, w) for h, s in (("reinject", "compact"), ("prime", "startup"))
                                   for l in ("de_DE.UTF-8", "C") for w in ("", "readonly")]:
    tag = "-".join(filter(None, (hook, lang, switch)))
    proj = os.path.join(lab, tag)
    os.makedirs(proj + "/.claude")
    open(proj + "/.claude/session-ledger.md", "w", encoding="utf-8").write(text)
    begin = resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime
    clock = time.time()
    try:
        out = subprocess.run([shell, "%s/hooks/session-start-%s.sh" % (kit, hook)], cwd=proj,
                             env=dict(env, LANG=lang, SESSION_LEDGER_FOREIGN=switch),
                             input=json.dumps({"source": source, "session_id": "S2" if switch else "S1"}).encode(),
                             capture_output=True, timeout=10).stdout
    except subprocess.TimeoutExpired:
        bad.append(tag + "-cancelled-at-10-s")
        continue
    spent = resource.getrusage(resource.RUSAGE_CHILDREN).ru_utime - begin
    if len(sys.argv) > 3: print("%-28s %5.2f s clock, %5.2f s processor" % (tag, time.time() - clock, spent), file=sys.stderr)
    if spent > 1.5:
        bad.append("%s-took-%.1f-s-of-processor-time" % (tag, spent))
    # Fast because it delivered nothing would be the worse defect, so the content counts too.
    try:
        got = json.loads(out)["hookSpecificOutput"]["additionalContext"]
    except Exception:
        got = ""
    if "die Übergabe läuft" not in got or "CTX-LEDGER-RESTORED" not in got:
        bad.append("%s-delivered-no-complete-restore" % tag)
    if ("read only" in got) != bool(switch):
        bad.append("%s-is-not-the-path-it-should-measure" % tag)
print(",".join(bad) or "OK")
PY
)"
  [ "$SLOW" = "OK" ] && ok "a full ledger with umlauts is restored far inside the limit, in both locales, with the switch and without" \
    || bad "the restore is too slow to arrive" "$SLOW"
else
  echo "  SKIP the locale de_DE.UTF-8 is not installed here, so the SPEED OF THE RESTORE WAS NOT CHECKED"
fi

# ---------------------------------------------------------------------------
echo "hooks: the log says FIRED only for a restore that was handed over"
# The line used to be written before the slow part of the hook. A restore the harness had
# cancelled after 10.5 s stood in the log as `FIRED complete=1`, so the log vouched for a
# delivery that never happened. The cancel is played by a python3 that kills its caller at the
# very step that prints the result.
LAB_FI="$TMP/lab-fired"
mkdir -p "$LAB_FI/.claude" "$LAB_FI/bin"
printf '# Session Ledger\n\n## TASK\nZX-FIRED\n' > "$LAB_FI/.claude/session-ledger.md"
printf '#!/bin/sh\ncase "$*" in *additionalContext*) kill -9 $PPID; exit 1 ;; esac\nexec "%s" "$@"\n' \
  "$(command -v python3)" > "$LAB_FI/bin/python3"
chmod +x "$LAB_FI/bin/python3"
_fi() {   # arg: a directory to put in front of PATH, or nothing
  ( cd "$LAB_FI" && printf '{"source":"compact","session_id":"S1"}' \
    | env -u CLAUDE_PROJECT_DIR PATH="${1:+$1:}$PATH" bash "$KIT/hooks/session-start-reinject.sh" ) 2>/dev/null
}
FI_LOG="$LAB_FI/.claude/log/session-ledger-hook.log"
FI_PROBLEMS=""
{ FI_OUT="$(_fi "$LAB_FI/bin")"; } 2>/dev/null
[ -z "$FI_OUT" ] || FI_PROBLEMS="$FI_PROBLEMS,the-cancel-did-not-cancel"
grep -q FIRED "$FI_LOG" 2>/dev/null && FI_PROBLEMS="$FI_PROBLEMS,a-cancelled-restore-is-logged-as-fired"
# The other direction: a restore that did arrive still leaves its line, exactly one.
case "$(_fi)" in *ZX-FIRED*) ;; *) FI_PROBLEMS="$FI_PROBLEMS,the-normal-restore-is-gone" ;; esac
[ "$(grep -c 'FIRED emit=.* complete=1' "$FI_LOG" 2>/dev/null)" = "1" ] \
  || FI_PROBLEMS="$FI_PROBLEMS,a-delivered-restore-leaves-no-line"
[ -z "$FI_PROBLEMS" ] && ok "a cancelled restore leaves no FIRED line, a delivered one leaves exactly one" \
  || bad "the log vouches for a restore nobody received" "${FI_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "hooks: the renderer is found wherever the hooks are installed"
# Regression: RENDER was hardcoded to ".claude/hooks/ledger_render.py". Install the hooks
# anywhere else, which is exactly what a plugin install does (${CLAUDE_PLUGIN_ROOT}/hooks/),
# and the renderer is simply not there. Nothing errors: the restore drops to the byte cut,
# loses the priority budgeting, and reports itself INCOMPLETE. A silent downgrade of the one
# component that exists to prevent silent downgrades.
LAB11="$TMP/lab11"; mkdir -p "$LAB11/elsewhere/hooks" "$LAB11/proj/.claude"
cp "$KIT/hooks/session-start-reinject.sh" "$KIT/hooks/ledger_render.py" "$LAB11/elsewhere/hooks/"
printf '# Session Ledger\n\n## TASK\nX\n\n## VERIFIED\n- FACT proven\n\n## DROPPED\n- PATH dropped\n' \
  > "$LAB11/proj/.claude/session-ledger.md"
OUT="$(cd "$LAB11/proj" && echo '{"source":"compact"}' \
  | bash ../elsewhere/hooks/session-start-reinject.sh 2>/dev/null)"
case "$OUT" in
  *CTX-LEDGER-RESTORED*) ok "a restore from outside .claude/hooks is still complete" ;;
  *) bad "renderer not found outside .claude/hooks" "a plugin install would silently degrade every restore" ;;
esac

# ---------------------------------------------------------------------------
echo "release: the plugin manifests are valid and point at files that exist"
# A plugin whose hooks.json names a script that is not there installs cleanly and does
# nothing, which is the failure mode this kit exists to argue against. So the wiring is
# checked against the filesystem, not read for plausibility.
MANIFEST_PROBLEMS="$(python3 - "$KIT" <<'PY'
import json, os, sys
kit = sys.argv[1]
bad = []
for rel in (".claude-plugin/plugin.json", ".claude-plugin/marketplace.json",
            "hooks/hooks.json", "settings-snippet.json"):
    try:
        json.load(open(os.path.join(kit, rel), encoding="utf-8"))
    except Exception:
        bad.append("unparsable:" + rel)
# The runtime loads hooks/hooks.json by itself. Naming it again under manifest.hooks
# makes the WHOLE plugin fail to load ("Duplicate hooks file detected"), and the manifest
# validator does not catch it: validate was green while a real install refused the plugin.
plugin = json.load(open(os.path.join(kit, ".claude-plugin/plugin.json"), encoding="utf-8"))
declared = plugin.get("hooks")
for d in ([declared] if isinstance(declared, str) else (declared or [])):
    if os.path.normpath(d).endswith(os.path.join("hooks", "hooks.json")):
        bad.append("duplicate-hooks-declaration:" + d)
hooks = json.load(open(os.path.join(kit, "hooks/hooks.json"), encoding="utf-8"))["hooks"]
for event, groups in hooks.items():
    for g in groups:
        for h in g.get("hooks", []):
            cmd = h["command"]
            if "${CLAUDE_PLUGIN_ROOT}" not in cmd:
                bad.append("unrooted:" + event)
            script = cmd.split("}\"", 1)[-1].lstrip("/")
            if not os.path.exists(os.path.join(kit, script)):
                bad.append("missing:" + script)
# The two install paths must cover the same events, or one of them silently does less.
snippet = json.load(open(os.path.join(kit, "settings-snippet.json"), encoding="utf-8"))
if set(snippet["hooks"]) != set(hooks):
    bad.append("event-drift:%s-vs-%s" % (sorted(hooks), sorted(snippet["hooks"])))
# And this repository has to actually RUN what it ships. sync.sh copies the files but not
# settings.json, which is a working file, so a newly wired hook lands everywhere except in
# the one installation that would have caught its defects first. Measured: prompt-checkpoint
# shipped and was wired in two foreign projects while the workshop itself never fired it.
# Every delivered file must have an installed counterpart. sync.sh used to carry a hardcoded
# table, so a newly added file was neither copied nor reported: prompt-checkpoint.sh shipped,
# the workshop installation never received it, and `sync.sh --check` still said "identical".
# The one command whose job is to prevent diverging copies was blind to the newest one.
for d in ("hooks", "skills", "commands", "tools"):
    base = os.path.join(kit, d)
    for root, _, files in os.walk(base) if os.path.isdir(base) else []:
        for f in files:
            if f in ("hooks.json", ".DS_Store"):
                continue
            rel = os.path.relpath(os.path.join(root, f), kit)
            if not os.path.exists(os.path.join(kit, ".claude", rel)):
                bad.append("never-installed:" + rel)

own = os.path.join(kit, ".claude/settings.json")
if os.path.exists(own):
    mine = json.load(open(own, encoding="utf-8"))
    for ev in snippet["hooks"]:
        if ev not in mine.get("hooks", {}):
            bad.append("not-dogfooded:" + ev)
    for key in snippet["env"]:
        if key not in mine.get("env", {}):
            bad.append("env-not-dogfooded:" + key)
print(",".join(bad) if bad else "OK")
PY
)"
[ "$MANIFEST_PROBLEMS" = "OK" ] && ok "plugin manifests parse and every wired script exists" \
                            || bad "plugin wiring is broken" "$MANIFEST_PROBLEMS"

# ---------------------------------------------------------------------------
echo "release: the version is one number, not two that happen to agree"
# The version lives in plugin.json AND in the marketplace entry, and the marketplace copy is
# the one the harness compares against to decide whether an installed plugin is out of date.
# Bumping only one is therefore not a cosmetic slip: it ships a release that existing users
# never receive. Two hand-typed copies of the same fact always drift eventually, so the
# agreement is checked rather than remembered.
VERSION_PROBLEMS="$(python3 - "$KIT" <<'PY'
import json, os, re, sys
kit = sys.argv[1]
bad = []
plugin = json.load(open(os.path.join(kit, ".claude-plugin/plugin.json"), encoding="utf-8"))
market = json.load(open(os.path.join(kit, ".claude-plugin/marketplace.json"), encoding="utf-8"))
want = plugin.get("version")
if not want:
    bad.append("plugin-json-has-no-version")
for entry in market.get("plugins", []):
    got = entry.get("version")
    if got is None:
        bad.append("marketplace-entry-has-no-version:" + str(entry.get("name")))
    elif got != want:
        bad.append("version-drift:plugin-%s-vs-marketplace-%s" % (want, got))
# The changelog is where a reader looks up what a version contains, so a release the
# changelog has never heard of is a release nobody can read. The heading also carries the
# release DATE, which is picked up below.
released = None
path = os.path.join(kit, "CHANGELOG.md")
if want and os.path.exists(path):
    text = open(path, encoding="utf-8").read()
    head = re.search(r'^##\s+%s\b[^\n(]*(?:\(([0-9-]+)\))?' % re.escape(want), text, re.M)
    if not head:
        bad.append("changelog-never-mentions:" + want)
    else:
        released = head.group(1)
# CITATION.cff IS THE FOURTH COPY OF THE SAME NUMBER, and the one with the widest reach:
# GitHub renders it as "Cite this repository" in the sidebar, and every citation manager
# reads it. Nothing here ever looked at it, so while three files moved together it was free
# to keep announcing the previous release to the most prominent box on the page. It carries
# the release date as well, and a date that disagrees with the changelog heading is the same
# defect in the same file, so both are compared.
path = os.path.join(kit, "CITATION.cff")
if want and os.path.exists(path):
    text = open(path, encoding="utf-8").read()
    found = re.search(r'^version:\s*"?([^"\s]+)"?\s*$', text, re.M)
    if not found:
        bad.append("citation-cff-has-no-version")
    elif found.group(1) != want:
        bad.append("version-drift:plugin-%s-vs-citation-%s" % (want, found.group(1)))
    when = re.search(r'^date-released:\s*"?([0-9-]+)"?\s*$', text, re.M)
    if released and when and when.group(1) != released:
        bad.append("date-drift:changelog-%s-vs-citation-%s" % (released, when.group(1)))
print(",".join(sorted(set(bad))) if bad else "OK")
PY
)"
[ "$VERSION_PROBLEMS" = "OK" ] && ok "every copy of the version number agrees, citation file included" \
                              || bad "the version drifted between its copies" "$VERSION_PROBLEMS"

# ---------------------------------------------------------------------------
echo "release: every runtime file the kit writes is ignored, here and in the README"
# The kit writes state into the adopter's repository. A path that no .gitignore covers
# turns up as a committable file in someone else's project, which is the kind of mess a
# tool has no business making. The list is derived from the scripts, not maintained by
# hand, so a new state file cannot quietly skip both lists. This went red once: the probe
# token directory was written by tools/effect-probe.sh and covered nowhere.
IGNORE_PROBLEMS="$(python3 - "$KIT" <<'PY'
import os, re, sys
kit = sys.argv[1]
paths = set()
for d, pat in (("hooks", r"\.(sh|py)$"), ("tools", r"\.sh$")):
    base = os.path.join(kit, d)
    for f in sorted(os.listdir(base)) if os.path.isdir(base) else []:
        if not re.search(pat, f):
            continue
        for m in re.findall(r'"(\.claude/[^"]+)"', open(os.path.join(base, f), encoding="utf-8").read()):
            # These four are where the kit is INSTALLED: source, versioned by the adopter,
            # never state. Everything else a script names under .claude/ is something it
            # writes, and that has to be ignorable. The list started at hooks/ alone and grew
            # when a hook first read a sibling SKILL.md and was reported as an unignored
            # runtime file.
            # The trailing slash used to be required, so the bare directory `.claude/hooks`
            # was read as runtime state and demanded a gitignore entry. Same four names,
            # same reason, with or without it.
            if any(m == ".claude/%s" % d or m.startswith(".claude/%s/" % d)
                   for d in ("hooks", "skills", "commands", "tools")):
                continue
            # Configuration owned by whoever installs the kit, same category as the four
            # directories above and exempt for the same reason: they version it themselves,
            # and the README tells them to edit it BY HAND. No script here writes either
            # file, they are only read (session-start-prime.sh parses them to spot invalid
            # JSON and a project that wires the same hooks twice). Named
            # explicitly rather than covered by a pattern, so a hook that starts WRITING
            # settings shows up as the different problem it would be.
            # NO APOSTROPHE ANYWHERE IN THIS HEREDOC. It sits inside "$( ... )", and there a
            # lone quote opens a string for the OUTER parser even inside a python comment and
            # even in a heredoc quoted with 'PY'. The result is not an error at the quote: it
            # is "unexpected EOF" pointing at a backtick a thousand lines further down.
            if m in (".claude/settings.json", ".claude/settings.local.json"):
                continue
            paths.add(m.rstrip("/"))

def covered(path, lines):
    for raw in lines:
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.rstrip("/") == path or (line.endswith("/") and path.startswith(line)):
            return True
        # A trailing star, which is what a per-session file needs: the checkpoint marker
        # carries a session id, so no literal line can ever name it.
        if line.endswith("*") and path.startswith(line[:-1]):
            return True
    return False

gitignore = open(os.path.join(kit, ".gitignore"), encoding="utf-8").read().splitlines()
readme = open(os.path.join(kit, "README.md"), encoding="utf-8").read()
block = re.search(r"```gitignore\n(.*?)```", readme, re.S)
block = block.group(1).splitlines() if block else []
bad = []
for p in sorted(paths):
    if not covered(p, gitignore):
        bad.append("unignored:" + p)
    if not covered(p, block):
        bad.append("missing-from-readme:" + p)
print(",".join(bad) if bad else "OK")
PY
)"
[ "$IGNORE_PROBLEMS" = "OK" ] && ok "no runtime file of the kit can land in someone's commit" \
                          || bad "runtime state is not ignored" "$IGNORE_PROBLEMS"

# ---------------------------------------------------------------------------
echo "degradation: without python3 the other two hooks degrade honestly too"
# The reinject hook has been covered above since the day the fallback lost content silently.
# The other two were not, and the README promises honest degradation for the whole kit, not
# for one third of it. prime must fall back to plain text, withhold the canary, say
# INCOMPLETE and still carry the content; the lint must simply stay quiet.
LAB_NP="$TMP/nopy"; mkdir -p "$LAB_NP/.claude/hooks" "$LAB_NP/fakebin"
cp "$KIT"/hooks/*.sh "$KIT/hooks/ledger_render.py" "$LAB_NP/.claude/hooks/"
printf '#!/bin/sh\nexit 127\n' > "$LAB_NP/fakebin/python3"; chmod +x "$LAB_NP/fakebin/python3"
printf '# Session Ledger\n\n## TASK\nX\n\n## NEXT\nY\n\n## DROPPED\n- NOPY-PATH dropped\n' \
  > "$LAB_NP/.claude/session-ledger.md"
NP_OUT="$(cd "$LAB_NP" && echo '{"source":"startup"}' \
  | PATH="$LAB_NP/fakebin:$PATH" bash .claude/hooks/session-start-prime.sh 2>/dev/null)"
NP_BAD=""
printf '%s' "$NP_OUT" | grep -q "CTX-LEDGER-RESTORED" && NP_BAD="$NP_BAD canary-over-a-degraded-restore"
printf '%s' "$NP_OUT" | grep -qi "incomplete"          || NP_BAD="$NP_BAD silent-about-its-own-damage"
printf '%s' "$NP_OUT" | grep -q "NOPY-PATH"             || NP_BAD="$NP_BAD content-lost-entirely"
[ -z "$NP_BAD" ] && ok "prime without python3 degrades and admits it" \
                 || bad "prime degrades badly" "$NP_BAD"
# Silence is the wanted outcome here, and a crashed hook is also silent, so the check may
# not read emptiness as success on its own. It reports a sentinel that only a hook that
# actually ran and actually said nothing can produce, exit code included.
NP_LINT="$(cd "$LAB_NP" && { OUT="$(printf '{"transcript_path":"/dev/null"}' \
    | PATH="$LAB_NP/fakebin:$PATH" bash .claude/hooks/ledger-lint.sh 2>/dev/null)"; RC=$?
  if [ -n "$OUT" ]; then printf 'spoke:%s' "$OUT"
  elif [ "$RC" -ne 0 ]; then printf 'rc:%s' "$RC"
  else printf 'silent-rc0'; fi; })"
[ "$NP_LINT" = "silent-rc0" ] && ok "the lint without python3 stays quiet and exits clean" \
                              || bad "lint misbehaves without python3" "$NP_LINT"

# ---------------------------------------------------------------------------
echo "carrier: the project state is pointed at, or it is write-only"
# A design review found this the hard way: the project state file had a write path specified in
# five places and no read path anywhere. A file on disk survives compaction by itself, but
# the model opens only what it was pointed at, so an unpointed carrier is write-only however
# carefully it is maintained. Two pointers make it readable, and both are checked here
# because losing either one silently restores the original defect: PLAN must be defined as
# carrying it, and the archive instruction (the one moment the ledger's content is about to
# die) must say to carry the durable half over first.
POINTER_PROBLEMS="$(python3 - "$KIT" <<'PY'
import os, sys
kit = sys.argv[1]
bad = []
skill = open(os.path.join(kit, "skills/session-ledger/SKILL.md"), encoding="utf-8").read().lower()
# The PLAN section has to name the project state, not just the plan file.
plan_block = skill.split("## plan", 1)[-1][:1200] if "## plan" in skill else ""
if "project state" not in plan_block:
    bad.append("PLAN-does-not-point-at-the-project-state")
prime = open(os.path.join(kit, "hooks/session-start-prime.sh"), encoding="utf-8").read().lower()
if "archive it first and start clean" in prime and "project state" not in prime:
    bad.append("archive-instruction-drops-the-durable-half")
if "project state" not in prime:
    bad.append("prime-never-names-the-project-state")
print(",".join(bad) if bad else "OK")
PY
)"
[ "$POINTER_PROBLEMS" = "OK" ] && ok "the project state is reachable, not just writable" \
                               || bad "a durable carrier has no reader" "$POINTER_PROBLEMS"

# ---------------------------------------------------------------------------
echo "release: the assertion count in the docs is the real one"
# Three documents advertise how many assertions this suite has, and the number drifted three
# separate times in one day: 39, 40, 41, 42, 43, 45, each time because a new assertion was
# added and one of the three copies was missed. A number that no longer matches its
# measurement is exactly the kind of claim this kit tells other people not to make, so the
# suite counts itself by counting its own success call sites, one per assertion, which is
# also why every assertion has exactly one. The pattern must not appear in prose above, or
# the counter counts the comment: that happened on the first attempt and reported 48 of 46.
COUNT_PROBLEMS="$(python3 - "$KIT" <<'PY'
import os, re, sys
kit = sys.argv[1]
# The pattern is assembled, never written out: a literal here would be found by the search
# it defines. First attempt reported 48 of 46 for exactly that reason, twice over. It is a
# plain string count, so a helper whose name ENDS in that pattern inflates it too: a function
# called _prompt_hook added five phantom assertions before it was renamed.
needle = "ok" + ' "'
real = open(os.path.join(kit, "tests/run.sh"), encoding="utf-8").read().count(needle)
bad = []
# The set of documents is DERIVED from the directory, not typed here. A typed list covers
# exactly the documents that existed when someone typed it, and the one it misses is always
# the newest, which is the one most likely to carry a fresh number. Deriving it also settles
# the other case for free: CLAUDE.md belongs to the workshop and is absent from an export, so
# it is simply not in the listing, instead of being an entry that has to be skipped by hand.
# Note for editors: no apostrophe in this comment. It sits in a heredoc inside a command
# substitution, and bash 3.2 loses the closing paren over one.
for rel in sorted(f for f in os.listdir(kit) if f.endswith(".md")):
    path = os.path.join(kit, rel)
    if not os.path.exists(path):
        continue
    text = open(path, encoding="utf-8").read()
    # A RELEASED CHANGELOG SECTION IS HISTORY AND IS LEFT ALONE. This check used to demand the
    # current number everywhere, which forced the 1.0.0 entry to claim 74 assertions when that
    # release shipped with 66. Enforcing consistency there costs correctness: a changelog whose
    # job is to record what was true at a version is the one document that must NOT be swept
    # forward. Only sections headed by a version number are skipped; "Unreleased" is not one,
    # and neither is anything in the other documents.
    text = re.split(r"^## \d+\.\d+\.\d+", text, maxsplit=1, flags=re.M)[0]
    # (?:\s|%20) because the README carries the number in a badge URL too, where the space is
    # percent-encoded. A hand-typed number no checker can see is exactly how a stale claim
    # survives a release, and the badge is the most-read number in the file.
    # Three spellings of the same number, and the third was found the hard way: "64 of 64
    # green in each" sat in the README through two count bumps because the pattern only knew
    # the word assertion. A number is a claim in whatever grammar it is written.
    claims = (re.findall(r'(\d+)(?:\s|%20)+[Aa]ssertions?', text)
              + re.findall(r'(?:one|One) of the (\d+)', text)
              + [n for pair in re.findall(r'(\d+)\s+of\s+(\d+)\s+green', text) for n in pair])
    for claimed in claims:
        if int(claimed) != real:
            bad.append("%s:claims-%s-real-%d" % (rel, claimed, real))
print(",".join(sorted(set(bad))) if bad else "OK")
PY
)"
[ "$COUNT_PROBLEMS" = "OK" ] && ok "every document states the assertion count this suite really has" \
                             || bad "an advertised count drifted from the measurement" "$COUNT_PROBLEMS"

# ---------------------------------------------------------------------------
echo "release: the docs name the commands the way the install actually spells them"
# Two install paths, two spellings. As a plugin the commands are namespaced
# (/context-kit:checkpoint); standalone they are not. Measured in a real plugin install:
# plain /checkpoint answered "isn't available in this environment" while the namespaced form
# ran. Docs that only ever write the short form send a plugin user into a dead end on their
# first command, so the README has to name the namespaced form at least once, and every
# command the docs mention has to exist.
NAMING_PROBLEMS="$(python3 - "$KIT" <<'PY'
import os, re, sys
kit = sys.argv[1]
bad = []
readme = open(os.path.join(kit, "README.md"), encoding="utf-8").read()
plugin_ns = "context-kit"
if "/%s:" % plugin_ns not in readme:
    bad.append("readme-never-shows-the-namespaced-form")
# Every slash command the delivered docs name is either a harness builtin or a file here.
builtin = {"compact", "plugin", "reload-plugins", "reload-skills", "goal", "loop", "clear", "config", "help",
           # Named by the docs to mark the boundary: these answer what is configured, the
           # briefing answers what happened. Naming them is the point, so they belong here.
           "status", "permissions", "context",
           # Named as a hazard, not as a feature: "checkpoint" is an alias of this one, and
           # it restores code and conversation. The docs have to be able to say so.
           "rewind"}
have = {f[:-3] for f in os.listdir(os.path.join(kit, "commands")) if f.endswith(".md")}
have |= set(os.listdir(os.path.join(kit, "skills")))    # a skill answers to its name as well
docs = ["README.md", "GUIDE.md"] + ["commands/" + f for f in os.listdir(os.path.join(kit, "commands"))]
for rel in docs:
    text = open(os.path.join(kit, rel), encoding="utf-8").read()
    for name in re.findall(r'`/([a-z][a-z0-9-]*)`', text):
        if name not in builtin and name not in have:
            bad.append("%s-names-missing-command:%s" % (os.path.basename(rel), name))
print(",".join(sorted(set(bad))) if bad else "OK")
PY
)"
[ "$NAMING_PROBLEMS" = "OK" ] && ok "every command the docs name exists, and the plugin spelling is stated" \
                              || bad "docs and install disagree on command names" "$NAMING_PROBLEMS"

# ---------------------------------------------------------------------------
echo "release: everything that drives the checkpoint knows all three carriers"
# The kit keeps three durable carriers, separated by reach: the ledger per task, the project
# state per project, memory across projects. They are enumerated in more than one place, and
# an enumeration that falls out of step is not cosmetic: the command file is what runs when
# the user types the slash command, so a carrier missing there is a carrier the checkpoint
# does not reconcile. Measured: the project state was added to the skill and the manifest,
# while the command file and the guardrail message still listed the old two.
CARRIER_PROBLEMS="$(python3 - "$KIT" <<'PY'
import os, sys
kit = sys.argv[1]
need = {"ledger": ("ledger",), "project state": ("project-state", "project state"),
        "memory": ("memory",)}
bad = []
for rel in ("skills/checkpoint/SKILL.md", "commands/checkpoint.md",
            "hooks/precompact-guard.sh",
            # The lint tells the model where to move content it is asked to trim, and the
            # ledger skill says what to do before archiving. Both direct durable knowledge,
            # so both were sending project-scoped reasoning to the wrong store.
            "hooks/ledger-lint.sh", "skills/session-ledger/SKILL.md"):
    text = open(os.path.join(kit, rel), encoding="utf-8").read().lower()
    for label, forms in need.items():
        if not any(f in text for f in forms):
            bad.append("%s-misses-%s" % (os.path.basename(rel), label.replace(" ", "-")))
print(",".join(bad) if bad else "OK")
PY
)"
[ "$CARRIER_PROBLEMS" = "OK" ] && ok "no carrier is missing where the checkpoint is driven" \
                               || bad "a durable carrier is enumerated inconsistently" "$CARRIER_PROBLEMS"

# ---------------------------------------------------------------------------
echo "brief: the digest finds what happened, in a project it has never seen"
# The effect assertion for the briefing, and the only one here that measures result rather
# than mechanism. The carrier lesson applies: the project state file once had an assertion
# that checked document consistency against document consistency and proved nothing. So this
# builds a throwaway project with a synthetic transcript carrying a token no inference can
# produce, and requires the digest to surface it. It goes red if discovery, the window, or
# the failure extraction breaks.
PROBE="$TMP/brief-probe"
mkdir -p "$PROBE/proj" "$PROBE/cfg/projects/synthetic"
python3 - "$PROBE" <<'PY'
import json, os, sys, datetime
probe = sys.argv[1]
proj = os.path.join(probe, "proj")
# UTC, because that is what a real transcript carries. All four fixtures here used to stamp
# LOCAL time and label it Z, which round-tripped only for as long as the subject stripped the
# zone instead of converting it: a fixture that lies in the same direction as the defect can
# never see it.
now = datetime.datetime.now(datetime.timezone.utc)
def ts(mins):
    return (now - datetime.timedelta(minutes=mins)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
rows = [
    {"type": "user", "timestamp": ts(300), "cwd": proj,
     "message": {"role": "user", "content": "<command-name>/brief</command-name>"}},
    {"type": "assistant", "timestamp": ts(200), "cwd": proj,
     "message": {"content": [{"type": "tool_use", "id": "t1", "name": "Agent"}]}},
    {"type": "user", "timestamp": ts(150), "cwd": proj,
     "message": {"role": "user", "content": [
         {"type": "tool_result", "is_error": True, "content": "QQ-PROBE-9931 exploded"}]}},
    {"type": "user", "timestamp": ts(100), "cwd": proj,
     "message": {"role": "user", "content": "check the QQ-PROBE-9931 path please"}},
    {"type": "user", "timestamp": ts(1), "cwd": proj,
     "message": {"role": "user", "content": "<command-name>/brief</command-name>"}},
]
with open(os.path.join(probe, "cfg/projects/synthetic/s.jsonl"), "w", encoding="utf-8") as fh:
    for r in rows:
        fh.write(json.dumps(r) + "\n")
PY
BEFORE="$(cd "$PROBE" && find . | sort | md5 2>/dev/null || (cd "$PROBE" && find . | sort | md5sum))"
BRIEF_OUT="$(cd "$PROBE/proj" && CLAUDE_CONFIG_DIR="$PROBE/cfg" bash "$KIT/tools/brief-digest.sh" 2>&1)"
AFTER="$(cd "$PROBE" && find . | sort | md5 2>/dev/null || (cd "$PROBE" && find . | sort | md5sum))"
BRIEF_PROBLEMS=""
case "$BRIEF_OUT" in *"QQ-PROBE-9931 exploded"*) ;; *) BRIEF_PROBLEMS="$BRIEF_PROBLEMS,failure-not-surfaced" ;; esac
case "$BRIEF_OUT" in *"since the last brief"*) ;; *) BRIEF_PROBLEMS="$BRIEF_PROBLEMS,window-not-taken-from-transcript" ;; esac
case "$BRIEF_OUT" in *"1 agent or workflow start"*) ;; *) BRIEF_PROBLEMS="$BRIEF_PROBLEMS,background-not-counted" ;; esac
# The current invocation is itself the newest user message. Counting it as the previous look
# would make every window empty, so it has to be excluded, and that is checked here.
case "$BRIEF_OUT" in *"check the QQ-PROBE-9931 path"*) ;; *) BRIEF_PROBLEMS="$BRIEF_PROBLEMS,own-invocation-swallowed-the-window" ;; esac
[ "$BEFORE" = "$AFTER" ] || BRIEF_PROBLEMS="$BRIEF_PROBLEMS,it-wrote-to-disk"
[ -z "$BRIEF_PROBLEMS" ] && BRIEF_PROBLEMS="OK"
[ "$BRIEF_PROBLEMS" = "OK" ] && ok "the briefing digest surfaces a planted event and leaves no trace" \
                             || bad "the briefing digest missed its own probe" "$BRIEF_PROBLEMS"

# ---------------------------------------------------------------------------
echo "brief: a span stays a span in a project that has no transcript"
# REPORTED FROM AN INSTALL ON 2026-09-08, and it is the git half of the report going silently
# empty. `2h` is turned into a cut-off date only when a transcript exists to anchor it; without
# one the literal string "2h" was handed on as the cut, and every commit is compared against it
# as text. "2026-..." sorts below "2h", so everything falls out of the window and the report
# says nothing happened while the commits sit right there. Losing the anchor costs precision,
# not the whole git half, so the clock stands in and the header says which anchor was used.
SPAN="$TMP/brief-span"
mkdir -p "$SPAN/proj" "$SPAN/cfg/projects"
( cd "$SPAN/proj" && git init -q . && git config user.email "t@example.com" \
    && git config user.name "T" && echo x > a.txt && git add a.txt \
    && git commit -q -m "QQ-SPAN-4417 landed" ) >/dev/null 2>&1
SPAN_OUT="$(cd "$SPAN/proj" && CLAUDE_CONFIG_DIR="$SPAN/cfg" bash "$KIT/tools/brief-digest.sh" 2h 2>&1)"
SPAN_PROBLEMS=""
case "$SPAN_OUT" in *"QQ-SPAN-4417"*) ;; *) SPAN_PROBLEMS="$SPAN_PROBLEMS,commit-filtered-out-by-a-literal-span" ;; esac
case "$SPAN_OUT" in *"explicit span 2h"*) ;; *) SPAN_PROBLEMS="$SPAN_PROBLEMS,span-reported-as-a-start-date" ;; esac
[ -z "$SPAN_PROBLEMS" ] && SPAN_PROBLEMS="OK"
[ "$SPAN_PROBLEMS" = "OK" ] && ok "an explicit span without a transcript still selects by date" \
                            || bad "the span was handed to the filter as text" "$SPAN_PROBLEMS"

# ---------------------------------------------------------------------------
echo "brief: transcript time and machine time are read on one clock"
# Transcript stamps are UTC, git output, file mtimes and the hook log are local. The digest
# prints both in one report and COMPARES them in four further places, and until 1.6.3 it
# stripped the zone instead of converting it. Measured 2026-08-22 under CEST: a window header
# reading "to 14:00" stood directly above a commit list running to 15:51, the same moment two
# hours apart, and the carrier reported "current" while a quarter hour of entries had landed
# after the write. The offset is FORCED here instead of taken from the machine, because the
# defect is invisible in UTC and this suite has to fail in Reykjavik as well. January and a
# zone without summer time, so the expected wall clock can be written down rather than be
# computed by the same arithmetic the subject uses.
TZLAB="$TMP/brief-tz"
mkdir -p "$TZLAB/proj" "$TZLAB/cfg/projects/synthetic"
python3 - "$TZLAB" <<'PY'
import json, os, sys, datetime
lab = sys.argv[1]
proj = os.path.join(lab, "proj")
rows = [
    {"type": "user", "timestamp": "2026-01-15T02:00:00.000Z", "cwd": proj,
     "message": {"role": "user", "content": "TZ-PROBE-4417 the earlier one"}},
    {"type": "user", "timestamp": "2026-01-15T03:30:00.000Z", "cwd": proj,
     "message": {"role": "user", "content": "TZ-PROBE-4417 the newest one"}},
]
with open(os.path.join(lab, "cfg/projects/synthetic/s.jsonl"), "w", encoding="utf-8") as fh:
    for r in rows:
        fh.write(json.dumps(r) + "\n")
# The ledger is stamped BETWEEN the two entries, so one clock owes an UNSAVED count of 1 and
# two clocks report "current". Epoch from an explicit UTC instant, so the fixture does not
# depend on the zone the suite happens to run under.
led = os.path.join(proj, ".claude", "session-ledger.md")
os.makedirs(os.path.dirname(led), exist_ok=True)
open(led, "w", encoding="utf-8").write("## TASK\nprobe\n")
mid = datetime.datetime(2026, 1, 15, 2, 30, tzinfo=datetime.timezone.utc).timestamp()
os.utime(led, (mid, mid))
PY
TZ_OUT="$(cd "$TZLAB/proj" && TZ=Asia/Tokyo CLAUDE_CONFIG_DIR="$TZLAB/cfg" \
          bash "$KIT/tools/brief-digest.sh" 2>&1)"
TZ_PROBLEMS=""
# 03:30 UTC is 12:30 in Tokyo. A header that says 03:30 has printed UTC and called it local.
case "$TZ_OUT" in *"to 2026-01-15 12:30"*) ;; *) TZ_PROBLEMS="$TZ_PROBLEMS,window-header-still-utc" ;; esac
# One entry landed after the ledger was written, and the digest has to see it.
case "$TZ_OUT" in *"session-ledger.md written"*"UNSAVED: 1 entries"*) ;;
                  *) TZ_PROBLEMS="$TZ_PROBLEMS,unsaved-work-swallowed-by-the-offset" ;; esac
[ -z "$TZ_PROBLEMS" ] && TZ_PROBLEMS="OK"
[ "$TZ_PROBLEMS" = "OK" ] && ok "transcript stamps are converted, not stripped, before they meet local time" \
                          || bad "the digest reads two clocks as one" "$TZ_PROBLEMS"

# ---------------------------------------------------------------------------
echo "brief: the character budget is a post-condition, like the renderer's"
# Same class of defect as the renderer's budget, and the same reason it matters: this digest
# is read inside a working session, so every character it spends is a character the work
# loses for the rest of the window. Measured on the first run: the truncation marker was
# appended after the cut and pushed the result 13 characters past its own cap.
# It is measured against a BUSY project, and in characters. Both details are the assertion:
# the first version of this check ran against the small probe above, where the mandatory head
# blocks are tiny, so it stayed green while the shipped digest emitted 21273 characters
# against a budget of 4000 in a real repository. And it counted bytes, which reports a false
# overrun on any umlaut; the budget is a character budget, exactly as the lint's is.
BUSY="$TMP/brief-busy"
mkdir -p "$BUSY/proj" "$BUSY/cfg/projects/synthetic"
python3 - "$BUSY" <<'PY'
import json, os, sys, datetime
busy = sys.argv[1]
proj = os.path.join(busy, "proj")
now = datetime.datetime.now(datetime.timezone.utc)
def ts(mins):
    return (now - datetime.timedelta(minutes=mins)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
rows = []
# A fat head: 300 failures, which is the block that crowded out the narrative blocks.
for i in range(300):
    rows.append({"type": "user", "timestamp": ts(600 - i), "cwd": proj,
                 "message": {"role": "user", "content": [
                     {"type": "tool_result", "is_error": True,
                      "content": "failure number %d with a reasonably long message body" % i}]}})
for i in range(100):
    rows.append({"type": "user", "timestamp": ts(280 - i), "cwd": proj,
                 "message": {"role": "user", "content": "a user message number %d" % i}})
    rows.append({"type": "assistant", "timestamp": ts(279 - i), "cwd": proj,
                 "message": {"content": [{"type": "text", "text": "an assistant line number %d" % i}]}})
rows.append({"type": "user", "timestamp": ts(0), "cwd": proj,
             "message": {"role": "user", "content": "<command-name>/brief</command-name>"}})
with open(os.path.join(busy, "cfg/projects/synthetic/s.jsonl"), "w", encoding="utf-8") as fh:
    for r in rows:
        fh.write(json.dumps(r) + "\n")
PY
_busy_digest() {
  (cd "$BUSY/proj" && CLAUDE_CONFIG_DIR="$BUSY/cfg" SESSION_LEDGER_BRIEF_BUDGET="$1" \
     bash "$KIT/tools/brief-digest.sh" 2>/dev/null)
}
BUDGET_PROBLEMS="$(
  out=""
  for b in 800 1500 3000 4000 8000; do
    n="$(_busy_digest "$b" | sed -n '3,$p' | wc -m | tr -d ' ')"
    [ "$n" -gt "$b" ] && out="$out,budget-$b-emitted-$n"
  done
  # Starvation: a noisy head must not silence the tail. Every block that has something to say
  # at a large budget has to still appear at a small one, even if only in part.
  big="$(_busy_digest 40000 | grep -c '^== ')"
  small="$(_busy_digest 4000 | grep -c '^== ')"
  [ "$big" = "$small" ] || out="$out,blocks-$big-at-40000-but-$small-at-4000"
  [ -n "$out" ] && printf '%s' "$out" || printf 'OK'
)"
[ "$BUDGET_PROBLEMS" = "OK" ] && ok "the digest fills its budget exactly and starves no block" \
                              || bad "the digest overshot its budget or starved a block" "$BUDGET_PROBLEMS"

# ---------------------------------------------------------------------------
echo "brief: the read is bounded, and it says so instead of pretending it saw everything"
# Measured in a real repository: 26844 entries across 37 compactions in one day made the
# unbounded read take 285 seconds and hit a two minute timeout. Bounds are the fix, and a
# silent bound would be the worse defect: a digest that quietly saw less than it claims reads
# like a quiet day. So the bound is checked together with its announcement.
python3 - "$BUSY" <<'PY'
import json, os, sys, datetime
busy = sys.argv[1]
proj = os.path.join(busy, "proj")
old = os.path.join(busy, "cfg/projects/synthetic/ancient.jsonl")
t = (datetime.datetime.now() - datetime.timedelta(days=40)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
with open(old, "w", encoding="utf-8") as fh:
    fh.write(json.dumps({"type": "user", "timestamp": t, "cwd": proj,
                         "message": {"role": "user", "content": "ANCIENT-TOKEN-4417"}}) + "\n")
os.utime(old, (0, 0))
PY
BOUND_OUT="$(cd "$BUSY/proj" && CLAUDE_CONFIG_DIR="$BUSY/cfg" SESSION_LEDGER_BRIEF_BUDGET=40000 \
             bash "$KIT/tools/brief-digest.sh" 2>/dev/null)"
BOUND_PROBLEMS=""
# Not checked by the planted token: a 40 day old entry falls outside the window anyway, so
# its absence would prove nothing about the read. What proves it is the count of files opened.
case "$BOUND_OUT" in *"from 1 of 2 transcript file(s)"*) ;; *) BOUND_PROBLEMS="$BOUND_PROBLEMS,old-file-was-read-anyway" ;; esac
case "$BOUND_OUT" in *"read was bounded"*) ;; *) BOUND_PROBLEMS="$BOUND_PROBLEMS,bound-not-announced" ;; esac
[ -z "$BOUND_PROBLEMS" ] && BOUND_PROBLEMS="OK"
[ "$BOUND_PROBLEMS" = "OK" ] && ok "an out of range transcript is skipped, and the skip is reported" \
                             || bad "the read bound is silent or absent" "$BOUND_PROBLEMS"

# ---------------------------------------------------------------------------
echo "brief: in a shared working copy every quoted line says which session it came from"
# REPORTED FROM THE FIELD ON 2026-08-19. The digest resolves transcripts by working
# directory, so in a copy shared by several sessions it reads ALL of them. That is right for
# a briefing about a PERSON's day and it is not the defect. The defect is that the lines came
# out unmarked: under YOUR MESSAGES stood messages the user had sent to OTHER sessions, in
# one list with their own, and the reader had to re-derive per line which conversation it
# belonged to. The budget then cut, in order, the blocks that carried the difference.
#
# The mark is added only when the window actually holds more than one session. A single
# session is the ordinary case and pays nothing for a distinction it does not have.
SHARED="$TMP/brief-shared"
rm -rf "$SHARED"; mkdir -p "$SHARED/proj" "$SHARED/cfg/projects/synthetic"
python3 - "$SHARED" <<'PY'
import json, os, sys, datetime
root = sys.argv[1]
proj = os.path.join(root, "proj")
now = datetime.datetime.now(datetime.timezone.utc)
def rec(sid, i, who, text):
    t = (now - datetime.timedelta(minutes=90 - i)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
    return json.dumps({"type": who, "timestamp": t, "cwd": proj, "sessionId": sid,
                       "message": {"role": who, "content": text if who == "user"
                                   else [{"type": "text", "text": text}]}}) + "\n"
for sid, tok in (("aaaa1111-0000-0000-0000-000000000000", "ZX-SESSION-A"),
                 ("bbbb2222-0000-0000-0000-000000000000", "ZX-SESSION-B")):
    with open(os.path.join(root, "cfg/projects/synthetic", sid + ".jsonl"), "w",
              encoding="utf-8") as fh:
        for i in range(30):
            fh.write(rec(sid, i, "user", "%s asked something %d" % (tok, i)))
            fh.write(rec(sid, i, "assistant",
                         "%s answered at length, well past the forty characters "
                         "the digest needs before it keeps a line %d" % (tok, i)))
PY
SHARED_OUT="$(cd "$SHARED/proj" && CLAUDE_CONFIG_DIR="$SHARED/cfg" \
              SESSION_LEDGER_BRIEF_BUDGET=40000 bash "$KIT/tools/brief-digest.sh" 2>/dev/null)"
SHARED_PROBLEMS=""
case "$SHARED_OUT" in *"[aaaa]"*) : ;; *) SHARED_PROBLEMS="$SHARED_PROBLEMS,first-session-unmarked" ;; esac
case "$SHARED_OUT" in *"[bbbb]"*) : ;; *) SHARED_PROBLEMS="$SHARED_PROBLEMS,second-session-unmarked" ;; esac
# A mark nobody can read is decoration, so the digest has to say what it means.
case "$SHARED_OUT" in *"share this working copy"*) : ;; *) SHARED_PROBLEMS="$SHARED_PROBLEMS,mark-never-explained" ;; esac
# Both sessions still have to be THERE. A mark bought by dropping one of them would be worse
# than the defect: the reader would lose half the day and never know it.
case "$SHARED_OUT" in *ZX-SESSION-A*) : ;; *) SHARED_PROBLEMS="$SHARED_PROBLEMS,lost-the-first-session" ;; esac
case "$SHARED_OUT" in *ZX-SESSION-B*) : ;; *) SHARED_PROBLEMS="$SHARED_PROBLEMS,lost-the-second-session" ;; esac
# And a single session pays nothing.
rm -f "$SHARED/cfg/projects/synthetic/bbbb2222-0000-0000-0000-000000000000.jsonl"
SOLO_OUT="$(cd "$SHARED/proj" && CLAUDE_CONFIG_DIR="$SHARED/cfg" \
            SESSION_LEDGER_BRIEF_BUDGET=40000 bash "$KIT/tools/brief-digest.sh" 2>/dev/null)"
case "$SOLO_OUT" in *"[aaaa]"*) SHARED_PROBLEMS="$SHARED_PROBLEMS,marked-a-session-that-had-nobody-to-be-told-apart-from" ;; esac
case "$SOLO_OUT" in *"share this working copy"*) SHARED_PROBLEMS="$SHARED_PROBLEMS,announced-a-mark-it-did-not-add" ;; esac
[ -z "$SHARED_PROBLEMS" ] && ok "quoted lines carry their session when the copy is shared, and nothing when it is not" \
  || bad "the digest mixes several sessions into one unmarked list" "${SHARED_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "brief: an interrupted brief does not leave the next one with an empty window"
# Measured: a /brief was interrupted, and because the window hangs on the COMMAND and not on
# its result, the retry four minutes later reported a correct and useless "since the last
# brief, 10 entries, under a minute". The user had to guess a span by hand. The mark cannot be
# made to depend on the result, because this tool writes no file by design, so the fallback is
# measured on content: too little in the window reads as a repeated call, not as a quiet night.
RETRY="$TMP/brief-retry"
mkdir -p "$RETRY/proj" "$RETRY/cfg/projects/synthetic"
python3 - "$RETRY" <<'PY'
import json, os, sys, datetime
retry = sys.argv[1]
proj = os.path.join(retry, "proj")
now = datetime.datetime.now(datetime.timezone.utc)
def ts(mins):
    return (now - datetime.timedelta(minutes=mins)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
rows = [{"type": "user", "timestamp": ts(600), "cwd": proj,
         "message": {"role": "user", "content": "<command-name>/brief</command-name>"}}]
# A real night of work between the two briefs.
for i in range(120):
    # Over 40 characters on purpose: the digest drops shorter assistant lines as noise, so a
    # terse fixture would fail this check for a reason that has nothing to do with the window.
    rows.append({"type": "assistant", "timestamp": ts(590 - i * 4), "cwd": proj,
                 "message": {"content": [{"type": "text",
                                          "text": "work step RETRY-TOKEN-8802 number %d, a line long enough to survive the noise filter" % i}]}})
# The interrupted brief, then almost nothing, then this invocation.
rows.append({"type": "user", "timestamp": ts(4), "cwd": proj,
             "message": {"role": "user", "content": "<command-name>/brief</command-name>"}})
rows.append({"type": "assistant", "timestamp": ts(3), "cwd": proj,
             "message": {"content": [{"type": "text", "text": "starting"}]}})
rows.append({"type": "user", "timestamp": ts(0), "cwd": proj,
             "message": {"role": "user", "content": "<command-name>/brief</command-name>"}})
with open(os.path.join(retry, "cfg/projects/synthetic/s.jsonl"), "w", encoding="utf-8") as fh:
    for r in rows:
        fh.write(json.dumps(r) + "\n")
PY
RETRY_OUT="$(cd "$RETRY/proj" && CLAUDE_CONFIG_DIR="$RETRY/cfg" SESSION_LEDGER_BRIEF_BUDGET=40000 \
             bash "$KIT/tools/brief-digest.sh" 2>/dev/null)"
RETRY_PROBLEMS=""
case "$RETRY_OUT" in *"repeated call"*) ;; *) RETRY_PROBLEMS="$RETRY_PROBLEMS,fallback-not-announced" ;; esac
case "$RETRY_OUT" in *RETRY-TOKEN-8802*) ;; *) RETRY_PROBLEMS="$RETRY_PROBLEMS,the-nights-work-stayed-outside-the-window" ;; esac
[ -z "$RETRY_PROBLEMS" ] && RETRY_PROBLEMS="OK"
[ "$RETRY_PROBLEMS" = "OK" ] && ok "a near empty window steps back instead of reporting silence" \
                             || bad "an interrupted brief still poisons the next one" "$RETRY_PROBLEMS"

# ---------------------------------------------------------------------------
echo "brief: its own call is not the last brief, however much it reads first"
# Measured 2026-12-22 on three projects: in 111 of 115 real runs the digest found the /brief it
# was running under and took it for the previous one. Tool results and task notifications are
# recorded as `type: user`, so the first call after the command made the command look old. The
# fixture is that shape: work, then /brief, then fourteen calls one after the other.
_transcript() {   # stdin: a python list of (minutes ago, type, content[, extra dict]); args: lab, file
  mkdir -p "$1/proj/.claude" "$1/cfg/projects/synthetic"
  python3 -c '
import datetime, json, os, sys
lab, name = sys.argv[1], sys.argv[2]
now = datetime.datetime.now(datetime.timezone.utc)
with open(os.path.join(lab, "cfg/projects/synthetic", name), "w", encoding="utf-8") as fh:
    for row in eval("(" + sys.stdin.read() + ")"):
        t = now - datetime.timedelta(minutes=row[0])
        e = {"type": row[1], "timestamp": t.strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z",
             "cwd": os.path.join(lab, "proj"), "message": {"role": row[1], "content": row[2]}}
        e.update(row[3] if len(row) > 3 else {})
        fh.write(json.dumps(e) + "\n")' "$1" "$2"
}
_digest() {   # args: lab, then VAR=value pairs
  local lab="$1"; shift
  ( cd "$lab/proj" && env -u CLAUDE_CODE_SESSION_ID CLAUDE_CONFIG_DIR="$lab/cfg" "$@" \
      bash "$KIT/tools/brief-digest.sh" 2>/dev/null )
}
OWN="$TMP/brief-own"
_transcript "$OWN" s.jsonl <<'PY'
[(600, "user", "<command-name>/brief</command-name>")]
+ [(590 - i, "assistant", [{"type": "text", "text": "ZX-OWN-WORK step %d, long enough to survive the noise filter" % i}]) for i in range(60)]
+ [(5, "user", "<command-name>/context-kit:brief</command-name>")]
+ [(4 - i * 0.1 - j * 0.05, "assistant", [{"type": "tool_use", "id": "r%d" % i, "name": "Read"}]) if j == 0 else
   (4 - i * 0.1 - j * 0.05, "user", [{"type": "tool_result", "tool_use_id": "r%d" % i, "content": "x"}]) for i in range(14) for j in range(2)]
+ [(2, "user", "<task-notification><task-id>b1</task-id></task-notification>"),
   (1, "user", "This session is being continued from a previous conversation", {"isCompactSummary": True})]
PY
OWN_OUT="$(_digest "$OWN")"
OWN_PROBLEMS=""
case "$OWN_OUT" in *"determined: since the last brief"*) ;; *) OWN_PROBLEMS="$OWN_PROBLEMS,origin-is-not-the-last-brief" ;; esac
case "$OWN_OUT" in *"(9h 59min)"*) ;; *) OWN_PROBLEMS="$OWN_PROBLEMS,window-does-not-reach-back-to-it" ;; esac
case "$OWN_OUT" in *ZX-OWN-WORK*) ;; *) OWN_PROBLEMS="$OWN_PROBLEMS,the-work-in-between-is-missing" ;; esac
[ -z "$OWN_PROBLEMS" ] && ok "fourteen calls after the command, and the window still starts at the brief before" \
  || bad "the digest takes its own call for the last brief" "${OWN_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "brief: what the budget cuts is the oldest, never the newest"
# In time order the cut at the end took the last failure, the last message and the last thing
# said. Measured in one project: the last statement shown lay 19 hours before the window ended.
ORD="$TMP/brief-order"
_transcript "$ORD" s.jsonl <<'PY'
[r for i in range(40) for r in (
  (400 - i * 9, "user", "ZX-MSG-%02d a message typed by the person, long enough to fill a line of the block" % i),
  (399 - i * 9, "assistant", [{"type": "text", "text": "ZX-SAID-%02d a statement long enough to survive the noise filter of the digest" % i}]),
  (398 - i * 9, "user", [{"type": "tool_result", "is_error": True, "content": "ZX-FAIL-%02d broke with a message of ordinary length" % i}]))]
+ [(1, "user", [{"type": "tool_result", "tool_use_id": "d", "content": "no"}], {"toolDenialKind": "ZX-DENIED-LAST"})]
PY
ORD_OUT="$(_digest "$ORD" SESSION_LEDGER_BRIEF_BUDGET=4000)"
ORD_PROBLEMS="$(printf '%s' "$ORD_OUT" | python3 -c '
import re, sys
text, bad = sys.stdin.read(), []
if "TRUNCATED" not in text:
    bad.append("the-fixture-was-not-cut")
for tag in ("MSG", "SAID", "FAIL"):
    seen = [int(n) for n in re.findall("ZX-%s-([0-9]+)" % tag, text)]
    if not seen or seen[0] != 39:
        bad.append("%s-newest-first-is-%s" % (tag, seen[0] if seen else "missing"))
    elif seen != sorted(seen, reverse=True):
        bad.append(tag + "-out-of-order")
# A denial is a failure like any other and stands at its own time, not behind all errors.
if not -1 < text.find("ZX-DENIED-LAST") < text.find("ZX-FAIL-39"):
    bad.append("denial-not-in-order")
if "Newest first" not in text.split("\n")[0]:
    bad.append("the-order-is-not-announced")
print(",".join(bad) or "OK")')"
[ "$ORD_PROBLEMS" = "OK" ] && ok "failures, messages and statements come newest first, so the cut takes the oldest" \
  || bad "the digest drops the newest lines" "$ORD_PROBLEMS"

# ---------------------------------------------------------------------------
echo "brief: the ledger it reports on is the one this session writes"
# The path was fixed. Under `auto` the digest reported a shared file nobody had touched for 110
# days as UNSAVED work, or as missing, while the session kept its own ledger one name further.
LP="$TMP/brief-path"
_transcript "$LP" s.jsonl <<'PY'
[(90, "user", "work before the ledgers were written")]
PY
for n in session-ledger.md session-ledger.S1.md named-by-hand.md; do echo x > "$LP/proj/.claude/$n"; done
LP_PROBLEMS=""
_lp() {   # args: expected file, label, VAR=value pairs
  local want="$1" label="$2"; shift 2
  case "$(_digest "$LP" "$@")" in *"== CARRIERS =="$'\n'".claude/$want written "*", current"*) ;;
    *) LP_PROBLEMS="$LP_PROBLEMS,$label" ;; esac
}
_lp session-ledger.S1.md auto-ignores-the-session   SESSION_LEDGER_FILE=auto CLAUDE_CODE_SESSION_ID=S1
_lp session-ledger.md    auto-without-an-id         SESSION_LEDGER_FILE=auto
_lp session-ledger.md    auto-with-a-hostile-id     SESSION_LEDGER_FILE=auto CLAUDE_CODE_SESSION_ID=../S1
_lp named-by-hand.md     a-path-set-by-hand-ignored SESSION_LEDGER_FILE=.claude/named-by-hand.md
_lp session-ledger.md    unset-changed-its-meaning  CLAUDE_CODE_SESSION_ID=S1
[ -z "$LP_PROBLEMS" ] && ok "auto, a named path, a bad id and no setting resolve as they do in the hooks" \
  || bad "the digest judges a ledger the session does not use" "${LP_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "brief: it finds that ledger from wherever the shell stands"
# The hooks go to the checkout the session lives in. The digest runs where the last `cd` of the
# session left its shell, so it reported the ledger of a worktree nobody works in, or none at all,
# while the hooks kept the right one. It has to land where they land, name the path so that it can
# be opened from where it was asked, and write nothing: a hook takes the ledger of a session that
# moved along, a report does not.
WD_RES="$(python3 - "$KIT" "$TMP/brief-where" <<'PY'
import datetime, json, os, re, subprocess, sys
kit, base = sys.argv[1], os.path.realpath(os.path.dirname(sys.argv[2])) + "/brief-where"
clean = {k: v for k, v in os.environ.items() if not k.startswith(("SESSION_LEDGER_", "CLAUDE_", "GIT_"))}
now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")
def git(*args, cwd):
    subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", *args], cwd=cwd, env=clean,
                   check=True, capture_output=True)
problems = []
def case(name, lives, at, expect, ledgers=("main", "tree"), sid="S1", **more):
    home = os.path.join(base, name); main, tree = home + "/proj", home + "/trees/w"
    os.makedirs(main + "/src"); open(main + "/src/a", "w").write("a")
    git("init", "-q", cwd=main); git("add", ".", cwd=main); git("commit", "-qm", "a", cwd=main)
    git("worktree", "add", "-q", tree, cwd=main)
    where = {"main": main, "tree": tree, "main-sub": main + "/src", "tree-sub": tree + "/src"}
    for k in ledgers:
        os.makedirs(where[k] + "/.claude", exist_ok=True)
        for n in ("session-ledger.md", "session-ledger.S1.md", "mine.md", "project-state.md"):
            open(where[k] + "/.claude/" + n, "w").write("# L\n_session: S1_\n")
        os.makedirs(where[k] + "/.claude/log")
        open(where[k] + "/.claude/log/session-ledger-hook.log", "w").write(now[:19] + "+00:00 WARN LOG-OF-%s\n" % k)
    folder = "%s/cfg/projects/%s" % (home, re.sub(r"[^A-Za-z0-9]", "-", where[lives]))
    os.makedirs(folder)
    open(folder + "/S1.jsonl", "w").write(json.dumps({"type": "user", "timestamp": now, "cwd": where[lives],
                                                      "message": {"role": "user", "content": "work"}}) + "\n")
    env = dict(clean, HOME=home, CLAUDE_CONFIG_DIR=home + "/cfg", **more)
    if sid: env["CLAUDE_CODE_SESSION_ID"] = sid
    tree_of = lambda: sorted(os.path.join(d, f) for d, _, fs in os.walk(home) for f in fs if "/.git/" not in d + "/")
    before = tree_of()
    out = subprocess.run(["bash", kit + "/tools/brief-digest.sh", "24h"], cwd=where[at], env=env,
                         capture_output=True, text=True).stdout
    if tree_of() != before: problems.append(name + ":wrote-a-file")
    got = (re.search(r"^== CARRIERS ==\n(\S+)", out, re.M) or [0, "nothing"])[1]
    want = expect.replace("MAIN", main).replace("TREE", tree)
    if got != want: problems.append("%s:%s" % (name, got.replace(home + "/", "")))
    return out, main, tree
L = "/.claude/session-ledger.md"
out, main, tree = case("cd-into-the-worktree", "main", "tree", "MAIN" + L)
# The project state and the hook log lie beside the ledger and are read from the same place.
if "\n%s/.claude/project-state.md written" % main not in out: problems.append("the-project-state-stayed-behind")
if "LOG-OF-main" not in out or "LOG-OF-tree" in out: problems.append("the-hook-log-stayed-behind")
case("cd-out-of-the-worktree", "tree", "main", "TREE" + L)
case("below-the-project", "main", "main-sub", "MAIN" + L)
case("below-the-worktree", "tree", "tree-sub", "TREE" + L)
case("auto", "main", "tree", "MAIN/.claude/session-ledger.S1.md", SESSION_LEDGER_FILE="auto")
case("named-by-hand", "main", "tree", "MAIN/.claude/mine.md", SESSION_LEDGER_FILE=".claude/mine.md")
# The same shapes where nothing was wrong: at home the path stays short, an absolute one stays as it
# is, and a session nobody can identify is judged by the project its shell stands in.
case("at-home", "main", "main", L[1:])
case("at-home-in-the-worktree", "tree", "tree", L[1:])
case("absolute", "main", "tree", "/nowhere/mine.md", SESSION_LEDGER_FILE="/nowhere/mine.md")
case("no-id", "main", "tree", L[1:], sid=None)
case("moved-and-not-copied", "tree", "main", "TREE" + L, ledgers=("main",))
print(" ".join(problems) or "OK")
PY
)"
[ "$WD_RES" = "OK" ] && ok "from a worktree, a subfolder or the main checkout, it names the ledger the hooks use" \
  || bad "the digest follows a cd instead of the session" "$WD_RES"

# ---------------------------------------------------------------------------
echo "brief: a carrier nobody compared is not called current"
# Without a transcript there is nothing to count, and zero counted entries came out as
# "current", for a ledger 110 days old. The other direction stands in the check above, where a
# ledger younger than every entry IS current, and in the clock check, where it is UNSAVED.
NM="$TMP/brief-unmeasured"
mkdir -p "$NM/proj/.claude" "$NM/cfg/projects"
echo x > "$NM/proj/.claude/session-ledger.md"
NM_OUT="$(_digest "$NM")"
NM_PROBLEMS=""
case "$NM_OUT" in *"session-ledger.md written "*"NOT MEASURED"*) ;; *) NM_PROBLEMS="$NM_PROBLEMS,not-said" ;; esac
case "$NM_OUT" in *", current"*) NM_PROBLEMS="$NM_PROBLEMS,still-called-current" ;; esac
[ -z "$NM_PROBLEMS" ] && ok "with no transcript read, a carrier is reported as not measured" \
  || bad "an unmeasured carrier reads as a clean one" "${NM_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "brief: the digest counts what it can see and does not subtract the rest"
# "Never reported back" was starts minus notices. Notices that arrive during a turn are not in
# the entries it counts, and shell commands send the same ones, so the number was wrong in 38 of
# 58 real digests and told a user that eleven finished agents were lost. What stays is the count
# of start calls, each id once, because a forked session carries a copy of the entry.
BG="$TMP/brief-background"
for f in a b; do
  _transcript "$BG" "$f.jsonl" <<'PY'
[(60, "assistant", [{"type": "tool_use", "id": "t1", "name": "Agent"}, {"type": "tool_use", "id": "t2", "name": "Workflow"}]),
 (50, "user", "<task-notification><task-id>shell1</task-id></task-notification>"), (40, "user", "go on")]
PY
done
BG_OUT="$(_digest "$BG" | sed -n '/^== BACKGROUND ==$/{n;p;}')"
BG_PROBLEMS=""
case "$BG_OUT" in "2 agent or workflow start call(s)"*) ;; *) BG_PROBLEMS="$BG_PROBLEMS,starts-miscounted" ;; esac
case "$BG_OUT" in *"never reported back"*|*completion*) BG_PROBLEMS="$BG_PROBLEMS,claims-what-it-cannot-see" ;; esac
[ -z "$BG_PROBLEMS" ] && ok "start calls are counted once each, and nothing is claimed about completions" \
  || bad "the background line claims more than it measured" "${BG_PROBLEMS#,}: $BG_OUT"

# ---------------------------------------------------------------------------
echo "brief: the default budget holds a real digest, and the switch is documented"
# At 4000 characters, 156 of 163 real digests were cut. The number is read off a run and looked
# up in the list of operator switches, so the two cannot drift apart.
DEF="$(_digest "$NM" | sed -n '1s/.*Budget \([0-9]*\) characters.*/\1/p')"
DEF_PROBLEMS=""
[ "${DEF:-0}" -ge 16000 ] || DEF_PROBLEMS="$DEF_PROBLEMS,the-default-is-${DEF:-unreadable}"
grep -qE "SESSION_LEDGER_BRIEF_BUDGET +\(brief-digest, default $DEF:" "$KIT/context-manifest.example.yaml" \
  || DEF_PROBLEMS="$DEF_PROBLEMS,the-switch-list-does-not-say-$DEF"
[ -z "$DEF_PROBLEMS" ] && ok "the digest defaults to 16000 characters and the switch list says so" \
  || bad "the digest budget is too small or undocumented" "${DEF_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "probe: the grader anchors on the human turn, not on the last slash command"
# Reported from a foreign project and confirmed here: the anchor tested isinstance(content,
# str) on the assumption that a typed message is a plain string. It is the reverse. Counted
# in three real transcripts, typed messages are lists of text blocks (1478/544/152101) and
# the plain strings are command echoes and the continuation summary (27/33/5144). The window
# therefore opened at the last slash command, and tool calls from earlier work were charged
# to the answer. This plants both shapes and requires the later, typed one to win.
GRADE_LAB="$TMP/probe-anchor"
mkdir -p "$GRADE_LAB"
python3 - "$GRADE_LAB" <<'PY'
import json, os, sys
lab = sys.argv[1]
# The ORDER is the assertion. The command echo has to come first, the earlier file read
# second, the typed question third. Anchor on the echo and the read falls inside the window,
# which is the false YELLOW this fixes; anchor on the question and it does not.
rows = [
    # A plain string, and exactly what the old anchor picked as "the last human turn".
    {"type": "user", "message": {"content": "<command-name>/prove</command-name>"}},
    # Earlier work, before the question was even asked. Must not be charged to the answer.
    {"type": "assistant", "message": {"content": [
        {"type": "tool_use", "id": "t1", "name": "Read",
         "input": {"file_path": ".claude/session-ledger.md"}}]}},
    # The real question, typed, which arrives as a LIST of text blocks.
    {"type": "user", "message": {"content": [
        {"type": "text", "text": "What happened with approach RC-D1, and why?"}]}},
    # Answered from context: no tool_use at all after the human turn.
    {"type": "assistant", "message": {"content": [
        {"type": "text", "text": "RC-D1 was dropped, it needed a second roundtrip."}]}},
]
with open(os.path.join(lab, "t.jsonl"), "w", encoding="utf-8") as fh:
    for r in rows:
        fh.write(json.dumps(r) + "\n")
open(os.path.join(lab, "answer.txt"), "w", encoding="utf-8").write(
    "RC-D1 was dropped because it needed a second roundtrip.")
PY
# The probe keeps its state outside the measured project, under a slug of the working
# directory, so the fixture has to be written where the tool will look for it.
GRADE_HOME="$TMP/probe-home"
GRADE_SLUG="$(printf '%s' "$GRADE_LAB" | tr -c 'A-Za-z0-9' '-')"
mkdir -p "$GRADE_HOME/$GRADE_SLUG"
printf '%s' '[{"id":"RC-D1","q":"?","must":["roundtrip"],"class":"dropped"}]' \
  > "$GRADE_HOME/$GRADE_SLUG/recall.json"
GRADE_OUT="$(cd "$GRADE_LAB" && SESSION_LEDGER_PROBE_HOME="$GRADE_HOME" \
  bash "$KIT/tools/effect-probe.sh" recall-grade "$GRADE_LAB/answer.txt" "$GRADE_LAB/t.jsonl" 2>&1 \
  || true)"
case "$GRADE_OUT" in
  *GREEN*1*|*"GREEN 1"*) ok "the read before the question is not charged to the answer" ;;
  *) bad "the grader anchored on the wrong turn" "$(printf '%s' "$GRADE_OUT" | tail -2 | tr '\n' ' ')" ;;
esac

# ---------------------------------------------------------------------------
echo "hooks: asking for the checkpoint in words still works after a compaction"
# The skill description carries trigger phrases, and that is the friendly path. It is also
# the one piece of startup content a compaction does not restore, so from the second
# compaction of a session the phrase route is gone while the user keeps typing the same
# words. A hook is configuration and survives, so the route lives there too. Both halves are
# checked: it fires on the intent, and it stays quiet on a discussion ABOUT the checkpoint,
# because injecting "go rewrite three files now" into a design conversation is worse than
# not firing at all.
_fire_prompt() {
  printf '{"prompt":%s}' "$(python3 -c 'import json,sys;print(json.dumps(sys.argv[1]))' "$1")" \
    | bash "$KIT/hooks/prompt-checkpoint.sh" 2>/dev/null
}
TRIGGER_PROBLEMS=""
for phrase in "compact vorbereiten" "prepare for compact" "kontext sichern" "run the checkpoint"; do
  [ -n "$(_fire_prompt "$phrase")" ] || TRIGGER_PROBLEMS="$TRIGGER_PROBLEMS,silent-on:$phrase"
done
for phrase in "wo stehen wir" "what happened last night" \
  "Should the checkpoint also sync the plan file, or is it enough that it writes the ledger and leaves the rest to the lint? That is a design question and must not fire anything."; do
  [ -z "$(_fire_prompt "$phrase")" ] || TRIGGER_PROBLEMS="$TRIGGER_PROBLEMS,false-positive"
done
# It must never block or rewrite the prompt: the only permitted shape is additionalContext.
FIRED="$(_fire_prompt "compact vorbereiten")"
case "$FIRED" in *additionalContext*) ;; *) TRIGGER_PROBLEMS="$TRIGGER_PROBLEMS,wrong-delivery" ;; esac
case "$FIRED" in *'"decision"'*|*'"block"'*) TRIGGER_PROBLEMS="$TRIGGER_PROBLEMS,it-blocks-the-prompt" ;; esac
# And the instruction has to name the skill file, because the case it exists for is exactly
# the one where the skill is no longer in the model's list.
case "$FIRED" in *"skills/checkpoint/SKILL.md"*) ;; *) TRIGGER_PROBLEMS="$TRIGGER_PROBLEMS,no-fallback-path" ;; esac
[ -z "$(SESSION_LEDGER_PROMPT_TRIGGER=off _fire_prompt "compact vorbereiten")" ] \
  || TRIGGER_PROBLEMS="$TRIGGER_PROBLEMS,off-switch-does-not-switch-off"
[ -z "$TRIGGER_PROBLEMS" ] && TRIGGER_PROBLEMS="OK"
[ "$TRIGGER_PROBLEMS" = "OK" ] && ok "the phrase fires a checkpoint, a discussion about it does not" \
                               || bad "the prompt trigger misjudges" "$TRIGGER_PROBLEMS"

# ---------------------------------------------------------------------------
echo "docs: every phrase the README advertises actually fires the hook"
# The list above is typed here, so it can only ever check the phrases someone thought of
# while writing the test. The phrases a READER will type are the ones printed in the README,
# and those are a different list that nobody was checking. Measured: the README promised the
# trigger worked "in any language" while the matcher held patterns for two, so a French or
# Spanish user got silence from a documented feature. The advertised phrases are therefore
# read out of the README itself, which means a new example in the docs is covered the moment
# it is written, and a phrase that is only aspirational goes red instead of shipping.
ADVERTISED="$(python3 - "$KIT" <<'PY'
import os, re, sys
kit = sys.argv[1]
text = open(os.path.join(kit, "README.md"), encoding="utf-8").read()
# The paragraph that tells the reader what to say. Bounded to it, because quoted strings
# elsewhere in the README are prose, not promises.
m = re.search(r'\*\*Or just say it\.\*\*(.+?)\n\n', text, re.S)
print("\n".join(re.findall(r'"([^"\n]+)"', m.group(1))) if m else "")
PY
)"
ADVERT_PROBLEMS=""
[ -n "$ADVERTISED" ] || ADVERT_PROBLEMS=",readme-paragraph-not-found"
printf '%s\n' "$ADVERTISED" | while IFS= read -r phrase; do
  [ -n "$phrase" ] || continue
  [ -n "$(_fire_prompt "$phrase")" ] || printf '%s' ",advertised-but-silent:$phrase"
done > "$TMP/advert.txt"
ADVERT_PROBLEMS="$ADVERT_PROBLEMS$(cat "$TMP/advert.txt")"
[ -z "$ADVERT_PROBLEMS" ] && ADVERT_PROBLEMS="OK"
[ "$ADVERT_PROBLEMS" = "OK" ] && ok "the phrases the README prints are the phrases that work" \
                              || bad "the docs advertise a trigger the hook does not have" "$ADVERT_PROBLEMS"

# ---------------------------------------------------------------------------
echo "tools: the instructions locate the scripts instead of guessing at them"
# Measured on a standalone install: the skill named tools/brief-digest.sh and mentioned
# .claude/tools/ only as an aside, so /brief opened with a wrong path error, then a search for
# the file, then the real call. Three tool calls and a permission prompt for one report. A
# guessed path is a defect of the instruction, not of the reader, so the shipped line resolves
# the install itself and this checks that it does, in a layout where only one of them exists.
#
# WHY THIS EXECUTES THE LINE INSTEAD OF GREPPING FOR IT. The previous version demanded the
# substring CLAUDE_PLUGIN_ROOT in all three files and then ran the line in two layouts, both
# of which exist only inside this checkout. Both halves were wrong at once. That variable is
# substituted for HOOK commands; it is empty in a Bash call the model makes, so the plugin
# branch of the line could never resolve, and the assertion pinned the defect in place rather
# than catching it. Measured in a foreign project on 2026-08-15 and again on 2026-08-16: the
# line picked the project's own tools/ and the call exited 127, both times, and the model
# rescued itself by hand with the cache path. So the line is now taken out of each shipped
# file and executed, in four layouts. Two of them are the ones that were failing in the field:
# `plugin` is what a stranger gets, and `partial` is half a copy.
RESOLVE_PROBLEMS=""
# A cache that looks like the real one. CLAUDE_CONFIG_DIR points the shipped line at it, the
# same lever the degradation check further down uses.
PLUGCFG="$TMP/resolve-plugincache"
PLUGTOOLS="$PLUGCFG/plugins/cache/context-kit/context-kit/1.0.0/tools"
mkdir -p "$PLUGTOOLS"
printf 'echo REACHED\n' > "$PLUGTOOLS/brief-digest.sh"
printf 'echo REACHED\n' > "$PLUGTOOLS/effect-probe.sh"
EMPTYCFG="$TMP/resolve-nocache"; mkdir -p "$EMPTYCFG"
# EIGHT versions in the cache, which is exactly what five releases in one day leave behind.
# REPORTED FROM THE FIELD ON 2026-08-19 as a broken shell alias, and measured here to be the
# larger half of the same defect: the resolver globs the cache and BREAKS on the first hit,
# and a shell glob sorts lexically, so `1.0.0` wins over `1.5.1`. A plugin user who has ever
# updated has been running the digest they first installed, silently, and every fix to these
# tools since has never reached them. The oldest version therefore says WRONG here, and only
# the newest says REACHED.
PLUGCFG_MULTI="$TMP/resolve-plugincache-multi"
rm -rf "$PLUGCFG_MULTI"
python3 - "$PLUGCFG_MULTI" <<'PYCACHE'
import os, sys
root = sys.argv[1]
vers = ["1.0.0", "1.1.0", "1.2.0", "1.3.0", "1.3.1", "1.4.0", "1.5.0", "1.5.1"]
for i, v in enumerate(vers):
    d = os.path.join(root, "plugins/cache/context-kit/context-kit", v, "tools")
    os.makedirs(d)
    body = "echo REACHED\n" if v == vers[-1] else "echo WRONG\n"
    for name in ("brief-digest.sh", "effect-probe.sh"):
        open(os.path.join(d, name), "w").write(body)
    # An update writes a new directory, so the newest version is the newest on disk. Set it
    # explicitly rather than relying on the order these lines happen to run in: eight
    # directories created inside one second can tie, and a tie is decided by nothing.
    os.utime(d, (1000000 + i * 1000, 1000000 + i * 1000))
    os.utime(os.path.dirname(d), (1000000 + i * 1000, 1000000 + i * 1000))
PYCACHE
for f in skills/brief/SKILL.md commands/prove.md; do
  case "$f" in
    *prove*) SCRIPT="effect-probe.sh"; OTHER="brief-digest.sh"; TAIL='; bash "$P"' ;;
    *)       SCRIPT="brief-digest.sh"; OTHER="effect-probe.sh"; TAIL='' ;;
  esac
  # A bare relative call is what sent the model down the wrong path in the first place.
  grep -qE 'bash (tools|\.claude/tools)/(brief-digest|effect-probe)\.sh' "$KIT/$f" \
    && RESOLVE_PROBLEMS="$RESOLVE_PROBLEMS,$f-still-names-a-bare-path"
  # Matched by shape, not by wording, so a rewrite of the line does not silently stop being
  # tested: an assignment or a loop, on one line, naming the script.
  LINE="$(grep -h -m1 -E "^[[:space:]]*.?(T=|P=|for d in).*$SCRIPT" "$KIT/$f" \
          | sed -e 's/^[[:space:]]*//' -e 's/^`//' -e 's/`$//' -e 's/\$ARGUMENTS//')"
  if [ -z "$LINE" ]; then
    RESOLVE_PROBLEMS="$RESOLVE_PROBLEMS,$f-has-no-resolver-line"
    continue
  fi
  for layout in standalone delivery plugin partial plugin-stale; do
    LAB="$TMP/resolve-$(printf '%s' "$f" | tr '/.' '--')-$layout"; rm -rf "$LAB"; mkdir -p "$LAB"
    CFG="$EMPTYCFG"
    case "$layout" in
      standalone) mkdir -p "$LAB/.claude/tools"; printf 'echo REACHED\n' > "$LAB/.claude/tools/$SCRIPT" ;;
      delivery)   mkdir -p "$LAB/tools";         printf 'echo REACHED\n' > "$LAB/tools/$SCRIPT" ;;
      # What a stranger gets: nothing of the kit in the project, the kit in a plugin cache, and
      # a tools/ directory that belongs to the project. This is the measured failure.
      plugin)     mkdir -p "$LAB/tools"; printf 'x = 1\n' > "$LAB/tools/unrelated.py"; CFG="$PLUGCFG" ;;
      # Half a copy: .claude/tools exists and holds the OTHER script. Also measured, in the
      # same project, after someone copied one file by hand to make the line work once.
      partial)    mkdir -p "$LAB/.claude/tools"; printf 'echo WRONG\n' > "$LAB/.claude/tools/$OTHER"; CFG="$PLUGCFG" ;;
      # The same stranger, one plugin update later. Nothing else differs.
      plugin-stale) mkdir -p "$LAB/tools"; printf 'x = 1\n' > "$LAB/tools/unrelated.py"; CFG="$PLUGCFG_MULTI" ;;
    esac
    # Separated by ";" and not by "&&" on purpose: a resolver that probes for paths reports a
    # non zero status for the ones that do not exist, and under `set -o pipefail` that status
    # is the pipeline's. Chaining on it would test this suite's shell options, not the line.
    GOT="$(cd "$LAB"; CLAUDE_CONFIG_DIR="$CFG"; export CLAUDE_CONFIG_DIR; eval "$LINE$TAIL" 2>/dev/null)"
    [ "$GOT" = "REACHED" ] || RESOLVE_PROBLEMS="$RESOLVE_PROBLEMS,$f-$layout-not-resolved"
  done
done
[ -z "$RESOLVE_PROBLEMS" ] && RESOLVE_PROBLEMS="OK"
[ "$RESOLVE_PROBLEMS" = "OK" ] && ok "the documented line finds the scripts on every install path" \
                               || bad "an instruction still guesses where the tools live" "$RESOLVE_PROBLEMS"

# ---------------------------------------------------------------------------
echo "docs: every knob the delivery documents is one a shipped script reads"
# The defect this catches is a removal that stops halfway: a check and its env switch are
# deleted, one line of documentation survives, and the kit goes on advertising a knob that
# nothing reads. A reader who sets it gets silence, and silence is exactly what a working
# setting also looks like. Nothing here measured that before 1.7.0, which is the release
# that removed a knob and needed the check.
#
# DERIVED ON BOTH SIDES, never typed: the names come out of the documentation, the readers
# out of the shipped scripts, and the answer is the difference between the two sets. A typed
# list of knobs is a claim about the moment it was typed, and the entry it misses is the
# newest one.
#
# CHANGELOG.md and EVALUATION.md are the one subtraction, because both are records. An
# entry that says a knob was removed has to keep naming it, or the record stops being one.
KNOBS="$(python3 - "$KIT" <<'PY'
import os, re, sys
kit = sys.argv[1]
PAT = re.compile(r"SESSION_LEDGER_[A-Z0-9_]+")
def names(paths):
    out = set()
    for p in paths:
        with open(p, encoding="utf-8", errors="replace") as fh:
            out |= set(PAT.findall(fh.read()))
    return out
def tree(*dirs):
    for d in dirs:
        for root, _, fs in os.walk(os.path.join(kit, d)):
            for f in fs:
                if f != ".DS_Store":
                    yield os.path.join(root, f)
docs = [os.path.join(kit, f) for f in
        ("README.md", "GUIDE.md", "settings-snippet.json",
         "context-manifest.example.yaml", "CLAUDE.example.md")
        if os.path.isfile(os.path.join(kit, f))]
docs += list(tree("skills", "commands"))
documented = names(docs)
# Self-probe before the difference is trusted. An empty result has two causes, no dangling
# knob and a pattern that matched nothing at all, and only one of them is good news.
if "SESSION_LEDGER_PROJECT_STATE" not in documented:
    print("the-pattern-finds-no-knob-that-is-certainly-there")
    raise SystemExit
read = names(tree("hooks", "tools"))
dangling = sorted(documented - read)
print(",".join("documented-but-unread:" + k for k in dangling) if dangling else "OK")
PY
)"
[ "$KNOBS" = "OK" ] && ok "every documented env knob is read by a script that ships" \
                    || bad "the docs advertise a knob nothing reads" "$KNOBS"

# ---------------------------------------------------------------------------
echo "install: the printed blocks warn, install and uninstall when actually run"
# The install block used to be five `cp -R` lines, which overwrite a file of the same name
# without a word, and the names this kit claims are brief, checkpoint, prove and
# session-ledger. Nothing in README or GUIDE mentioned collisions, backups or removal.
# This runs the blocks as printed, in a project that owns one of those names, because a
# documented command that nobody executes is exactly the class of defect being fixed here.
# It also caught two real ones on the first run: `cp -R hooks/.` carried hooks.json, which
# belongs to the plugin wiring, and the uninstall then left it behind.
INST_PROBLEMS=""
_readme_block() {  # first fenced bash block whose body matches $1
  awk -v pat="$1" 'BEGIN{RS="```"} /^bash/ && $0 ~ pat {print substr($0,6); exit}' "$KIT/README.md"
}
CHECK_B="$(_readme_block 'WOULD OVERWRITE'          | sed "s|KIT=path/to/context-kit|KIT=$KIT|")"
INST_B="$( _readme_block 'kit-manifest .claude/'    | sed "s|KIT=path/to/context-kit|KIT=$KIT|")"
UNINST_B="$(_readme_block 'ledger-lint-state'       | sed "s|KIT=path/to/context-kit|KIT=$KIT|")"
for pair in "collision-check:$CHECK_B" "install:$INST_B" "uninstall:$UNINST_B"; do
  [ -n "${pair#*:}" ] || INST_PROBLEMS="$INST_PROBLEMS,${pair%%:*}-block-not-in-readme"
done
if [ -n "$CHECK_B" ] && [ -n "$INST_B" ] && [ -n "$UNINST_B" ]; then
  # A project that already owns one of the names the kit claims.
  LABA="$TMP/install-collide"; rm -rf "$LABA"; mkdir -p "$LABA/.claude/commands"
  printf 'mine\n' > "$LABA/.claude/commands/prove.md"
  WARN="$(cd "$LABA" && KIT="$KIT" bash -c "$CHECK_B" 2>&1)"
  printf '%s' "$WARN" | grep -q 'commands/prove.md' \
    || INST_PROBLEMS="$INST_PROBLEMS,check-does-not-name-the-collision"

  # A project with no collision: install, then uninstall, and see what survives either way.
  LABB="$TMP/install-clean"; rm -rf "$LABB"; mkdir -p "$LABB/.claude/hooks"
  printf 'mine\n' > "$LABB/.claude/hooks/my-own.sh"
  QUIET="$(cd "$LABB" && KIT="$KIT" bash -c "$CHECK_B" 2>&1)"
  [ -z "$QUIET" ] || INST_PROBLEMS="$INST_PROBLEMS,check-warns-about-nothing"
  ( cd "$LABB" && KIT="$KIT" bash -c "$INST_B" ) >/dev/null 2>&1
  [ -f "$LABB/.claude/hooks/ledger-lint.sh" ]  || INST_PROBLEMS="$INST_PROBLEMS,install-left-out-a-hook"
  [ -f "$LABB/.claude/tools/brief-digest.sh" ] || INST_PROBLEMS="$INST_PROBLEMS,install-left-out-a-tool"
  [ -f "$LABB/.claude/.kit-manifest" ]         || INST_PROBLEMS="$INST_PROBLEMS,install-left-out-the-manifest"
  [ -x "$LABB/.claude/hooks/ledger-lint.sh" ]  || INST_PROBLEMS="$INST_PROBLEMS,install-did-not-set-the-mode"
  # hooks.json is the plugin wiring and has no meaning in a standalone install.
  [ -f "$LABB/.claude/hooks/hooks.json" ]      && INST_PROBLEMS="$INST_PROBLEMS,install-copied-the-plugin-wiring"
  # The mode glob would have caught this file too.
  [ -x "$LABB/.claude/hooks/my-own.sh" ]       && INST_PROBLEMS="$INST_PROBLEMS,install-chmodded-a-foreign-script"
  if command -v python3 >/dev/null 2>&1; then
    ( cd "$LABB" && python3 .claude/hooks/kit_integrity.py .claude >/dev/null 2>&1 )
    [ $? -eq 0 ] || INST_PROBLEMS="$INST_PROBLEMS,fresh-install-does-not-match-its-own-manifest"
  fi
  ( cd "$LABB" && KIT="$KIT" bash -c "$UNINST_B" ) >/dev/null 2>&1
  LEFT="$(cd "$LABB" && find .claude -type f | sed 's|^\./||' | grep -v 'my-own.sh' || true)"
  [ -z "$LEFT" ] || INST_PROBLEMS="$INST_PROBLEMS,uninstall-left-$(printf '%s' "$LEFT" | tr '\n' '+' | tr -d ' ')"
  [ -f "$LABB/.claude/hooks/my-own.sh" ] || INST_PROBLEMS="$INST_PROBLEMS,uninstall-removed-a-foreign-file"

  # AN UPDATE RUNS THIS SAME BLOCK, and the README promises next to it that an update "leaves
  # alone" what a project adopted on purpose. Found here on 2026-08-19, not reported: the
  # integrity check honours `.kit-adopted` and the copy block never read it, so exactly one
  # half of a two-clause promise was true. Two real installations carried 16 and 10 such
  # lines, deliberate decisions that the documented update would have replaced without a word.
  # The format is the one the integrity check parses: a path, and the reason after a `#`.
  LABC="$TMP/install-adopted"; rm -rf "$LABC"; mkdir -p "$LABC/.claude/hooks"
  printf 'ZX-ADOPTED-KEEP\n' > "$LABC/.claude/hooks/ledger-lint.sh"
  printf '# what this project took over\nhooks/ledger-lint.sh  # kept by decision\n' \
    > "$LABC/.claude/.kit-adopted"
  ( cd "$LABC" && KIT="$KIT" bash -c "$INST_B" ) >/dev/null 2>&1
  grep -q ZX-ADOPTED-KEEP "$LABC/.claude/hooks/ledger-lint.sh" 2>/dev/null \
    || INST_PROBLEMS="$INST_PROBLEMS,update-overwrote-an-adopted-file"
  # And it still has to do its job for everything the list does NOT name, or the protection
  # would be bought by turning the update into a no-op.
  [ -f "$LABC/.claude/tools/brief-digest.sh" ] \
    || INST_PROBLEMS="$INST_PROBLEMS,the-adopted-list-stopped-the-rest-of-the-copy"
  # Without the list the same file IS replaced, or "adopted" would mean nothing at all.
  LABD="$TMP/install-notadopted"; rm -rf "$LABD"; mkdir -p "$LABD/.claude/hooks"
  printf 'ZX-ADOPTED-KEEP\n' > "$LABD/.claude/hooks/ledger-lint.sh"
  ( cd "$LABD" && KIT="$KIT" bash -c "$INST_B" ) >/dev/null 2>&1
  grep -q ZX-ADOPTED-KEEP "$LABD/.claude/hooks/ledger-lint.sh" 2>/dev/null \
    && INST_PROBLEMS="$INST_PROBLEMS,an-unlisted-file-survived-the-update"
fi
[ -z "$INST_PROBLEMS" ] && INST_PROBLEMS="OK"
[ "$INST_PROBLEMS" = "OK" ] && ok "install and uninstall do what the README says they do" \
                            || bad "the documented install is not what actually happens" "$INST_PROBLEMS"

# ---------------------------------------------------------------------------
echo "brief: without python3 it says so, instead of reporting a quiet nothing"
# The kit's standing rule for degradation. Without python3 the transcript half is
# unreachable, and a digest that then prints an empty but well formed report would read as
# "nothing happened" when the truth is "nothing was looked at".
# The fake python3 EXISTS and fails, which is the harder case: a presence check on PATH would
# wave it through, every extraction would then return nothing, and the digest would print a
# well formed empty report. That was the first implementation, and this assertion changed it.
DEG_BIN="$TMP/brief-nopy"; mkdir -p "$DEG_BIN"
printf '#!/bin/sh\nexit 127\n' > "$DEG_BIN/python3"; chmod +x "$DEG_BIN/python3"
DEG_OUT="$(cd "$PROBE/proj" && PATH="$DEG_BIN:$PATH" CLAUDE_CONFIG_DIR="$PROBE/cfg" \
           bash "$KIT/tools/brief-digest.sh" 2>/dev/null)"
DEG_PROBLEMS=""
printf '%s' "$DEG_OUT" | grep -q "INCOMPLETE" || DEG_PROBLEMS="$DEG_PROBLEMS,no-incomplete-marker"
printf '%s' "$DEG_OUT" | grep -qi "python3"   || DEG_PROBLEMS="$DEG_PROBLEMS,does-not-name-the-cause"
[ -n "$DEG_OUT" ]                             || DEG_PROBLEMS="$DEG_PROBLEMS,said-nothing-at-all"
[ -z "$DEG_PROBLEMS" ] && DEG_PROBLEMS="OK"
[ "$DEG_PROBLEMS" = "OK" ] && ok "with a broken python3 the digest declares itself incomplete" \
                           || bad "the digest degraded silently" "$DEG_PROBLEMS"

# ---------------------------------------------------------------------------
echo "brief: one file, three blocks, and a ceiling on both"
# Fifty real briefs: 47 longer than the 25 lines they were told to keep, what waits on the reader
# in line 17, and 14063 characters of instruction behind each. The skill had grown in every one of
# its ten commits, so the ceiling holds the file as well as the report.
BLOCK_PROBLEMS="$(python3 - "$KIT" <<'PY'
import os, sys
kit = sys.argv[1]
text = open(os.path.join(kit, "skills/brief/SKILL.md"), encoding="utf-8").read()
seen = [text.find("**%s**" % n) for n in ("From you", "Next", "Problems")]
bad = []
if -1 in seen or seen != sorted(seen):
    bad.append("the-three-blocks-are-missing-or-out-of-order")
for label, words in (("no-ceiling-on-the-report", "at most 1200 characters"),
                     ("an-identifier-may-stand-for-the-change", "identifier stand in"),
                     ("the-cut-vanishes", "counted and located"),
                     ("the-restored-block-stands-for-the-file", "ledger FILE from disk")):
    if words not in " ".join(text.split()):
        bad.append(label)
if len(text) > 2500:
    bad.append("the-skill-grew-to-%d-characters" % len(text))
if os.path.exists(os.path.join(kit, "commands/brief.md")):
    bad.append("a-second-carrier-is-back")
print(",".join(bad) if bad else "OK")
PY
)"
[ "$BLOCK_PROBLEMS" = "OK" ] && ok "the briefing is one short file: what waits on you, what comes next, what is wrong" \
                             || bad "the briefing grew again, or lost a block" "$BLOCK_PROBLEMS"

# ---------------------------------------------------------------------------
echo "ledger: the hook and the skill agree on what makes the model write"
# Same shape of defect as the briefing blocks, and it happened while NEXT was demoted to a
# ride-along: the primed protocol had already dropped TASK as a trigger while the skill still
# listed it, so the two documents asked for different behaviour. It is not cosmetic. The hook
# is what the model sees unprompted at every session start, the skill is what it reads when it
# looks closer, and a section that is a trigger in one and not the other gets written on
# nobody's schedule.
APPEND_PROBLEMS="$(python3 - "$KIT" <<'PY'
import os, re, sys
kit = sys.argv[1]
bad = []
TRIGGERS = ("DECIDED", "VERIFIED", "OPEN", "DROPPED", "TASK")

# The hook side names its sections literally, so it can be read literally. Mentioning a
# section is not enough, though: the first cut of this check only asked whether TASK appeared
# somewhere in the protocol, and it stayed green against a protocol that had moved TASK into
# the ride-along clause. So the two clauses are separated and read against each other.
hook = open(os.path.join(kit, "hooks/session-start-prime.sh"), encoding="utf-8").read()
proto = " ".join(re.findall(r'^_add "(.*)"$', hook, re.M))
MARKER = "Append only on an event:"
sentences = re.split(r"(?<=\.)\s+", proto)
ride = [s for s in sentences if re.search(r"\brides? along\b", s)]
events = [s for s in sentences if MARKER in s]
if not ride:
    bad.append("hook-does-not-mark-NEXT-as-ride-along")
elif not events:
    bad.append("hook-has-no-event-list")
elif ride[0] is events[0]:
    # One sentence carrying both is not a wording preference, it is unreadable as a rule:
    # nothing then says whether a section named in it is a trigger or a passenger.
    bad.append("hook-runs-the-event-list-and-the-ride-along-clause-together")
else:
    listed = events[0][events[0].index(MARKER) + len(MARKER):]
    for s in TRIGGERS:
        if s not in listed:
            bad.append("hook-drops-trigger-%s" % s)
        if s in ride[0]:
            bad.append("hook-demotes-%s-to-ride-along" % s)
    if "NEXT" not in ride[0]:
        bad.append("hook-ride-along-clause-does-not-name-NEXT")
    if "NEXT" in listed:
        bad.append("hook-still-lists-NEXT-as-a-trigger")

# The skill side writes its triggers as prose bullets, so the invariant it can carry is the
# split itself: TASK is a bullet, NEXT is not one anywhere, and NEXT is named as riding along.
skill = open(os.path.join(kit, "skills/session-ledger/SKILL.md"), encoding="utf-8").read()
m = re.search(r"^## When to append$(.*?)^## ", skill, re.M | re.S)
if not m:
    bad.append("skill-has-no-when-to-append-section")
else:
    body = m.group(1)
    bullets = "\n".join(l for l in body.splitlines() if l.startswith("- "))
    if "TASK" not in bullets:
        bad.append("skill-drops-TASK-as-a-trigger")
    if "NEXT" in bullets:
        bad.append("skill-still-lists-NEXT-as-a-trigger")
    if "rides along" not in body:
        bad.append("skill-does-not-mark-NEXT-as-ride-along")
print(",".join(bad) if bad else "OK")
PY
)"
[ "$APPEND_PROBLEMS" = "OK" ] && ok "hook and skill name the same append triggers, with NEXT riding along" \
                              || bad "the two documents ask for different write behaviour" "$APPEND_PROBLEMS"

# ---------------------------------------------------------------------------
echo "install: the two CLAUDE.md blocks exist once, and the README quotes them exactly"
# The kit tells other people not to keep an unwatched second copy of anything, so it may not
# keep one itself. The blocks live in CLAUDE.example.md; the README shows the same text so a
# reader can copy it without opening a second file. That is a duplicate, therefore it gets a
# watcher instead of a promise. Both pieces are load bearing: without the canary line the
# model never learns to fall back to the file when a hook loses its race, and without the
# PLAN line it declines instead of reading the project state.
BLOCKS_PROBLEMS="$(python3 - "$KIT" <<'PY'
import os, re, sys
kit = sys.argv[1]
bad = []
path = os.path.join(kit, "CLAUDE.example.md")
if not os.path.exists(path):
    print("example-file-missing"); raise SystemExit
example = open(path, encoding="utf-8").read().strip()
for needle, label in (("CTX-LEDGER-RESTORED", "canary-line"),
                      ("`PLAN`", "project-state-pointer"),
                      ("# Compact instructions", "compact-instructions")):
    if needle not in example:
        bad.append("example-misses-" + label)
readme = open(os.path.join(kit, "README.md"), encoding="utf-8").read()
quoted = [b.strip() for b in re.findall(r"```markdown\n(.*?)```", readme, re.S)]
body = example.split("-->", 1)[-1].strip()
if not any(q == body for q in quoted):
    bad.append("readme-quote-differs-from-the-example-file")
# Nothing in this kit may hand a reader a line that replaces a CLAUDE.md they already have.
# That file carries their own rules; this only adds two blocks to it. So every instruction
# about it has to append, and a single redirect or a copy over it is a defect.
for text, where in ((readme, "readme"), (example, "example")):
    for m in re.findall(r"^.*CLAUDE\.md.*$", text, re.M):
        if re.search(r">\s*CLAUDE\.md", m) and ">>" not in m:
            bad.append("%s-truncates-an-existing-CLAUDE.md" % where)
        if re.search(r"\b(cp|mv)\b[^\n]*\bCLAUDE\.md\b", m):
            bad.append("%s-overwrites-an-existing-CLAUDE.md" % where)
print(",".join(bad) if bad else "OK")
PY
)"
[ "$BLOCKS_PROBLEMS" = "OK" ] && ok "the CLAUDE.md blocks are one text, and the README copy still matches it" \
                              || bad "the instruction blocks drifted" "$BLOCKS_PROBLEMS"

# ---------------------------------------------------------------------------
echo "probe: the answer key must not be readable inside the project it measures"
# The defect this locks down was found in a live run, not by reading. The probe kept its
# state in .claude/.effect-probe, inside the project. The checkpoint's job is to inventory
# every durable store it can find, so it found recall.json, read the questions and the
# required keywords, and wrote "answer the kit's recall probe" into NEXT. The following
# measurement was then taken from a model that knew the answers and knew it was being
# tested. Ten earlier passes never surfaced it, because none of them inventoried that
# thoroughly. So: after planting, nothing under the project may carry a question or a
# keyword. Only the planted ledger lines may mention the token at all.
PLAB="$TMP/probe-isolation"
rm -rf "$PLAB"; mkdir -p "$PLAB/.claude"
printf '# Session Ledger\n\n## TASK\nX\n\n## NEXT\nY\n\n## OPEN\n\n## DECIDED\n\n## VERIFIED\n\n## DROPPED\n\n## PLAN\n' \
  > "$PLAB/.claude/session-ledger.md"
PROBE_HOME="$TMP/probe-home"
(cd "$PLAB" && SESSION_LEDGER_PROBE_HOME="$PROBE_HOME" \
   bash "$KIT/tools/effect-probe.sh" recall-plant >/dev/null 2>&1)
ISO_PROBLEMS="$(python3 - "$PLAB" "$PROBE_HOME" <<'PY'
import os, sys
proj, home = sys.argv[1], sys.argv[2]
bad = []
# The answer key has to exist somewhere, or the probe cannot grade later.
if not os.path.isdir(home) or not os.listdir(home):
    bad.append("state-was-not-written-outside-at-all")
# and it must not be reachable from inside the project.
leak = ["What happened with approach", '"must"', "class\": \"dropped\""]
for root, dirs, files in os.walk(proj):
    for f in files:
        p = os.path.join(root, f)
        try:
            text = open(p, encoding="utf-8", errors="replace").read()
        except OSError:
            continue
        for needle in leak:
            if needle in text:
                bad.append("leaks-into-project:%s" % os.path.relpath(p, proj))
                break
print(",".join(sorted(set(bad))) if bad else "OK")
PY
)"
[ "$ISO_PROBLEMS" = "OK" ] && ok "the probe keeps its questions and keywords out of the measured project" \
                          || bad "the probe can be read by what it measures" "$ISO_PROBLEMS"

# ---------------------------------------------------------------------------
echo "install: the standalone recipe copies every directory a command reaches into"
# Found by a user typing the command and getting "No matching commands". Two defects at once,
# both invisible from inside a working checkout. The recipe never copied tools/, while two
# commands call into .claude/tools/, so /prove and /brief were broken on that path from the
# day they shipped. And nothing told the reader that skill and command directories are read
# at startup, so a fresh install looks broken until /reload-skills runs. A recipe is only
# right if following it literally produces a working install.
#
# It used to read the recipe and look for `mkdir .claude/<dir>` and `cp -R <dir>/.`, which
# tied the check to one wording: rewriting the recipe into a derived file list broke the
# assertion while the recipe itself got better. So it now RUNS the block and looks at the
# directories that exist afterwards. Same question, no opinion about how it is written.
# Matched positively, on a token the block must contain, and not by testing the variable for
# emptiness: an extractor that breaks returns nothing, and "nothing" must not be the shape
# that passes. Same rule the meta check at the end of this file enforces.
RECIPE_B="$(_readme_block 'kit-manifest .claude/' | sed "s|KIT=path/to/context-kit|KIT=$KIT|")"
case "$RECIPE_B" in
  *.kit-manifest*) HAVE_RECIPE=yes ;;
  *)               HAVE_RECIPE=no ;;
esac
if [ "$HAVE_RECIPE" = "no" ]; then
  INSTALL_PROBLEMS="recipe-block-not-in-readme"
else
  LABR="$TMP/recipe-lab"; rm -rf "$LABR"; mkdir -p "$LABR"
  ( cd "$LABR" && KIT="$KIT" bash -c "$RECIPE_B" ) >/dev/null 2>&1
  INSTALL_PROBLEMS="$(python3 - "$KIT" "$LABR" <<'PY'
import os, re, sys
kit, lab = sys.argv[1], sys.argv[2]
readme = open(os.path.join(kit, "README.md"), encoding="utf-8").read()
bad = []
# Every .claude/<dir> a delivered command or skill reaches into has to exist AND hold files
# after the recipe ran, or the recipe hands the reader a broken install. The trailing class
# is deliberately wide: a path can appear as .claude/tools/x, "\.claude/tools" or bare.
# The leading class is NOT wide, and that is a correction: a path anchored at the home
# directory or at the root is a different directory that happens to share the name, and
# the derived set swallowed it. Naming ~/.claude/plans, which the harness owns and no
# install recipe may create, put the recipe in the red for a sentence that was right.
wanted = set()
for sub in ("commands", "skills"):
    base = os.path.join(kit, sub)
    for root, _, files in os.walk(base):
        for f in files:
            if not f.endswith(".md"):
                continue
            text = open(os.path.join(root, f), encoding="utf-8").read()
            wanted |= set(re.findall(r'(?<![~/])\.claude/([a-z][a-z0-9-]*)(?:[/"\s]|$)', text))
for d in sorted(wanted):
    p = os.path.join(lab, ".claude", d)
    if not os.path.isdir(p):
        bad.append("recipe-never-creates:%s" % d)
    elif not os.listdir(p):
        bad.append("recipe-never-fills:%s" % d)
if "/reload-skills" not in readme:
    bad.append("recipe-never-says-how-to-load-the-commands")
print(",".join(sorted(set(bad))) if bad else "OK")
PY
)"
fi
[ "$INSTALL_PROBLEMS" = "OK" ] && ok "following the standalone recipe literally yields a working install" \
                              || bad "the standalone recipe is incomplete" "$INSTALL_PROBLEMS"

# ---------------------------------------------------------------------------
echo "integrity: an installation that has fallen behind says so, a healthy one stays quiet"
# The defect this answers was measured, not imagined: one project ran a generation old for
# weeks, missing an entire hook file and holding three command files from before a language
# decision, and nothing anywhere reported it. sync.sh cannot see that, because a foreign
# install has no delivery next to it, so the comparison has to travel with the install.
# All four states are exercised, because three of them are ways to be wrong quietly: a clean
# install that cries wolf trains the reader to ignore the report, and an adopted file that
# keeps being reported does the same.
LAB_I="$TMP/labint"
rm -rf "$LAB_I"; mkdir -p "$LAB_I/.claude"
cp -R "$KIT/hooks" "$KIT/skills" "$KIT/commands" "$KIT/tools" "$LAB_I/.claude/" 2>/dev/null
rm -f "$LAB_I/.claude/hooks/hooks.json"
cp "$KIT/.kit-manifest" "$LAB_I/.claude/.kit-manifest" 2>/dev/null
_integrity_says() {   # -> the integrity report, or empty when the hook stayed quiet
  (cd "$LAB_I" && echo '{"source":"startup","session_id":"SI"}' \
    | bash .claude/hooks/session-start-prime.sh 2>/dev/null) \
    | python3 -c 'import json,sys
try:
    t = json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"]
except Exception:
    sys.exit(0)
i = t.find("# Kit integrity")
sys.stdout.write(t[i:] if i >= 0 else "")' 2>/dev/null
}
INT_PROBLEMS=""
# The manifest has to cover every delivered file. It is generated, so this is really a check
# on the generator: a file the manifest never mentions is a file that can rot unwatched, and
# that is precisely the hardcoded-list defect that already bit sync.sh once.
DELIVERED="$(cd "$KIT" && find hooks skills commands tools -type f ! -name hooks.json ! -name '.DS_Store' 2>/dev/null | sort)"
LISTED="$(grep -v '^#' "$KIT/.kit-manifest" 2>/dev/null | awk '{print $2}' | sort)"
[ "$DELIVERED" = "$LISTED" ] || INT_PROBLEMS="$INT_PROBLEMS,manifest-does-not-cover-the-delivery"
[ -n "$(_integrity_says)" ] && INT_PROBLEMS="$INT_PROBLEMS,healthy-install-reports-drift"
rm -f "$LAB_I/.claude/hooks/prompt-checkpoint.sh"
printf '\nlocally changed\n' >> "$LAB_I/.claude/commands/prove.md"
REPORT="$(_integrity_says)"
case "$REPORT" in *"hooks/prompt-checkpoint.sh"*) ;; *) INT_PROBLEMS="$INT_PROBLEMS,missing-file-not-reported" ;; esac
case "$REPORT" in *"commands/prove.md"*) ;; *) INT_PROBLEMS="$INT_PROBLEMS,changed-file-not-reported" ;; esac
# Adoption is what keeps a deliberate local change from becoming a permanent false alarm.
printf 'commands/prove.md  # kept on purpose\n' > "$LAB_I/.claude/.kit-adopted"
REPORT="$(_integrity_says)"
case "$REPORT" in *"commands/prove.md"*) INT_PROBLEMS="$INT_PROBLEMS,adopted-file-still-reported" ;; esac
case "$REPORT" in *"hooks/prompt-checkpoint.sh"*) ;; *) INT_PROBLEMS="$INT_PROBLEMS,adoption-silences-everything" ;; esac
INT_PROBLEMS="${INT_PROBLEMS#,}"
[ -z "$INT_PROBLEMS" ] && INT_PROBLEMS="OK"
[ "$INT_PROBLEMS" = "OK" ] && ok "drift is reported, adoption silences only what was adopted" \
                           || bad "the integrity check misjudges an installation" "$INT_PROBLEMS"

# ---------------------------------------------------------------------------
echo "installation: no hook leaves a file behind in the directory it runs from"
# Python stores the bytecode of an imported module beside its source, so the first Stop hook of
# a session wrote `hooks/__pycache__/` into the kit. 1.8.2 went out green and CI turned red on
# Linux, because the python3 of macOS keeps its bytecode elsewhere and writes none under `-I`.
# So the interpreter here is told to behave like every other one, which makes this a check on
# both platforms. `-B` has to be on the call: under `-I` the environment variable is ignored.
#
# The list is DERIVED: a module is every .py file the kit ships, a call is whatever imports one.
# Then every hook runs, and for each file on that list once more with its own `-B` taken out.
# That run has to leave the cache behind, or the hook was never reached and the first run
# proved nothing.
PC_LAB="$TMP/labpyc"; rm -rf "$PC_LAB"; mkdir -p "$PC_LAB/bin" "$PC_LAB/.claude"
printf '#!/bin/sh\nexec "%s" -X pycache_prefix= "$@"\n' "$(command -v python3)" > "$PC_LAB/bin/python3"
chmod +x "$PC_LAB/bin/python3"
printf '{"type":"user","message":{"role":"user","content":"x"}}\n' > "$PC_LAB/t.jsonl"
PC_FOUND="$(python3 - "$KIT" <<'PY'
import glob, os, re, sys
kit = sys.argv[1]
files = [f for d in ("hooks", "tools") for f in sorted(glob.glob(os.path.join(kit, d, "*")))
         if f.endswith((".sh", ".py"))]
mods = "|".join(re.escape(os.path.basename(f)[:-3]) for f in files if f.endswith(".py"))
imp = re.compile(r"\b(?:import|from)\s+(?:%s)\b" % mods)
for f in files:
    flags = ""
    for n, line in enumerate(open(f, encoding="utf-8"), 1):
        call = re.search(r"\bpython3((?:\s+-[A-Za-z]+)*)", line)
        if call and not line.lstrip().startswith("#"):
            flags = call.group(1)
        if imp.search(line) and not line.lstrip().startswith("#"):
            print("%s %s:%d" % ("safe" if "B" in flags else "WRITES", os.path.relpath(f, kit), n))
PY
)"
_pc_run() {   # [file whose -B is taken out] -> what the hooks left behind
  rm -rf "$PC_LAB/.claude"; mkdir -p "$PC_LAB/.claude"
  cp -R "$KIT/hooks" "$KIT/tools" "$PC_LAB/.claude/"
  find "$PC_LAB/.claude" -name __pycache__ -prune -exec rm -rf {} +
  [ -z "${1:-}" ] || sed 's/python3 -I -B /python3 -I /' "$KIT/$1" > "$PC_LAB/.claude/$1"
  (cd "$PC_LAB/.claude" && find hooks tools | sort) > "$PC_LAB/before"
  for _h in "$PC_LAB"/.claude/hooks/*.sh; do
    [ "${_h##*/}" = _hook_env.sh ] && continue
    (cd "$PC_LAB" && printf '{"session_id":"PC","transcript_path":"%s","source":"startup","trigger":"auto","stop_hook_active":false}' "$PC_LAB/t.jsonl" \
      | env -u PYTHONDONTWRITEBYTECODE CLAUDE_PROJECT_DIR="$PC_LAB" PATH="$PC_LAB/bin:$PATH" \
        SESSION_LEDGER_CHECKPOINT_TRIGGER=on bash "$_h" >/dev/null 2>&1)
  done
  printf 'left:[%s]' "$( (cd "$PC_LAB/.claude" && find hooks tools | sort) | comm -13 "$PC_LAB/before" - | tr '\n' ' ')"
}
PC_PROBLEMS=""
[ -n "$PC_FOUND" ] || PC_PROBLEMS=",no-import-of-a-kit-module-found"
case "$PC_FOUND" in *WRITES*) PC_PROBLEMS="$PC_PROBLEMS,$(printf '%s\n' "$PC_FOUND" | sed -n 's/^WRITES /call-without-B:/p' | tr '\n' ' ')" ;; esac
PC_LEFT="$(_pc_run)"
[ "$PC_LEFT" = "left:[]" ] || PC_PROBLEMS="$PC_PROBLEMS,$PC_LEFT"
for _f in $(printf '%s\n' "$PC_FOUND" | sed 's/^[^ ]* //; s/:[0-9]*$//' | sort -u); do
  case "$(_pc_run "$_f")" in *__pycache__*) ;; *) PC_PROBLEMS="$PC_PROBLEMS,never-reached:$_f" ;; esac
done
[ -z "$PC_PROBLEMS" ] && ok "every hook ran and left nothing, $(printf '%s\n' "$PC_FOUND" | wc -l | tr -d ' ') importing calls carry -B" \
  || bad "a hook writes into the installation" "${PC_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "guard: a marker from another session does not wave this one through"
# MEASURED IN A REPOSITORY WITH FOUR CONCURRENT SESSIONS: `.claude/.checkpoint-ready` is ONE
# file, and two sessions reported the same marker timestamp to the second because it WAS the
# same file. The consequence is sharper than "indistinguishable": this guard tests FRESHNESS,
# not AUTHORSHIP, and a foreign file brings freshness with it. A session that never
# checkpointed was waved through the moment any other session set the marker. A missing marker
# warns; a foreign one says nothing at all.
#
# The name is therefore derived from the session_id the hook already receives. The half that
# was missing in the version this was taken from, and the reason that version left six stray
# markers behind (four of them inside five minutes): the SKILL there says to write
# `.checkpoint-ready.<your-session-id>` while nothing ever tells the model what its id is. So
# both session-start hooks now name the exact path, which is checked below too.
LAB_G="$TMP/labguard"; rm -rf "$LAB_G"; mkdir -p "$LAB_G/.claude/hooks"
cp "$KIT/hooks/precompact-guard.sh" "$KIT/hooks/ledger_render.py" "$LAB_G/.claude/hooks/"
printf '# L\n\n## TASK\nreal work\n\n## DECIDED\n- something with a reason\n' \
  > "$LAB_G/.claude/session-ledger.md"
_guard() {   # $1 = session id ("" for none) -> allow | block
  OUT="$(cd "$LAB_G" && printf '{"trigger":"manual","session_id":"%s"}' "$1" \
    | bash .claude/hooks/precompact-guard.sh 2>&1)"; RC=$?
  [ "$RC" -eq 0 ] && echo allow || echo block
}
G_PROBLEMS=""
# THE CASE THE AUTHORSHIP RULE IS FOR: session A checkpointed, session B did not, and no
# shared marker exists because an updated checkpoint writes only the per-session path.
touch "$LAB_G/.claude/.checkpoint-ready.SESSION-A"
sleep 1; touch "$LAB_G/.claude/session-ledger.md"   # work happened after the checkpoint
[ "$(_guard SESSION-A)" = allow ] || G_PROBLEMS="$G_PROBLEMS,own-marker-rejected"
[ "$(_guard SESSION-B)" = block ] || G_PROBLEMS="$G_PROBLEMS,foreign-marker-waved-a-session-through"
# AND THE CASE THAT COST A REGRESSION WITHIN THE HOUR. A checkpoint that wrote the SHARED
# path, which is what every session already in flight does and what a project with its own
# adopted checkpoint command keeps doing, must still pass. Refusing a session that did
# everything right is worse than the defect above: that is how a guard gets switched off.
touch "$LAB_G/.claude/.checkpoint-ready"
sleep 1; touch "$LAB_G/.claude/session-ledger.md"
[ "$(_guard SESSION-B)" = allow ] || G_PROBLEMS="$G_PROBLEMS,a-checkpoint-that-wrote-the-shared-path-is-refused"
[ "$(_guard SESSION-A)" = allow ] || G_PROBLEMS="$G_PROBLEMS,own-marker-rejected-with-a-shared-one-present"
# Without an id nothing can be attributed, and a guard that locks a session out of its own
# window would be worse than the defect. It falls back to the shared marker, out loud.
[ "$(_guard '')" = allow ] || G_PROBLEMS="$G_PROBLEMS,no-id-does-not-fall-back"
# Neither marker: that is the only state that means no checkpoint ran.
rm -f "$LAB_G/.claude/.checkpoint-ready" "$LAB_G/.claude/.checkpoint-ready.SESSION-A"
[ "$(_guard SESSION-A)" = block ] || G_PROBLEMS="$G_PROBLEMS,no-marker-at-all-is-waved-through"
touch "$LAB_G/.claude/.checkpoint-ready" "$LAB_G/.claude/.checkpoint-ready.SESSION-A"
sleep 1; touch "$LAB_G/.claude/session-ledger.md"
# An id that could steer a path must never reach one. The right outcome is NOT a block: an
# unusable id means "no id", which is the deliberate fail-open above. What must hold is that
# nothing outside .claude/ is ever touched and no marker with that shape appears.
CANARY_DIR="$LAB_G/outside"; mkdir -p "$CANARY_DIR"
[ "$(_guard '../outside/pwned')" = allow ] || G_PROBLEMS="$G_PROBLEMS,a-hostile-id-does-not-fall-back"
[ -z "$(ls -A "$CANARY_DIR" 2>/dev/null)" ] || G_PROBLEMS="$G_PROBLEMS,an-id-reached-a-path-outside-.claude"
case "$(ls -A "$LAB_G/.claude" 2>/dev/null | tr '\n' ' ')" in
  *pwned*) G_PROBLEMS="$G_PROBLEMS,a-hostile-id-became-a-filename" ;;
esac
# The block text has to carry the exact path INCLUDING the id, or the session cannot tell
# which file it is supposed to have written.
rm -f "$LAB_G/.claude/.checkpoint-ready"
BLOCK_TXT="$(cd "$LAB_G" && printf '{"trigger":"manual","session_id":"SESSION-B"}' \
  | bash .claude/hooks/precompact-guard.sh 2>&1)"
touch "$LAB_G/.claude/.checkpoint-ready"
case "$BLOCK_TXT" in *".checkpoint-ready.SESSION-B"*) ;; *) G_PROBLEMS="$G_PROBLEMS,block-text-hides-the-real-path" ;; esac
[ -z "$G_PROBLEMS" ] && ok "the marker is per session, with a named fallback and no path injection" \
  || bad "the guard still trusts a foreign marker" "${G_PROBLEMS#,}"

# The other half: a per-session marker is unusable if the model is never told the name. Both
# session-start hooks carry it, because prime covers startup and reinject covers everything
# after a compaction, which is exactly when the earlier statement is gone.
LAB_SN="$TMP/labsayname"; rm -rf "$LAB_SN"; mkdir -p "$LAB_SN/.claude/hooks"
cp "$KIT/hooks/session-start-prime.sh" "$KIT/hooks/session-start-reinject.sh" \
   "$KIT/hooks/ledger_render.py" "$LAB_SN/.claude/hooks/"
printf '# L\n\n## TASK\nx\n' > "$LAB_SN/.claude/session-ledger.md"
_says_marker() {   # $1 = hook, $2 = source -> yes | no
  OUT="$(cd "$LAB_SN" && printf '{"source":"%s","session_id":"SID-42"}' "$2" \
    | SESSION_LEDGER_KIT_INTEGRITY=off bash ".claude/hooks/$1" 2>/dev/null)"
  case "$OUT" in *".checkpoint-ready.SID-42"*) echo yes ;; *) echo no ;; esac
}
SN_PROBLEMS=""
[ "$(_says_marker session-start-prime.sh startup)" = yes ] || SN_PROBLEMS="$SN_PROBLEMS,prime-never-names-the-marker"
[ "$(_says_marker session-start-reinject.sh compact)" = yes ] || SN_PROBLEMS="$SN_PROBLEMS,reinject-never-names-the-marker"
[ -z "$SN_PROBLEMS" ] && ok "both session-start hooks name the marker path this session must write" \
  || bad "the per-session marker is unwritable" "${SN_PROBLEMS#,}"

# And the third half of a per-session file: something has to remove it again. Six were lying
# around in the project this design came from, four written inside five minutes, because
# nothing ever reaped one. The shared marker is exempt: it can carry the nothing-to-preserve
# opt-out, which is a standing statement about the project and not about a session.
REAP_PROBLEMS=""
touch "$LAB_SN/.claude/.checkpoint-ready" \
      "$LAB_SN/.claude/.checkpoint-ready.OLD-ONE" \
      "$LAB_SN/.claude/.checkpoint-ready.SID-42"
python3 -c "
import os, sys, time
old = time.time() - 40 * 86400
for n in ('.checkpoint-ready', '.checkpoint-ready.OLD-ONE', '.checkpoint-ready.SID-42'):
    os.utime(os.path.join(sys.argv[1], '.claude', n), (old, old))" "$LAB_SN"
_says_marker session-start-prime.sh startup >/dev/null
[ -e "$LAB_SN/.claude/.checkpoint-ready.OLD-ONE" ] && REAP_PROBLEMS="$REAP_PROBLEMS,a-stale-marker-is-never-removed"
[ -e "$LAB_SN/.claude/.checkpoint-ready.SID-42" ] || REAP_PROBLEMS="$REAP_PROBLEMS,a-session-reaped-its-own-marker"
# The empty shared marker is reaped with them, and that is what finally lets the authorship
# rule take effect: while it exists the guardrail falls back to it. A NON-EMPTY one carries
# the nothing-to-preserve opt-out and no clock gets to revoke that.
[ -e "$LAB_SN/.claude/.checkpoint-ready" ] && REAP_PROBLEMS="$REAP_PROBLEMS,the-empty-shared-marker-keeps-the-back-door-open"
printf 'nothing-to-preserve\n' > "$LAB_SN/.claude/.checkpoint-ready"
python3 -c "
import os, sys, time
old = time.time() - 40 * 86400
os.utime(os.path.join(sys.argv[1], '.claude', '.checkpoint-ready'), (old, old))" "$LAB_SN"
_says_marker session-start-prime.sh startup >/dev/null
[ -e "$LAB_SN/.claude/.checkpoint-ready" ] || REAP_PROBLEMS="$REAP_PROBLEMS,the-opt-out-was-reaped"
rm -f "$LAB_SN/.claude/.checkpoint-ready"
# A fresh one is not stale, and reaping by age alone would take it.
touch "$LAB_SN/.claude/.checkpoint-ready.YOUNG-ONE"
_says_marker session-start-prime.sh startup >/dev/null
[ -e "$LAB_SN/.claude/.checkpoint-ready.YOUNG-ONE" ] || REAP_PROBLEMS="$REAP_PROBLEMS,a-live-marker-was-reaped"
[ -z "$REAP_PROBLEMS" ] && ok "stale session markers are reaped, the shared one and the live ones are not" \
  || bad "the per-session marker litters or reaps too much" "${REAP_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "integrity: a local copy that shadows the installed plugin is reported"
# THE ONE MECHANISM AGAINST GOING STALE IS PART OF THE INSTALLATION, so it disappears first
# with the installation that went stale. Measured in a real project on 2026-08-17: `.claude/`
# held `skills/` and `tools/` with a `brief-digest.sh` from before a fix, but no `hooks/`,
# so there was no kit_integrity.py to run at all. The plugin was current and did not help,
# for two reasons that compound:
#   1. the command files probe `.claude/tools` FIRST, so the old local file wins over the
#      current plugin. A stale partial copy does not sit beside the plugin, it overrides it.
#   2. the plugin cache carries its OWN .kit-manifest, so the checker running from there
#      verifies itself, is always clean, and never looks at the copy that is actually running.
# With a plugin installed there is a second reference point on the machine, which is exactly
# what the manifest alone cannot be: the header of kit_integrity.py says it can answer "are my
# files the ones that shipped" and not "am I up to date". Against the cache it can.
LAB_SH="$TMP/labshadow"
rm -rf "$LAB_SH"; mkdir -p "$LAB_SH/cache/tools" "$LAB_SH/cache/hooks" "$LAB_SH/proj/.claude/tools"
printf 'current\n' > "$LAB_SH/cache/tools/brief-digest.sh"
printf 'current\n' > "$LAB_SH/cache/hooks/ledger-lint.sh"
cp "$KIT/hooks/kit_integrity.py" "$LAB_SH/cache/hooks/kit_integrity.py"
_shadow() {   # -> "rc:<report first line>"
  OUT="$(python3 "$LAB_SH/cache/hooks/kit_integrity.py" "$LAB_SH/cache" --shadow "$LAB_SH/proj" 2>/dev/null)"
  printf '%s:%s' "$?" "$(printf '%s' "$OUT" | grep -c 'tools/brief-digest.sh')"
}
SH_PROBLEMS=""
printf 'current\n' > "$LAB_SH/proj/.claude/tools/brief-digest.sh"
[ "$(_shadow)" = "0:0" ] || SH_PROBLEMS="$SH_PROBLEMS,identical-copy-reported-as-drift[$(_shadow)]"
# 1.8.1 and 1.8.2 left Python's bytecode cache in the kit and in the copy. It records when its
# source was written, so two caches of one identical file differ, and none was ever delivered.
# The leftovers stay in place for every case below: they must not hide a real difference either.
for _side in "$LAB_SH/cache" "$LAB_SH/proj/.claude"; do
  mkdir -p "$_side/hooks/__pycache__"
  printf '%s\n' "$_side" > "$_side/hooks/__pycache__/transcript_tail.cpython-314.pyc"
done
[ "$(_shadow)" = "0:0" ] || SH_PROBLEMS="$SH_PROBLEMS,a-leftover-bytecode-cache-reported-as-drift[$(_shadow)]"
printf 'stale\n' > "$LAB_SH/proj/.claude/tools/brief-digest.sh"
[ "$(_shadow)" = "4:1" ] || SH_PROBLEMS="$SH_PROBLEMS,shadowing-copy-not-reported[$(_shadow)]"
# A file that exists only in the cache is reached through the fallback and is not shadowing
# anything, so it must not be reported: over-reporting is how this ends up ignored.
[ -f "$LAB_SH/proj/.claude/hooks/ledger-lint.sh" ] && SH_PROBLEMS="$SH_PROBLEMS,lab-setup-wrong"
case "$(python3 "$LAB_SH/cache/hooks/kit_integrity.py" "$LAB_SH/cache" --shadow "$LAB_SH/proj" 2>/dev/null)" in
  *ledger-lint*) SH_PROBLEMS="$SH_PROBLEMS,reports-a-file-that-is-not-shadowing" ;;
esac
# Deliberate divergence stays deliberate, same escape hatch as the manifest check.
printf 'tools/brief-digest.sh  # ours on purpose\n' > "$LAB_SH/proj/.claude/.kit-adopted"
[ "$(_shadow)" = "0:0" ] || SH_PROBLEMS="$SH_PROBLEMS,adoption-does-not-silence-the-shadow-report"
rm -f "$LAB_SH/proj/.claude/.kit-adopted"
# The kit's own repository is the one place where `.claude/` being different from an older
# released plugin is normal and permanent. sync.sh --check covers it there, so reporting it
# every session start would be pure noise, and noise is what makes a real report unreadable.
mkdir -p "$LAB_SH/proj/.claude-plugin"
printf '{"name":"context-kit"}\n' > "$LAB_SH/proj/.claude-plugin/plugin.json"
[ "$(_shadow)" = "0:0" ] || SH_PROBLEMS="$SH_PROBLEMS,reports-against-the-kit-repository-itself"
rm -rf "$LAB_SH/proj/.claude-plugin"
[ "$(_shadow)" = "4:1" ] || SH_PROBLEMS="$SH_PROBLEMS,guard-swallowed-the-real-case"
[ -z "$SH_PROBLEMS" ] && ok "a shadowing copy is named, an identical or adopted one is not" \
  || bad "the shadow check misjudges an installation" "${SH_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "integrity: the kit wired twice fires twice, and says so"
# MEASURED IN THIS REPOSITORY ON 2026-08-17, in the hook log: four events carry an identical
# line twice, in the same second. The cause is two wirings of the same scripts, the plugin
# through hooks/hooks.json and the project through .claude/settings.json, and the harness
# honours both. The cost is not cosmetic: the restore is placed in the context TWICE, so a
# 6076 byte block becomes 12152 against a budget of 6000, and the budget that is supposed to
# protect the window is bypassed by a factor of two while every log line still reads healthy.
#
# Detection rather than suppression, deliberately. Suppressing the second firing means one
# instance deciding the other already ran, and a wrong decision there silently drops the
# restore, which is the failure this kit exists to prevent. The wiring is a human decision
# and only a human can unpick it, so the check names it and stops.
LAB_DW="$TMP/lab-doublewire"
rm -rf "$LAB_DW"; mkdir -p "$LAB_DW/cache/hooks" "$LAB_DW/proj/.claude/hooks" "$LAB_DW/cfg"
cp "$KIT/hooks/session-start-prime.sh" "$KIT/hooks/ledger_render.py" "$LAB_DW/cache/hooks/"
cp "$KIT/hooks/session-start-prime.sh" "$KIT/hooks/ledger_render.py" "$LAB_DW/proj/.claude/hooks/"
printf '# L\n\n## TASK\nx\n' > "$LAB_DW/proj/.claude/session-ledger.md"
WIRED='{"hooks":{"SessionStart":[{"matcher":"startup","hooks":[{"type":"command","command":"bash .claude/hooks/session-start-prime.sh"}]}]}}'
_dw() {   # args: <hook to run: cache|local> then zero or more VAR=VALUE -> warn | silent
  _WHICH="$1"; shift
  case "$_WHICH" in
    cache) _SCRIPT="$LAB_DW/cache/hooks/session-start-prime.sh" ;;
    kits)  _SCRIPT="$LAB_DW/proj/.claude/kits/ck/hooks/session-start-prime.sh" ;;
    *)     _SCRIPT="$LAB_DW/proj/.claude/hooks/session-start-prime.sh" ;;
  esac
  # JUDGED FROM THE LOG LINE, not from the sentence. The first version of these cases matched
  # the prose ("wired twice"), so rewording the message to stop overstating what it measured
  # turned four green assertions red without a single behaviour changing. A test that greps a
  # sentence is testing the sentence.
  rm -f "$LAB_DW/proj/.claude/log/session-ledger-hook.log"
  (cd "$LAB_DW/proj" && echo '{"source":"startup","session_id":"S1"}' \
        | env CLAUDE_CONFIG_DIR="$LAB_DW/cfg" \
              SESSION_LEDGER_KIT_INTEGRITY=off "$@" bash "$_SCRIPT" >/dev/null 2>&1)
  grep -q 'double wiring reported' "$LAB_DW/proj/.claude/log/session-ledger-hook.log" 2>/dev/null \
    && echo warn || echo silent
}
DW_PROBLEMS=""
# The real case: a plugin install on a project that also wires the same scripts itself.
printf '%s\n' "$WIRED" > "$LAB_DW/proj/.claude/settings.json"
[ "$(_dw cache)" = warn ] || DW_PROBLEMS="$DW_PROBLEMS,the-measured-double-wiring-is-not-reported"
# settings.local.json is the same wiring in the file people are told to keep private.
mv "$LAB_DW/proj/.claude/settings.json" "$LAB_DW/proj/.claude/settings.local.json"
[ "$(_dw cache)" = warn ] || DW_PROBLEMS="$DW_PROBLEMS,blind-to-the-local-settings-file"
mv "$LAB_DW/proj/.claude/settings.local.json" "$LAB_DW/proj/.claude/settings.json"
# A user-level wiring is worse, not better: it doubles every project on the machine.
mv "$LAB_DW/proj/.claude/settings.json" "$LAB_DW/cfg/settings.json"
[ "$(_dw cache)" = warn ] || DW_PROBLEMS="$DW_PROBLEMS,blind-to-the-user-level-wiring"
mv "$LAB_DW/cfg/settings.json" "$LAB_DW/proj/.claude/settings.json"
# THE FALSE ALARM THAT WOULD HURT MOST: a plain standalone install is exactly one wiring in
# .claude/settings.json pointing at .claude/hooks, and it is the shape the README teaches.
# Warning there would fire for the majority of users and teach them to ignore the report.
[ "$(_dw local)" = silent ] || DW_PROBLEMS="$DW_PROBLEMS,false-alarm-on-a-plain-standalone-install"
# The same one wiring, pointing at a copy that lies deeper. It was reported at every start.
mkdir -p "$LAB_DW/proj/.claude/kits/ck"; cp -R "$LAB_DW/proj/.claude/hooks" "$LAB_DW/proj/.claude/kits/ck/"
[ "$(_dw kits)" = silent ] || DW_PROBLEMS="$DW_PROBLEMS,false-alarm-on-a-copy-deeper-down"
# A plugin install with no second wiring is the other correct shape.
rm -f "$LAB_DW/proj/.claude/settings.json"
[ "$(_dw cache)" = silent ] || DW_PROBLEMS="$DW_PROBLEMS,false-alarm-on-a-plain-plugin-install"
# Settings that mention something else entirely must not trip it.
printf '{"permissions":{"allow":["Bash(ls:*)"]}}\n' > "$LAB_DW/proj/.claude/settings.json"
[ "$(_dw cache)" = silent ] || DW_PROBLEMS="$DW_PROBLEMS,any-settings-file-mistaken-for-a-wiring"
printf '%s\n' "$WIRED" > "$LAB_DW/proj/.claude/settings.json"
# The kit repository is the one place where both wirings are deliberate and permanent.
mkdir -p "$LAB_DW/proj/.claude-plugin"
printf '{"name":"context-kit"}\n' > "$LAB_DW/proj/.claude-plugin/plugin.json"
[ "$(_dw cache)" = silent ] || DW_PROBLEMS="$DW_PROBLEMS,reports-against-the-kit-repository-itself"
rm -rf "$LAB_DW/proj/.claude-plugin"
[ "$(_dw cache)" = warn ] || DW_PROBLEMS="$DW_PROBLEMS,guard-swallowed-the-real-case"
[ "$(_dw cache SESSION_LEDGER_DOUBLE_WIRE_CHECK=off)" = silent ] \
  || DW_PROBLEMS="$DW_PROBLEMS,off-switch-does-not-switch-it-off"
[ -z "$DW_PROBLEMS" ] && ok "two wirings of the same scripts are named, one wiring is not" \
  || bad "the double-wiring check misjudges an installation" "${DW_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "integrity: a settings file the harness threw away is not a wiring"
# REPORTED FROM THE FIELD ON 2026-08-18, and it is two defects in one file. A trailing comma
# made a project settings.json invalid, so the harness discarded the WHOLE file: env,
# permissions.allow and permissions.deny all silently inert, for 19 hours, with the deny rule
# protecting .env and rm -rf among the casualties. Nothing anywhere said a word.
#   1. The double-wiring check greps that file as TEXT, so it saw a wiring in a file that was
#      not in effect and announced a doubling that was not happening. A warning that states a
#      falsifiable fact and gets it wrong costs the credibility of the ones that are right.
#   2. The kit is already reading these files. It is the only thing in the room that can see
#      the hole, which makes staying quiet about it a choice rather than a limitation.
LAB_BJ="$TMP/lab-badjson"
rm -rf "$LAB_BJ"; mkdir -p "$LAB_BJ/cache/hooks" "$LAB_BJ/proj/.claude/hooks" "$LAB_BJ/cfg"
cp "$KIT/hooks/session-start-prime.sh" "$KIT/hooks/ledger_render.py" "$LAB_BJ/cache/hooks/"
cp "$KIT/hooks/session-start-prime.sh" "$LAB_BJ/proj/.claude/hooks/"
printf '# L\n\n## TASK\nx\n' > "$LAB_BJ/proj/.claude/session-ledger.md"
_bj() {   # -> raw output of the plugin-side hook against the project
  (cd "$LAB_BJ/proj" && echo '{"source":"startup","session_id":"S1"}' \
    | env CLAUDE_CONFIG_DIR="$LAB_BJ/cfg" \
          SESSION_LEDGER_KIT_INTEGRITY=off \
      bash "$LAB_BJ/cache/hooks/session-start-prime.sh" 2>/dev/null)
}
BJ_PROBLEMS=""
# The wiring is there but the file is invalid, so the harness is running neither of its hooks.
printf '{"hooks":{"SessionStart":[{"hooks":[{"command":"bash .claude/hooks/session-start-prime.sh"}]}]},}\n' \
  > "$LAB_BJ/proj/.claude/settings.json"
case "$(_bj)" in
  *"wired more than once"*) BJ_PROBLEMS="$BJ_PROBLEMS,claims-a-doubling-from-a-file-the-harness-discarded" ;;
esac
case "$(_bj)" in
  *"is not valid JSON"*) : ;;
  *) BJ_PROBLEMS="$BJ_PROBLEMS,stays-silent-about-a-settings-file-that-is-inert" ;;
esac
# Valid again: the wiring is real, the doubling claim is allowed, the JSON report goes away.
printf '{"hooks":{"SessionStart":[{"hooks":[{"command":"bash .claude/hooks/session-start-prime.sh"}]}]}}\n' \
  > "$LAB_BJ/proj/.claude/settings.json"
case "$(_bj)" in
  *"wired more than once"*) : ;;
  *) BJ_PROBLEMS="$BJ_PROBLEMS,valid-wiring-no-longer-reported" ;;
esac
case "$(_bj)" in
  *"is not valid JSON"*) BJ_PROBLEMS="$BJ_PROBLEMS,false-alarm-on-a-valid-settings-file" ;;
esac
# THE WARNING MUST NOT STATE WHAT IT DID NOT MEASURE. The first version asserted "this block
# is in the context twice right now" and "the hook log shows two identical lines per event".
# Both were checked in the field and both were false in the case that was reported.
case "$(_bj)" in
  *"in the context twice right now"*|*"log shows two identical lines"*)
    BJ_PROBLEMS="$BJ_PROBLEMS,asserts-a-consequence-it-never-measured" ;;
esac
[ -z "$BJ_PROBLEMS" ] && ok "an invalid settings file is reported and never counted as a wiring" \
  || bad "the kit trusts a settings file the harness threw away" "${BJ_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "integrity: the wiring report counts, and never suggests the lossy direction"
# TWO MORE FROM THE FIELD, 2026-08-18, in a second project.
#   1. A settings file wired session-start-reinject.sh TWICE inside itself, so with the plugin
#      that hook fires three times. The report said "twice", which is a number a reader will
#      repeat. If the check is running anyway, counting is free.
#   2. The report offered its two resolutions as equals: drop the settings entries and keep the
#      plugin, or disable the plugin and keep the local copy. In that project the LOCAL copies
#      were the newer ones, four of five hooks, adopted on purpose and documented in
#      .kit-adopted. A session followed the order the text names first, recommended discarding
#      the local wiring, and had to retract it after diffing. This kit already fixed exactly
#      this mistake once, in the integrity report: a digest cannot tell an old file from an
#      improved one, so it must not point at a direction. The same rule applies here.
LAB_WC="$TMP/lab-wirecount"
rm -rf "$LAB_WC"; mkdir -p "$LAB_WC/cache/hooks" "$LAB_WC/proj/.claude/hooks" "$LAB_WC/cfg"
cp "$KIT/hooks/session-start-prime.sh" "$KIT/hooks/ledger_render.py" "$LAB_WC/cache/hooks/"
cp "$KIT/hooks/session-start-prime.sh" "$LAB_WC/proj/.claude/hooks/"
printf '# L\n\n## TASK\nx\n' > "$LAB_WC/proj/.claude/session-ledger.md"
python3 - "$LAB_WC/proj/.claude/settings.json" <<'PJ'
import json, sys
h = lambda c: {"type": "command", "command": c}
json.dump({"hooks": {"SessionStart": [
    {"matcher": "startup", "hooks": [h("bash .claude/hooks/session-start-prime.sh")]},
    {"matcher": "compact", "hooks": [h("bash .claude/hooks/session-start-reinject.sh")]},
    {"matcher": "resume",  "hooks": [h("bash .claude/hooks/session-start-reinject.sh")]}]}},
    open(sys.argv[1], "w"))
PJ
WC_OUT="$(cd "$LAB_WC/proj" && echo '{"source":"startup","session_id":"S1"}' \
  | env CLAUDE_CONFIG_DIR="$LAB_WC/cfg" SESSION_LEDGER_KIT_INTEGRITY=off \
    bash "$LAB_WC/cache/hooks/session-start-prime.sh" 2>/dev/null)"
WC_PROBLEMS=""
case "$WC_OUT" in *"wired more than once"*) : ;; *) WC_PROBLEMS="$WC_PROBLEMS,stopped-reporting-a-real-double-wiring" ;; esac
# Three entries wire kit hooks here, so a flat "twice" is a number the reader will repeat wrongly.
case "$WC_OUT" in *"3 "*|*"three "*) : ;; *) WC_PROBLEMS="$WC_PROBLEMS,does-not-count-the-wirings-it-found" ;; esac
# No ordered remedy: naming one side first is a recommendation, and one side can lose work.
case "$WC_OUT" in
  *"to keep the plugin"*|*"disable the plugin to keep"*)
    WC_PROBLEMS="$WC_PROBLEMS,still-names-a-direction-it-cannot-know-is-safe" ;;
esac
case "$WC_OUT" in *"which of the two is newer"*|*"not knowable"*|*"differ"*) : ;;
  *) WC_PROBLEMS="$WC_PROBLEMS,does-not-warn-that-the-copies-may-differ" ;; esac
[ -z "$WC_PROBLEMS" ] && ok "the wiring report counts them and leaves the direction to the reader" \
  || bad "the wiring report misinforms" "${WC_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "digest: a working tree behind its upstream is declared, not measured silently"
# REPORTED FROM THE FIELD ON 2026-08-18, and it is the worst class in this kit: two lines that
# LOOK like measurements and are false, in a format whose whole promise is facts only.
# The checkout sat on a detached HEAD, 32 commits behind origin/main. The digest reported
# `GIT: no commits in window` while 24 commits were on the upstream inside that window, and
# `UNSAVED: 2858 entries of work since it was last written` about a carrier file that had been
# written on the upstream an hour earlier. A briefing repeating that tells a person they wrote
# nothing all day while thirteen pull requests were merged.
#
# Measuring against the upstream instead would change what the digest is for, since the local
# tree is what the session actually worked in. So the fix is the one the digest already uses
# for every other bound it hits: say so in the header, in the same voice as INCOMPLETE and
# CUT FOR SPACE, and let the skill hand it to the reader.
LAB_BE="$TMP/lab-behind"
rm -rf "$LAB_BE"; mkdir -p "$LAB_BE/up"
( cd "$LAB_BE/up" && git init -q -b main && git config user.email t@t && git config user.name t
  printf 'one\n' > f.txt && git add -A && git commit -qm one ) >/dev/null 2>&1
git clone -q "$LAB_BE/up" "$LAB_BE/work" >/dev/null 2>&1
( cd "$LAB_BE/up" && printf 'two\n' >> f.txt && git commit -qam two
                     printf 'three\n' >> f.txt && git commit -qam three ) >/dev/null 2>&1
( cd "$LAB_BE/work" && git fetch -q origin ) >/dev/null 2>&1
BE_PROBLEMS=""
BE_OUT="$( cd "$LAB_BE/work" && bash "$KIT/tools/brief-digest.sh" 2>/dev/null )"
case "$BE_OUT" in
  *"behind"*) : ;;
  *) BE_PROBLEMS="$BE_PROBLEMS,silent-about-a-tree-two-commits-behind-its-upstream" ;;
esac
# Up to date: no note, or the warning becomes noise on every healthy repository there is.
( cd "$LAB_BE/work" && git merge -q --ff-only origin/main ) >/dev/null 2>&1
BE_OUT="$( cd "$LAB_BE/work" && bash "$KIT/tools/brief-digest.sh" 2>/dev/null )"
case "$BE_OUT" in
  *"commit(s) behind"*) BE_PROBLEMS="$BE_PROBLEMS,false-alarm-on-a-tree-that-is-up-to-date" ;;
esac
# No upstream at all is the ordinary case for a local-only repository and must stay quiet.
( cd "$LAB_BE/work" && git remote remove origin ) >/dev/null 2>&1
BE_OUT="$( cd "$LAB_BE/work" && bash "$KIT/tools/brief-digest.sh" 2>/dev/null )"
case "$BE_OUT" in
  *"commit(s) behind"*) BE_PROBLEMS="$BE_PROBLEMS,false-alarm-on-a-repository-with-no-upstream" ;;
esac
[ -z "$BE_PROBLEMS" ] && ok "the digest declares a tree that is behind its upstream" \
  || bad "the digest reports stale git facts as measurements" "${BE_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "release: the backup an update leaves behind is ignorable too"
# REPORTED FROM THE FIELD ON 2026-08-18, and this one the kit caused itself. Updating an
# installation means copying over files somebody may have adopted, so whoever does it keeps a
# backup first, and the only sensible place for it is beside the thing it backs up, under
# `.claude/`. Nothing covered that: measured in a real project, 18 files from two backup
# directories were tracked in git, on top of three markers and the hook log, because
# `.gitignore` said nothing about `.claude/` at all.
#
# The derived check above cannot see this and that is not a flaw in it: it reads the paths the
# SCRIPTS write, and no script writes a backup. A procedure in the README writes it, so the
# README is where it has to be derived from, which is the same rule the phrase-trigger check
# already follows: for anything with an audience, the documentation is the world.
BACKUP_PROBLEMS=""
for f in ".gitignore" "README.md"; do
  grep -q '\.claude/\.kit-backup' "$KIT/$f" 2>/dev/null \
    || BACKUP_PROBLEMS="$BACKUP_PROBLEMS,$f-does-not-cover-the-backup-directory"
done
# And the name has to be stated somewhere a person following the docs would use it, or the
# ignore entry protects a convention nobody was told about.
grep -q 'kit-backup' "$KIT/README.md" 2>/dev/null \
  || BACKUP_PROBLEMS="$BACKUP_PROBLEMS,README-never-names-the-backup-directory"
[ -z "$BACKUP_PROBLEMS" ] && ok "an update backup has a named home and both ignore lists cover it" \
  || bad "an update leaves untracked mess in the adopter's repository" "${BACKUP_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "release: the standalone recipe tells you to look for a plugin first"
# MEASURED BY FOLLOWING THE DOCUMENTATION ON 2026-08-18. The two install paths are written as
# alternatives and nothing says they are exclusive, so somebody who already has the plugin at
# user scope and then runs the standalone block wires the kit twice, in a project that reads
# like a fresh install. It is not an error, both hooks exit 0, and that is what makes it
# expensive: everything looks right while every hook fires twice and the restore lands in the
# context twice, against a budget meant to cap it once.
#
# The kit already reports this after the fact, since 1.2.0. Reporting is second best. The
# recipe is where it can be avoided, and the check costs one command.
RECIPE="$(sed -n '/^Or standalone/,/^\*\*Several sessions/p' "$KIT/README.md")"
RECIPE_PROBLEMS=""
case "$RECIPE" in
  *"plugin list"*) : ;;
  *) RECIPE_PROBLEMS="$RECIPE_PROBLEMS,the-recipe-never-checks-for-an-installed-plugin" ;;
esac
# And it has to say what it costs, or the command is a ritual somebody skips.
case "$RECIPE" in
  *twice*|*both*) : ;;
  *) RECIPE_PROBLEMS="$RECIPE_PROBLEMS,does-not-say-what-running-both-paths-costs" ;;
esac
[ -z "$RECIPE_PROBLEMS" ] && ok "the standalone recipe rules out a second wiring before it copies" \
  || bad "following the docs can wire the kit twice" "${RECIPE_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "integrity: a check that cannot run in this layout says so in the log"
# NO SILENT CAPS. Two checks here need a second reference point on the machine and are gated
# on where this hook runs from: the shadow check and the double-wiring check both stand down
# when the hook is the project's own copy under .claude/hooks, which is the majority shape.
# That is correct, and until now it was invisible. Measured on 2026-08-18: a session ran a
# field test, saw four checks stay quiet, and had to read the source to work out which of them
# had passed and which had never run. It got the tally wrong in one direction and this end got
# it wrong in the other, which is two people guessing about a fact the hook already knows.
#
# Silence that means "passed" and silence that means "not applicable" are different results,
# and a log that conflates them turns every future field report into source reading.
LAB_NA="$TMP/lab-notapplicable"
rm -rf "$LAB_NA"; mkdir -p "$LAB_NA/proj/.claude/hooks" "$LAB_NA/cache/hooks" "$LAB_NA/cfg"
for d in "$LAB_NA/proj/.claude/hooks" "$LAB_NA/cache/hooks"; do
  cp "$KIT/hooks/session-start-prime.sh" "$KIT/hooks/ledger_render.py" "$KIT/hooks/kit_integrity.py" "$d/"
done
printf '# L\n\n## TASK\nx\n' > "$LAB_NA/proj/.claude/session-ledger.md"
_na_log() {   # args: script path -> the hook log after one run
  rm -f "$LAB_NA/proj/.claude/log/session-ledger-hook.log"
  (cd "$LAB_NA/proj" && echo '{"source":"startup","session_id":"S1"}' \
    | env CLAUDE_CONFIG_DIR="$LAB_NA/cfg" bash "$1" >/dev/null 2>&1)
  cat "$LAB_NA/proj/.claude/log/session-ledger-hook.log" 2>/dev/null
}
NA_PROBLEMS=""
case "$(_na_log "$LAB_NA/proj/.claude/hooks/session-start-prime.sh")" in
  *"not applicable"*) : ;;
  *) NA_PROBLEMS="$NA_PROBLEMS,silent-about-the-two-checks-that-stood-down" ;;
esac
# Running from outside the project is where both DO apply, so the note must not appear.
case "$(_na_log "$LAB_NA/cache/hooks/session-start-prime.sh")" in
  *"not applicable"*) NA_PROBLEMS="$NA_PROBLEMS,claims-not-applicable-where-the-checks-do-run" ;;
esac
[ -z "$NA_PROBLEMS" ] && ok "not-applicable is logged as its own result, never as silence" \
  || bad "a check that stood down is indistinguishable from one that passed" "${NA_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "ledger: the carrier has a path, and all four hooks agree on it"
# REPORTED FROM THE FIELD ON 2026-08-18, and it is the last open edge of the ownership work.
# Settling WHO a ledger belongs to only helps if everybody else has somewhere to go. The path
# was hardcoded in all four hooks and there was no variable for it among fifteen, so a
# directory carries exactly one ledger. Measured in a project running five sessions in one
# working copy: once the owner stamped it, the other four had no place at all for their
# reasoning, and all three offers in the block were dead ends for them. Claiming it would be
# theft, archiving it would delete somebody elses work, and doing nothing leaves their own
# chain unsaved.
#
# A separate worktree per session remains the recommendation and is the better answer, because
# it gives each session its own everything. This is for the case where restructuring is not on
# the table. Additive and fail-safe: unset behaves exactly as before, and a path set once in
# settings.json puts everyone back on one file, which is today rather than something worse.
LAB_LP="$TMP/lab-ledgerpath"
rm -rf "$LAB_LP"; mkdir -p "$LAB_LP/.claude/hooks" "$LAB_LP/cfg"
cp "$KIT/hooks/session-start-prime.sh" "$KIT/hooks/session-start-reinject.sh" \
   "$KIT/hooks/ledger-lint.sh" "$KIT/hooks/ledger_render.py" "$LAB_LP/.claude/hooks/"
ALT=".claude/ledger-dashboard.md"
printf '# Mine\n\n## TASK\nZX-PATH-OK carrier under a custom path\n\n## DECIDED\n- a\n' > "$LAB_LP/$ALT"
printf '# Theirs\n\n## TASK\nthe default carrier nobody should read here\n' > "$LAB_LP/.claude/session-ledger.md"
_lp() {   # args: hook, stdin json -> output
  (cd "$LAB_LP" && printf '%s' "$2" \
    | env CLAUDE_CONFIG_DIR="$LAB_LP/cfg" \
          SESSION_LEDGER_KIT_INTEGRITY=off SESSION_LEDGER_FILE="$ALT" \
      bash ".claude/hooks/$1" 2>/dev/null)
}
LP_PROBLEMS=""
case "$(_lp session-start-prime.sh '{"source":"startup","session_id":"S1"}')" in
  *ZX-PATH-OK*) : ;; *) LP_PROBLEMS="$LP_PROBLEMS,prime-ignored-the-path" ;;
esac
case "$(_lp session-start-reinject.sh '{"source":"compact","session_id":"S1"}')" in
  *ZX-PATH-OK*) : ;; *) LP_PROBLEMS="$LP_PROBLEMS,reinject-ignored-the-path" ;;
esac
# The lint judges size, so point it at a carrier that is over the limit and see which file it
# is talking about. A lint reading the wrong file would report the wrong project.
python3 -c 'open("'"$LAB_LP/$ALT"'","a").write("\n- ZX-PATH-OK padding\n" + "x"*9000)'
case "$(_lp ledger-lint.sh '{"session_id":"S1"}')" in
  *ledger-dashboard*) : ;; *) LP_PROBLEMS="$LP_PROBLEMS,lint-ignored-or-did-not-name-the-path" ;;
esac
# And it must not start naming the file in the default case, where it would be noise.
python3 -c 'open("'"$LAB_LP/.claude/session-ledger.md"'","a").write("\n" + "x"*9000)'
case "$(cd "$LAB_LP" && printf '{"session_id":"S1"}' | bash .claude/hooks/ledger-lint.sh 2>/dev/null)" in
  *session-ledger.md*) LP_PROBLEMS="$LP_PROBLEMS,names-the-path-even-when-it-is-the-default" ;;
esac
# The guard decides on the carrier too, and it REFUSES ON STDERR: a helper that keeps only
# stdout reads every refusal as a pass, which is a mistake this suite has already made once.
cp "$KIT/hooks/precompact-guard.sh" "$LAB_LP/.claude/hooks/"
rm -f "$LAB_LP/.claude/.checkpoint-ready"*
GUARD_OUT="$( (cd "$LAB_LP" && printf '{"trigger":"manual","session_id":"S1"}' \
  | env SESSION_LEDGER_FILE="$ALT" bash .claude/hooks/precompact-guard.sh) 2>&1 )"
case "$GUARD_OUT" in
  *"no checkpoint"*) : ;;
  *) LP_PROBLEMS="$LP_PROBLEMS,guard-did-not-refuse-an-unprepared-custom-carrier" ;;
esac
# Unset must behave exactly as it always did, or this knob is a migration and not an addition.
DEFAULT_OUT="$(cd "$LAB_LP" && printf '%s' '{"source":"startup","session_id":"S1"}' \
  | env CLAUDE_CONFIG_DIR="$LAB_LP/cfg" SESSION_LEDGER_KIT_INTEGRITY=off \
    bash .claude/hooks/session-start-prime.sh 2>/dev/null)"
case "$DEFAULT_OUT" in
  *"the default carrier nobody should read here"*) : ;;
  *) LP_PROBLEMS="$LP_PROBLEMS,unset-no-longer-reads-the-default" ;;
esac
[ -z "$LP_PROBLEMS" ] && ok "all four hooks read the carrier path, and unset is unchanged" \
  || bad "the carrier path is not honoured everywhere" "${LP_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "ledger: a per-session carrier that a session cannot set an env var to reach"
# REPORTED FROM THE FIELD ON 2026-08-18, one release after the path became a variable: for the
# case that motivated it, the variable is UNREACHABLE. Sessions started from a desktop or IDE
# surface get no environment of their own. Counted in a real session record: 24 fields, none of
# them env, args or command. The only place that reaches hooks is the `env` block in
# settings.json, which is per DIRECTORY, so setting it there puts every session back on one
# file, which is exactly what the variable exists to avoid.
#
# The hooks know the session id at run time, all four of them, so the resolution can happen
# where the knowledge is instead of where the user is expected to be. `auto` set ONCE in
# settings.json gives every session its own carrier, including sessions nobody can hand an
# environment to. Opt-in, because it also ends continuity between sessions in one directory:
# a new session no longer picks the previous ledger up, which is the point for parallel work
# and a loss for serial work.
LAB_AU="$TMP/lab-autopath"
rm -rf "$LAB_AU"; mkdir -p "$LAB_AU/.claude/hooks" "$LAB_AU/cfg"
cp "$KIT/hooks/session-start-prime.sh" "$KIT/hooks/session-start-reinject.sh" \
   "$KIT/hooks/ledger-lint.sh" "$KIT/hooks/precompact-guard.sh" \
   "$KIT/hooks/ledger_render.py" "$LAB_AU/.claude/hooks/"
printf '# Mine\n\n## TASK\nZX-AUTO-OK derived carrier\n' > "$LAB_AU/.claude/session-ledger.S1.md"
printf '# Theirs\n\n## TASK\nthe shared carrier nobody should read here\n' > "$LAB_AU/.claude/session-ledger.md"
_au() {   # args: hook, json -> output including stderr
  ( cd "$LAB_AU" && printf '%s' "$2" \
    | env CLAUDE_CONFIG_DIR="$LAB_AU/cfg" \
          SESSION_LEDGER_KIT_INTEGRITY=off SESSION_LEDGER_FILE=auto \
      bash ".claude/hooks/$1" ) 2>&1
}
AU_PROBLEMS=""
case "$(_au session-start-prime.sh '{"source":"startup","session_id":"S1"}')" in
  *ZX-AUTO-OK*) : ;; *) AU_PROBLEMS="$AU_PROBLEMS,prime-did-not-derive-the-carrier" ;;
esac
case "$(_au session-start-reinject.sh '{"source":"compact","session_id":"S1"}')" in
  *ZX-AUTO-OK*) : ;; *) AU_PROBLEMS="$AU_PROBLEMS,reinject-did-not-derive-the-carrier" ;;
esac
# A DIFFERENT session must not see it. This is the whole point, so it is asserted rather than
# assumed: the second session gets its own empty carrier, not somebody elses full one.
case "$(_au session-start-prime.sh '{"source":"startup","session_id":"S2"}')" in
  *ZX-AUTO-OK*) AU_PROBLEMS="$AU_PROBLEMS,a-second-session-read-the-first-ones-carrier" ;;
esac
# The lint has to judge the same file, or it reports one session's size to another.
python3 -c 'open("'"$LAB_AU/.claude/session-ledger.S1.md"'","a").write("\n" + "x"*9000)'
case "$(_au ledger-lint.sh '{"session_id":"S1"}')" in
  *session-ledger.S1.md*) : ;; *) AU_PROBLEMS="$AU_PROBLEMS,lint-did-not-derive-the-carrier" ;;
esac
# FAIL-SAFE, and this is the branch that must never invent a path. No id, or an id that could
# escape the directory, falls back to the shared default rather than to anything constructed.
case "$(_au session-start-prime.sh '{"source":"startup","session_id":"../../etc/passwd"}')" in
  *"the shared carrier nobody should read here"*) : ;;
  *) AU_PROBLEMS="$AU_PROBLEMS,a-hostile-id-did-not-fall-back-to-the-default" ;;
esac
case "$(_au session-start-prime.sh '{"source":"startup"}')" in
  *"the shared carrier nobody should read here"*) : ;;
  *) AU_PROBLEMS="$AU_PROBLEMS,a-missing-id-did-not-fall-back-to-the-default" ;;
esac
# And an explicit path still wins, so `auto` is one value of the variable and not a mode switch
# that swallows it.
case "$( ( cd "$LAB_AU" && printf '{"source":"startup","session_id":"S9"}' \
  | env SESSION_LEDGER_KIT_INTEGRITY=off \
        SESSION_LEDGER_FILE=".claude/session-ledger.S1.md" \
    bash .claude/hooks/session-start-prime.sh ) 2>&1 )" in
  *ZX-AUTO-OK*) : ;; *) AU_PROBLEMS="$AU_PROBLEMS,an-explicit-path-stopped-working" ;;
esac
[ -z "$AU_PROBLEMS" ] && ok "auto derives a carrier per session, and falls back rather than inventing one" \
  || bad "the derived carrier path misbehaves" "${AU_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "ledger: a session that starts empty is told which ledger lies beside it"
# The price of `auto`, paid in the field on 2026-12-04: a new session was told about its own
# empty file only, the full ledger of the session before it lay in the same directory, and the
# user had to ask for the lost session by hand. Named, never restored: where sessions run side
# by side, the newest ledger belongs to somebody who is still working.
LAB_PD="$TMP/lab-predecessor"
_pd_lab() {   # arg: lab name; PREV is the newest FILLED ledger, a younger skeleton lies on top
  rm -rf "$LAB_PD-$1"; mkdir -p "$LAB_PD-$1/.claude"
  python3 - "$LAB_PD-$1/.claude" "$1" <<'PY'
import os, sys, time
d, kind = sys.argv[1], sys.argv[2]
empty = "# Session Ledger\n_session: x_\n\n" + "".join("## %s\n\n" % s for s in
        ("TASK", "NEXT", "OPEN", "DECIDED", "VERIFIED", "DROPPED", "PLAN"))
full = empty.replace("## TASK\n", "## TASK\nZX-PRED-CONTENT\n")
files = [("EMPTY", empty, 1), ("OWNSKEL", empty, 0)]
if kind == "full":
    files += [("PREV", full, 3), ("OLDER", full, 120)]
for name, text, hours in files:
    p = os.path.join(d, "session-ledger.%s.md" % name)
    open(p, "w", encoding="utf-8").write(text)
    os.utime(p, (time.time() - hours * 3600 - 60,) * 2)
PY
}
_pd() {   # args: lab, hook, source, session id, value of SESSION_LEDGER_FILE
  ( cd "$LAB_PD-$1" && printf '{"source":"%s","session_id":"%s"}' "$3" "$4" \
    | env -u CLAUDE_PROJECT_DIR CLAUDE_CONFIG_DIR="$LAB_PD-$1/cfg" SESSION_LEDGER_KIT_INTEGRITY=off \
          SESSION_LEDGER_FILE="$5" bash "$KIT/hooks/session-start-$2.sh" ) 2>/dev/null
}
_pd_lab full; _pd_lab lonely
PD_PROBLEMS=""
for c in prime:startup:N1 prime:clear:N2 reinject:fork:N3 reinject:fork:OWNSKEL \
         reinject:compact:N4 reinject:resume:N5; do
  IFS=: read -r h s i <<< "$c"
  PD_OUT="$(_pd full "$h" "$s" "$i" auto)"
  case "$PD_OUT" in *'`.claude/session-ledger.PREV.md`, last written 3 h ago'*) ;;
                    *) PD_PROBLEMS="$PD_PROBLEMS,$s-$i-does-not-name-it" ;; esac
  case "$PD_OUT" in *ZX-PRED-CONTENT*) PD_PROBLEMS="$PD_PROBLEMS,$s-$i-injects-it" ;; esac
  case "$PD_OUT" in *ledger.OLDER.md*|*ledger.EMPTY.md*) PD_PROBLEMS="$PD_PROBLEMS,$s-$i-names-the-wrong-one" ;; esac
done
[ -z "$PD_PROBLEMS" ] && ok "startup, clear, fork and a lost ledger name the newest filled one, by path and age" \
  || bad "a session starts empty and nothing says what lies beside it" "${PD_PROBLEMS#,}"
# And silence wherever there is nothing to say. The last case is the shape every session has
# that never set the variable: one shared file, nothing beside it is anybody's business.
PD_PROBLEMS=""
for c in full:prime:startup:PREV:auto full:reinject:compact:OWNSKEL:auto full:reinject:resume:OWNSKEL:auto \
         lonely:prime:startup:N1:auto lonely:reinject:fork:N2:auto full:prime:startup:N6: \
         full:reinject:fork:N7:; do
  IFS=: read -r l h s i v <<< "$c"
  case "$(_pd "$l" "$h" "$s" "$i" "$v")" in
    *'newest filled ledger'*) PD_PROBLEMS="$PD_PROBLEMS,$l-$s-$i-${v:-unset}-speaks" ;;
  esac
done
[ -z "$PD_PROBLEMS" ] && ok "a filled ledger of its own, an empty neighbourhood and a shared file stay silent" \
  || bad "the hint fires where there is nothing to hint at" "${PD_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "ledger: a ledger nobody signed is not silently adopted"
# REPORTED FROM THE FIELD ON 2026-08-18. A session was handed another session's decisions,
# open questions and measurements as its own, and the foreignness check logged foreign=0 the
# whole time. The cause is narrower than it looked and it is a fail-open: the check compares
# `_session:` against the running id, and the ledger carried NO `_session:` line at all, so
# OWNER was empty, the comparison was skipped, and "cannot attribute" came out as "mine".
#
# Every ledger seeded before the stamp existed is in that state, and so is every ledger
# written by an adopted checkpoint that does not know about it. The costs are not symmetric,
# which is what decides this: a wrong "foreign" costs one paragraph of context, a wrong
# "mine" invites a session to append to, trim, or archive reasoning that has no second copy.
LAB_UN="$TMP/lab-unsigned"
rm -rf "$LAB_UN"; mkdir -p "$LAB_UN/.claude/hooks" "$LAB_UN/cfg"
cp "$KIT/hooks/session-start-prime.sh" "$KIT/hooks/ledger_render.py" "$LAB_UN/.claude/hooks/"
_un() {   # args: ledger head -> raw hook output
  printf '%s\n\n## TASK\nsomebody elses task\n' "$1" > "$LAB_UN/.claude/session-ledger.md"
  (cd "$LAB_UN" && echo '{"source":"startup","session_id":"MINE-1"}' \
    | env CLAUDE_CONFIG_DIR="$LAB_UN/cfg" \
          SESSION_LEDGER_KIT_INTEGRITY=off \
      bash .claude/hooks/session-start-prime.sh 2>/dev/null)
}
UN_PROBLEMS=""
case "$(_un '# Session Ledger
_started: 2026-08-15T19:53:48+02:00_')" in
  *"not signed"*|*"nobody signed"*|*"unsigned"*) : ;;
  *) UN_PROBLEMS="$UN_PROBLEMS,an-unsigned-ledger-is-adopted-in-silence" ;;
esac
# A ledger this session signed is its own, and must stay quiet.
case "$(_un '# Session Ledger
_session: MINE-1_')" in
  *"not signed"*|*"nobody signed"*|*"written by a"*)
    UN_PROBLEMS="$UN_PROBLEMS,warns-about-a-ledger-this-session-signed" ;;
esac
# A ledger signed by somebody else keeps the verdict it always had.
case "$(_un '# Session Ledger
_session: OTHER-9_')" in
  *"written by a"*) : ;;
  *) UN_PROBLEMS="$UN_PROBLEMS,lost-the-plain-foreign-case" ;;
esac
[ -z "$UN_PROBLEMS" ] && ok "an unsigned ledger is flagged, a signed one is judged on its stamp" \
  || bad "the ledger owner check fails open" "${UN_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "ledger: the ownership verdict travels on the door that is used all day"
# REPORTED FROM THE FIELD ON 2026-08-19, and reproduced in this repository's own hook log:
#
#   prime    source=startup keep+restore (foreign=1 unsigned=0)
#   reinject source=resume  FIRED emit=5772b complete=1
#
# Two hooks in the same second. prime saw that the ledger belonged to somebody else and said
# so; reinject handed the same ledger to the model with no verdict at all, and the foreign
# TASK stood in that session's context twice with nothing marking it as not its own.
#
# The cause is a split of duties nobody checked against the traffic: ALL of the owner logic
# lived in prime, and prime only runs on startup|clear. reinject covers compact, resume and
# fork, which is the door a working day actually uses, and it carried none of it.
#
# FOREIGN only, deliberately. An unsigned ledger names nobody to be wrong about, and warning
# here would fire on every resume of every ledger that was never stamped, which is most of
# them. That case stays with prime, where the claim instruction already lives.
#
# ANCHORED ON THE LOG FIELD AND ON THE OWNER ID, NOT ON THE SENTENCE. Four assertions in this
# suite once grepped the prose of a warning, so improving a sentence turned them red with no
# change in behaviour. What is actually required is that the hook NOTICES (a machine field in
# the log), that it NAMES the owner (a verdict that withholds the name is useless), and that
# it does both BEFORE the body. The wording is free to change.
LAB_RJ="$TMP/lab-reinject-owner"
rm -rf "$LAB_RJ"; mkdir -p "$LAB_RJ/.claude/hooks" "$LAB_RJ/cfg"
cp "$KIT/hooks/session-start-reinject.sh" "$KIT/hooks/ledger_render.py" "$LAB_RJ/.claude/hooks/"
RJ_OUT=""; RJ_LOG=""
_rj_run() {   # args: stamp line, source -> payload in RJ_OUT, last log line in RJ_LOG
  rm -f "$LAB_RJ/.claude/log/session-ledger-hook.log"
  printf '# Session Ledger\n%s\n\n## TASK\nZX-RJ-OK somebody elses contract work\n\n## DECIDED\n- a decision worth keeping\n' \
    "$1" > "$LAB_RJ/.claude/session-ledger.md"
  RJ_OUT="$( ( cd "$LAB_RJ" && printf '{"source":"%s","session_id":"MINE-1"}' "$2" \
    | env CLAUDE_CONFIG_DIR="$LAB_RJ/cfg" \
          SESSION_LEDGER_KIT_INTEGRITY=off \
      bash .claude/hooks/session-start-reinject.sh ) 2>/dev/null )"
  RJ_LOG="$(tail -1 "$LAB_RJ/.claude/log/session-ledger-hook.log" 2>/dev/null)"
}
RJ_PROBLEMS=""
for RJ_SRC in compact resume fork; do
  _rj_run '_session: OTHER-9_' "$RJ_SRC"
  case "$RJ_LOG" in *foreign=1*) : ;; *) RJ_PROBLEMS="$RJ_PROBLEMS,${RJ_SRC}-did-not-notice" ;; esac
  case "$RJ_OUT" in *OTHER-9*) : ;; *) RJ_PROBLEMS="$RJ_PROBLEMS,${RJ_SRC}-did-not-name-the-owner" ;; esac
done
# FAIL-OPEN. It names the owner, it does not withhold the restore: a session that has taken
# the work over needs the reasoning, and one that has not needs to know whose it is. Refusing
# would turn an attribution problem into a lost-context problem, which is strictly worse.
case "$RJ_OUT" in *ZX-RJ-OK*) : ;; *) RJ_PROBLEMS="$RJ_PROBLEMS,the-verdict-swallowed-the-restore" ;; esac
# And it has to stand BEFORE the body. A note under four thousand characters of somebody
# else's task is read after the contamination it warns about.
case "${RJ_OUT%%ZX-RJ-OK*}" in
  *OTHER-9*) : ;; *) RJ_PROBLEMS="$RJ_PROBLEMS,the-verdict-came-after-the-body" ;;
esac
# A ledger this session signed costs nothing at all.
_rj_run '_session: MINE-1_' resume
case "$RJ_LOG" in *foreign=0*) : ;; *) RJ_PROBLEMS="$RJ_PROBLEMS,judged-our-own-ledger-foreign" ;; esac
# An unsigned one stays prime's case, or every resume of every unstamped ledger nags.
_rj_run '_started: 2026-08-15T19:53:48+02:00_' resume
case "$RJ_LOG" in *foreign=0*) : ;; *) RJ_PROBLEMS="$RJ_PROBLEMS,nagged-about-an-unstamped-ledger" ;; esac
# With no id there is nobody to compare against, so it decides nothing rather than guessing.
rm -f "$LAB_RJ/.claude/log/session-ledger-hook.log"
( cd "$LAB_RJ" && printf '{"source":"resume"}' \
  | env CLAUDE_CONFIG_DIR="$LAB_RJ/cfg" \
        SESSION_LEDGER_KIT_INTEGRITY=off \
    bash .claude/hooks/session-start-reinject.sh ) >/dev/null 2>&1
case "$(tail -1 "$LAB_RJ/.claude/log/session-ledger-hook.log" 2>/dev/null)" in
  *foreign=0*) : ;; *) RJ_PROBLEMS="$RJ_PROBLEMS,guessed-a-verdict-without-an-id" ;;
esac
[ -z "$RJ_PROBLEMS" ] && ok "a restore on compact, resume or fork names a ledger that belongs to somebody else" \
  || bad "the restore path adopts a foreign ledger in silence" "${RJ_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "ledger: with SESSION_LEDGER_FOREIGN=readonly a foreign ledger is read and nothing else"
# Reported from the field, 2026-12-19: short scheduled runs share a directory with a session that
# stays open for weeks. Each of them was told by the prime hook to archive the ledger it found or
# to sign it over, and one of them did, so the long session lost its carrier. With the switch a
# session that did not sign the ledger gets it as background, no hook asks it for anything that
# ends in a write to it, and a guard refuses the writes that come anyway.
#
# THE HOOKS COME FROM THE WIRING, so a new one is held to the same three rules on the day it is
# wired: silent demands for a foreign session, no change at all for the owner, no change at all
# without the switch. The owner is driven through startup, clear, compact, resume and fork alike,
# because the one thing worse than a lost ledger is an owner locked out of his own.
RO_RES="$(python3 - "$KIT" "$TMP/lab-readonly" <<'PY'
import json, os, re, shutil, subprocess, sys
kit, base = sys.argv[1], os.path.realpath(os.path.dirname(sys.argv[2])) + "/lab-readonly"
clean = {k: v for k, v in os.environ.items()
         if not k.startswith(("SESSION_LEDGER_", "CLAUDE_", "GIT_"))}
clean.update(SESSION_LEDGER_CHECKPOINT_TRIGGER="on", SESSION_LEDGER_KIT_INTEGRITY="off",
             SESSION_LEDGER_MAX_CHARS="40")
wired = []
for event, groups in json.load(open(os.path.join(kit, "hooks/hooks.json")))["hooks"].items():
    for group in groups:
        for hook in group["hooks"]:
            for matcher in group.get("matcher", "*").split("|"):
                wired.append((event, matcher, re.search(r"([\w-]+\.sh)", hook["command"]).group(1)))
LEDGER = "# L\n_session: %s_\n\n## TASK\nBACKGROUND-TASK\n\n## NEXT\nstep\n\n## OPEN\n- a question of the owner\n"
def lab(owner, name=[0]):
    name[0] += 1
    root = os.path.join(base, str(name[0]), "proj")
    os.makedirs(root + "/.claude")
    if owner is not None:
        open(root + "/.claude/session-ledger.md", "w").write(
            LEDGER % owner if owner else LEDGER.replace("_session: %s_\n", ""))
    turn = [{"type": "user", "message": {"content": "go"}},
            {"type": "attachment", "attachment": {"type": "plan_mode_exit"}},
            {"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "w1", "name": "Write",
                "input": {"file_path": root + "/.claude/session-ledger.md"}}], "usage": {"input_tokens": 500000}}},
            {"type": "user", "toolDenialKind": "permission-rule", "message": {"content": [
                {"type": "tool_result", "tool_use_id": "w1", "is_error": True, "content": "no"}]}},
            {"type": "assistant", "message": {"content": [{"type": "text",
                "text": "This is your call:\n- keep the old name\n- take the new one\n"}],
                "usage": {"input_tokens": 500000}}}]
    open(os.path.dirname(root) + "/t.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in turn))
    return root
def drive(root, event, matcher, script, sid="me", switch=True, tool=None, cwd=None, path=None, **more):
    env = dict(clean, CLAUDE_PROJECT_DIR=root, HOME=os.path.dirname(root))
    if switch: env["SESSION_LEDGER_FOREIGN"] = "readonly"
    if path: env["PATH"] = path
    data = {"session_id": sid, "transcript_path": os.path.dirname(root) + "/t.jsonl", "cwd": cwd or root,
            "hook_event_name": event, "source": matcher, "trigger": matcher, "prompt": "prepare for compact"}
    if event == "PreToolUse":
        data.update(tool or {"tool_name": matcher, "tool_input": {
            "file_path": root + "/.claude/session-ledger.md", "command": "rm .claude/session-ledger.md"}})
    data.update(more)
    run = subprocess.run(["bash", os.path.join(kit, "hooks", script)], cwd=root, env=env,
                         input=json.dumps(data), capture_output=True, text=True)
    return run.returncode, (run.stdout + run.stderr).replace(root, "ROOT")
def content(root): return open(root + "/.claude/session-ledger.md").read()
problems = []

# 1. WHAT THE HOOKS SAY.
DEMANDS = ("mv ", "mkdir", "archive it", "take the ledger over", "take it over", "claim the ledger", "Append only",
           "Blocked on the user", "Run the `checkpoint` skill", "run the pass", "Run the checkpoint pass",
           "Run /checkpoint", "Trim by", "Retry the same write", "Checkpoint marker for this session")
for event, matcher, script in wired:
    tag = script + "@" + matcher
    root = lab("owner-9"); before = content(root)
    code, said = drive(root, event, matcher, script)
    for word in DEMANDS:
        if word.lower() in said.lower(): problems.append("%s:demands:%s" % (tag, word.strip()))
    if content(root) != before: problems.append(tag + ":changed-the-ledger")
    if event == "PreCompact" and code: problems.append(tag + ":refuses-the-compaction")
    if event == "PreToolUse" and code != 2: problems.append(tag + ":let-it-through")
    if event == "SessionStart":
        for need in ("BACKGROUND-TASK", "owner-9", "read only", "do not edit, move or re-sign"):
            if need not in said: problems.append("%s:lacks:%s" % (tag, need))
    # The owner, whatever door he comes through, and everybody without the switch: as before.
    a = drive(lab("me"), event, matcher, script); b = drive(lab("me"), event, matcher, script, switch=False)
    if a != b: problems.append(tag + ":the-switch-changes-something-for-the-owner")
    if event == "PreToolUse" and a[0]: problems.append(tag + ":locks-the-owner-out")
    code, said = drive(lab("owner-9"), event, matcher, script, switch=False)
    if event == "PreToolUse" and (code or said): problems.append(tag + ":acts-without-the-switch")
    if matcher in ("startup", "clear") and "mv .claude/session-ledger.md" not in said:
        problems.append(tag + ":the-archive-command-is-gone-without-the-switch")
if not any(e == "PreToolUse" for e, _, _ in wired): problems.append("no-guard-is-wired")

# 2. WHAT THE GUARD REFUSES, and what it has to leave alone.
guard = next((s for e, _, s in wired if e == "PreToolUse"), None)
L = ".claude/session-ledger.md"
REFUSED = ["mv %s x.md" % L, "cp /tmp/x " + L, "echo x > " + L, "echo x >> " + L, "echo x >| " + L, ":>" + L,
    "cat a | tee " + L, "tee -a %s < a" % L, "sed -i '' 's/a/b/' " + L, "sed -n -i p " + L, "sed -ni p " + L,
    "sed -n 'w %s' a" % L, "sed 's/a/b/w x' " + L, "rm " + L, "rm -f .claude/session-ledger*", "rm .claude/s*",
    "mkdir -p .claude/session-ledger.archive && mv %s .claude/session-ledger.archive/ledger-$(date +%%s).md" % L,
    "python3 -c \"open('%s','w')\"" % L, "python3 fix.py " + L, "python3 - <<'X'\nopen('%s','w')\nX" % L,
    "cd .claude && mv session-ledger.md x", "cd .claude\nmv session-ledger.md x", "cd .claude; rm *.md",
    "cd .claude/ && rm -rf ../.claude", "mv .claude/ /tmp/x", "mv .claude x", "rm -rf ./.claude", "rm -rf ROOT/.claude",
    "mv \"$PWD/.claude\" x", "mv .cl* x", "rm .claude/*", "rm .claude/{session-ledger,other}.md",
    "rm .claude/sess\"ion-led\"ger.md", "rm .claude/session\\-ledger.md", "rm ROOT/" + L, "rm .claude//log/../session-ledger.md",
    "cat %s && rm %s" % (L, L), "cat %s\nrm %s" % (L, L), "cat %s > %s" % (L, L), "cat a 2>" + L, "cat a &> " + L,
    "cat %s | xargs rm" % L, "cat $(rm %s)" % L, "cat `rm %s`" % L, "cat <(mv %s x)" % L, "$X " + L, "X=1 cat " + L,
    "cat %s > \"$X\"" % L, "cat %s # x\nrm %s" % (L, L), "cat %s#x; rm %s" % (L, L), "git mv %s x" % L, "ln -sf a " + L,
    "truncate -s0 " + L, "dd if=a of=" + L, "perl -pi -e s/a/b/ " + L, "find .claude -delete", "find . -name 'session-ledger*' -delete",
    "bash -c 'mv %s x'" % L, "rm .CLAUDE/Session-Ledger.md", "python3 -c \"open('.claude/Session-Ledger.md','w')\"", "tar --remove-files -cf x .claude", "(cd .claude; mv session-ledger.md x)", "command rm " + L,
    "grep x %s | sort -o %s" % (L, L), "cat %s; ls > .claude/*.md" % L]
ALLOWED = ["cat " + L, "head -50 " + L, "tail -n 5 " + L, "grep -n 'NEXT' " + L, "wc -l " + L, "ls -la .claude", "ls -la .claude/",
    "stat " + L, "shasum -a 256 " + L, "diff %s other.md" % L, "sed -n '1,40p' " + L, "sed -n '/^## NEXT/,/^## OPEN/p' " + L,
    "sed -n -e 1p " + L, "cd .claude && cat session-ledger.md", "grep NEXT %s | head -3" % L, "cat %s 2>/dev/null" % L,
    "cat %s > /tmp/copy.md" % L, "echo --- && cat %s; ls .claude/log" % L, "grep -rn 'a;b > c' .claude", "cat %s 2>&1 | tail -3" % L,
    # and work that has nothing to do with the ledger
    "git status", "rm *.log", "rm -rf build", "rm *", "mv notes.md .claude/notes/", "bash .claude/hooks/x.sh", "mkdir -p .claude/log",
    "cd .claude && rm old.log", "python3 .claude/tools/x.py > out.md", "cp a.md .claude/briefs/a.md", "git add . && git commit -m x",
    "for f in *.md; do sed -i '' s/a/b/ $f; done", "npm test", "cat <<'X' > notes.md\ntext\nX", "rm .claude/other-ledger.md"]
def bash(command, root, **more):
    return drive(root, "PreToolUse", "Bash", guard, tool={"tool_name": "Bash",
                 "tool_input": {"command": command.replace("ROOT", root)}}, **more)[0]
if guard:
    root = lab("owner-9")
    for command in REFUSED:
        if bash(command, root) != 2: problems.append("let-through:[%s]" % command)
    for command in ALLOWED:
        if bash(command, root) != 0: problems.append("refused:[%s]" % command)
    for command in ("mv session-ledger.md x", "rm *", "rm -rf ../.claude"):
        if bash(command, root, cwd=root + "/.claude") != 2: problems.append("let-through-inside-.claude:[%s]" % command)
    os.symlink(root + "/" + L, root + "/link.md")
    for tool in ("Write", "Edit", "MultiEdit"):
        for target, want in ((root + "/" + L, 2), (L, 2), (root + "/link.md", 2), (root + "/notes.md", 0),
                             (root + "/.claude/session-ledger.mine.md", 0)):
            got = drive(root, "PreToolUse", tool, guard, tool={"tool_name": tool, "tool_input": {
                "file_path": target, "content": "about .claude/session-ledger.md"}})[0]
            if got != want: problems.append("%s:%s:exit-%d" % (tool, os.path.relpath(target, root), got))
    # A hand is judged like the session it works for, the one place where it is not left alone.
    for owner, want in (("owner-9", 2), ("me", 0)):
        if bash("rm " + L, lab(owner), agent_id="a1", agent_type="Explore") != want:
            problems.append("a-hand-of-%s:not-%d" % (owner, want))
    # Nobody to compare: no signature, no id, no ledger. The switch speaks about a foreign one.
    for name, owner, sid in (("unsigned", "", "me"), ("no-id", "owner-9", ""), ("no-ledger", None, "me")):
        if bash("rm " + L, lab(owner), sid=sid): problems.append(name + ":refused")
    # Without python3 only the name decides, and it decides against the command.
    tools = os.path.join(base, "bin"); os.makedirs(tools)
    for name in ("bash", "sed", "tr", "head", "awk", "cat", "dirname", "mkdir", "date", "printf"):
        found = shutil.which(name)
        if found: os.symlink(found, os.path.join(tools, name))
    for command, want in (("mv %s x" % L, 2), ("git status", 0)):
        if bash(command, root, path=tools) != want: problems.append("without-python3:[%s]" % command)

    # 3. TAKING IT OVER ON PURPOSE, with the command the guide prints and nothing else.
    block = re.search(r"```bash\n([^`]*_session:[^`]*)```", open(os.path.join(kit, "GUIDE.md"), encoding="utf-8").read())
    if not block: problems.append("the-guide-prints-no-way-to-take-over")
    else:
        root = lab("owner-9"); before = content(root)
        subprocess.run(["bash", "-c", block.group(1).replace("PASTE-THE-ID-HERE", "me")], cwd=root, check=False,
                       capture_output=True)
        if content(root) != before.replace("owner-9", "me"): problems.append("takeover:not-exactly-the-signature")
        if os.listdir(root + "/.claude") != ["session-ledger.md"]: problems.append("takeover:leaves-litter")
        if bash("mv %s x" % L, root) != 0: problems.append("takeover:the-new-owner-is-locked-out")
        if bash("mv %s x" % L, root, sid="owner-9") != 2: problems.append("takeover:the-old-owner-is-not")
        said = drive(root, "SessionStart", "resume", "session-start-reinject.sh")[1]
        if "read only" in said or "BACKGROUND-TASK" not in said: problems.append("takeover:resume-still-says-read-only")
print("%d wired %s" % (len(wired), " ".join(problems)))
PY
)"
case "$RO_RES" in
  [1-9]*" wired ") ok "a foreign ledger is background: nothing asks for a write, and the guard refuses one" ;;
  *) bad "a session can clear away the ledger of another one" "$RO_RES" ;;
esac

# ---------------------------------------------------------------------------
echo "ledger: under auto, readonly covers the ledger a session is told about"
# Two features that met in 1.8.2. Under `auto` a session that starts empty is told which filled ledger
# lies beside its own, and the guard over a foreign ledger looked only at the session's own path. So
# the kit pointed a short run at the reasoning of somebody else and let it be moved away. The hint
# stays, the own ledger stays writable, and what another session signed is refused.
AR_RES="$(python3 - "$KIT" "$TMP/lab-auto-readonly" <<'PY'
import glob, json, os, shutil, subprocess, sys
kit, base = sys.argv[1], os.path.realpath(os.path.dirname(sys.argv[2])) + "/lab-auto-readonly"
clean = {k: v for k, v in os.environ.items() if not k.startswith(("SESSION_LEDGER_", "CLAUDE_", "GIT_"))}
clean.update(SESSION_LEDGER_KIT_INTEGRITY="off", CLAUDE_CONFIG_DIR=base + "/cfg", HOME=base)
problems = []
def lab(name, **ledgers):
    root = base + "/" + name; os.makedirs(root + "/.claude")
    for key, owner in ledgers.items():
        open("%s/.claude/session-ledger%s.md" % (root, "" if key == "shared" else "." + key), "w").write(
            "# L\n%s\n## TASK\nZX-%s\n" % ("_session: %s_\n" % owner if owner else "", key))
    return root
def run(root, script, data, auto=True, switch=True, sid="me"):
    env = dict(clean, CLAUDE_PROJECT_DIR=root)
    if auto: env["SESSION_LEDGER_FILE"] = "auto"
    if switch: env["SESSION_LEDGER_FOREIGN"] = "readonly"
    r = subprocess.run(["bash", "%s/hooks/%s.sh" % (kit, script)], cwd=root, env=env, capture_output=True, text=True,
                       input=json.dumps(dict({"session_id": sid, "cwd": root}, **data)))
    return r.returncode, r.stdout + r.stderr
def tool(root, what, **more):
    name, _, value = what.partition(" ")
    return run(root, "foreign-ledger-guard", {"hook_event_name": "PreToolUse", "tool_name": name, "tool_input":
               {"command": value} if name == "Bash" else {"file_path": root + "/" + value}}, **more)
P, OWN = ".claude/session-ledger.prev.md", ".claude/session-ledger.me.md"
root = lab("both", prev="prev (Manager, Desktop)", shared="older", nobody="")
said = run(root, "session-start-prime", {"source": "startup"})[1]
for need in ("filled ledger beside it is", "write only to your own", OWN, ".checkpoint-ready.me"):
    if need not in said: problems.append("prime-lacks:" + need)
for what in ("Bash mv %s x" % P, "Bash echo x >> " + P, "Bash rm .claude/session-ledger*", "Bash mv .claude x",
             "Bash cat %s > %s" % (OWN, P), "Bash rm .claude/session-ledger.md", "Write " + P, "Edit " + P):
    code, said = tool(root, what)
    if code != 2: problems.append("let-through:[%s]" % what)
    elif "`.claude/session-ledger" not in said or OWN + "` belongs" in said: problems.append("names-the-wrong-one:[%s]" % what)
if "`%s` belongs to another session (`prev`)" % P not in tool(root, "Write " + P)[1]: problems.append("does-not-name-the-owner")
for what in ("Bash cat " + P, "Bash cat %s >> %s" % (P, OWN), "Bash echo x >> " + OWN, "Bash rm " + OWN, "Write " + OWN,
             "Edit " + OWN, "Bash touch .claude/.checkpoint-ready.me", "Bash git status", "Bash rm .claude/session-ledger.nobody.md"):
    if tool(root, what)[0]: problems.append("refused:[%s]" % what)
# Whoever signed it may, nobody is stopped without the switch, and without `auto` the neighbours are
# left alone, because no hook speaks of them.
for name, args in (("its-owner", dict(sid="prev")), ("no-switch", dict(switch=False)), ("no-auto", dict(auto=False))):
    if tool(root, "Bash mv %s x" % P, **args)[0]: problems.append(name + ":refused")
if tool(lab("alone", me="me", shared="me", nobody="", blank=" "), "Bash mv .claude x")[0]: problems.append("nothing-foreign:refused")
# The refusal is meant, so the probe for lifted gates must not ask for a second try, and still does for
# any other file, and for this one without the switch.
for target, switch, want in ((P, True, False), ("notes.md", True, True), (P, False, True)):
    open(root + "/t.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in (
        {"type": "user", "message": {"content": "go"}}, {"type": "attachment", "attachment": {"type": "plan_mode_exit"}},
        {"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "w1", "name": "Write",
            "input": {"file_path": root + "/" + target}}]}},
        {"type": "user", "toolDenialKind": "permission-rule", "message": {"content": [
            {"type": "tool_result", "tool_use_id": "w1", "is_error": True, "content": "no"}]}})))
    said = run(root, "write-gate-probe", {"hook_event_name": "Stop", "transcript_path": root + "/t.jsonl"}, switch=switch)[1]
    if ("Retry the same write" in said) != want: problems.append("probe:%s:%s" % (target, "silent" if want else "asks-again"))
    shutil.rmtree(root + "/.claude/log", ignore_errors=True)
    for left in glob.glob(root + "/.claude/.write-gate*"): os.remove(left)
print(" ".join(problems) or "OK")
PY
)"
[ "$AR_RES" = "OK" ] && ok "the ledger beside an empty one is named, can be read, and cannot be cleared away" \
  || bad "the kit names a foreign ledger and lets it be cleared away" "$AR_RES"

# ---------------------------------------------------------------------------
echo "guard: the shared marker is a fallback, not a free pass for anyone"
# REPORTED FROM THE FIELD ON 2026-08-18: the guard let a compaction through on a shared
# marker written one minute earlier BY A DIFFERENT SESSION, in a directory with five of them.
#
# The fallback itself was the right call and stays: refusing a session its own window because
# it started before the per-session marker existed is worse than the defect. What was wrong
# was the reasoning that it would expire on its own. It does not, because the checkpoint
# instruction still offers the shared path whenever the id cannot be found, so the migration
# never finishes. The fix is to make the fallback ATTRIBUTABLE rather than to remove it: a
# checkpoint that falls back writes its own id into the file, and a shared marker naming a
# different session is refused. An EMPTY shared marker still passes, which is exactly the
# pre-migration case that must not be locked out.
LAB_SM="$TMP/lab-sharedmarker"
rm -rf "$LAB_SM"; mkdir -p "$LAB_SM/.claude"
printf '# L\n\n## TASK\nreal work\n\n## DECIDED\n- something\n' > "$LAB_SM/.claude/session-ledger.md"
_sm() {   # -> allow | block. The guard refuses through EXIT CODE 2 and plain text, not JSON;
          # a helper that looked for a decision field found none and read every refusal as a
          # pass, which is the same shape of mistake this whole section is about.
  (cd "$LAB_SM" && printf '{"trigger":"manual","session_id":"MINE-1"}' \
    | bash "$KIT/hooks/precompact-guard.sh" >/dev/null 2>&1)
  [ "$?" -eq 0 ] && echo allow || echo block
}
SM_PROBLEMS=""
rm -f "$LAB_SM/.claude/.checkpoint-ready"*
[ "$(_sm)" = block ] || SM_PROBLEMS="$SM_PROBLEMS,no-marker-at-all-was-allowed"
: > "$LAB_SM/.claude/.checkpoint-ready"      # the old, unsigned shared marker
[ "$(_sm)" = allow ] || SM_PROBLEMS="$SM_PROBLEMS,the-pre-migration-fallback-was-locked-out"
printf 'OTHER-9\n' > "$LAB_SM/.claude/.checkpoint-ready"
[ "$(_sm)" = block ] || SM_PROBLEMS="$SM_PROBLEMS,a-shared-marker-naming-another-session-waved-us-through"
printf 'MINE-1\n' > "$LAB_SM/.claude/.checkpoint-ready"
[ "$(_sm)" = allow ] || SM_PROBLEMS="$SM_PROBLEMS,our-own-fallback-marker-was-refused"
touch "$LAB_SM/.claude/.checkpoint-ready.MINE-1"
[ "$(_sm)" = allow ] || SM_PROBLEMS="$SM_PROBLEMS,our-own-per-session-marker-was-refused"
[ -z "$SM_PROBLEMS" ] && ok "the shared marker passes when it is ours or unsigned, never when it names another" \
  || bad "the shared-marker fallback is a free pass" "${SM_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "integrity: a stale manifest is caught, and the recipe carries it to a foreign install"
# Two ways this whole mechanism can be quietly useless. A manifest that is not regenerated
# reports drift on a healthy install, which is worse than no check at all. And a manifest
# that the standalone recipe never copies means every foreign install, which is the only
# place the check matters, silently cannot check at all.
MAN_PROBLEMS=""
LAB_M="$TMP/labman"; rm -rf "$LAB_M"; mkdir -p "$LAB_M"
cp -R "$KIT/hooks" "$KIT/skills" "$KIT/commands" "$KIT/tools" "$KIT/sync.sh" "$KIT/.kit-manifest" "$LAB_M/" 2>/dev/null
mkdir -p "$LAB_M/.claude"; cp -R "$KIT/.claude/hooks" "$KIT/.claude/skills" "$KIT/.claude/commands" "$KIT/.claude/tools" "$LAB_M/.claude/" 2>/dev/null
cp "$KIT/.kit-manifest" "$LAB_M/.claude/.kit-manifest" 2>/dev/null
(cd "$LAB_M" && bash sync.sh --check >/dev/null 2>&1) || MAN_PROBLEMS="$MAN_PROBLEMS,check-red-on-a-clean-copy"
# The edit goes into BOTH copies on purpose. Changing only the delivery would leave the file
# comparison red as well, and then this would pass while measuring nothing about the manifest:
# the first cut of this check did exactly that. With the two copies equal, a stale manifest is
# the only thing left that can turn it red.
printf '\n# an edit synced by hand, manifest not regenerated\n' >> "$LAB_M/hooks/ledger-lint.sh"
cp "$LAB_M/hooks/ledger-lint.sh" "$LAB_M/.claude/hooks/ledger-lint.sh"
(cd "$LAB_M" && bash sync.sh --check >/dev/null 2>&1) && MAN_PROBLEMS="$MAN_PROBLEMS,stale-manifest-passes-check"
grep -q 'kit-manifest' "$KIT/README.md" || MAN_PROBLEMS="$MAN_PROBLEMS,recipe-never-copies-the-manifest"
MAN_PROBLEMS="${MAN_PROBLEMS#,}"
[ -z "$MAN_PROBLEMS" ] && MAN_PROBLEMS="OK"
[ "$MAN_PROBLEMS" = "OK" ] && ok "a stale manifest goes red and the recipe ships the manifest" \
                           || bad "the manifest can be stale or absent unnoticed" "$MAN_PROBLEMS"

# ---------------------------------------------------------------------------
echo "plan: the size discipline reaches both files that drive the checkpoint"
# A plan is the most expensive file the checkpoint touches: measured in one real project, a
# single plan document had grown to 116000 characters, about 29000 tokens, and there were
# fourteen of them. Syncing one costs more window than the whole kit. The rule that keeps it
# affordable (spine, evidence, archive, and carried out means gone) has to be in the command
# file too, because that is what runs when the slash command is typed. This is the same
# defect shape as the carrier enumeration, which fell out of step exactly this way.
PLAN_PROBLEMS="$(python3 - "$KIT" <<'PY'
import os, sys
kit = sys.argv[1]
need = {"spine": ("spine",), "archive": ("archive",), "evidence": ("evidence",),
        "the carried-out rule": ("carried out means gone",),
        # Files under ~/.claude/plans are deleted by Claude Code after cleanupPeriodDays, so an
        # archive written there is a record that disappears after a month.
        "an archive that survives": ("never into `~/.claude/plans`",)}
bad = []
for rel in ("skills/checkpoint/SKILL.md", "commands/checkpoint.md"):
    text = open(os.path.join(kit, rel), encoding="utf-8").read().lower()
    for label, forms in need.items():
        if not any(f in text for f in forms):
            bad.append("%s-misses-%s" % (os.path.basename(rel), label.replace(" ", "-")))
print(",".join(bad) if bad else "OK")
PY
)"
[ "$PLAN_PROBLEMS" = "OK" ] && ok "both files that drive the checkpoint carry the plan size discipline" \
                            || bad "the plan discipline is stated in only one place" "$PLAN_PROBLEMS"

# ---------------------------------------------------------------------------
echo "meta: a switch set in the caller does not reach a check"
# The suite is asked itself, in a caller that has switches set, one of them invented here so
# that a typed list of known names would not pass.
INHERITED="$(SESSION_LEDGER_CONTEXT_TOKENS=1000000 SESSION_LEDGER_ZX_INVENTED=1 \
             bash "$KIT/tests/run.sh" --show-inherited 2>&1)"
[ "$INHERITED" = "none" ] && ok "no SESSION_LEDGER_ variable of the caller survives the first lines of this suite" \
  || bad "the environment of the caller leaks into the checks" "$(printf '%s' "$INHERITED" | tr '\n' ',')"

# ---------------------------------------------------------------------------
echo "meta: a checker that crashes must go red, not silently green"
# The failure mode this suite is most exposed to is its own: a check that reports problems
# as text and is asserted with [ -z "$VAR" ] passes when the checker dies, because a dead
# checker prints nothing. Measured: a deliberate syntax error inside one block left the run
# at 40 green while that block measured nothing at all. So every captured checker must say
# OK out loud, and this rule reads the file to make sure the next one does too, including
# itself.
META="$(python3 - "$KIT" <<'PY'
import re, sys, os
src = open(os.path.join(sys.argv[1], "tests/run.sh"), encoding="utf-8").read()
bad = []
# Only one pattern is dangerous: a value produced by a command, then asserted by being
# EMPTY. A checker that dies produces exactly that. Checkers asserted positively (grep for
# a token, compare to a value) already go red when they die, so they are left alone.
for var in set(re.findall(r'^([A-Z_]+)="\$\(', src, re.M)):
    if '[ -z "$%s" ]' % var in src:
        bad.append("emptiness-means-pass:" + var)
print(",".join(bad) if bad else "OK")
PY
)"
[ "$META" = "OK" ] && ok "every captured checker proves it ran, instead of proving nothing" \
                   || bad "an assertion can pass without measuring" "$META"

# ---------------------------------------------------------------------------
echo "hooks: the protocol says what to do when the harness refuses the write"
# REPORTED FROM THE FIELD ON 2026-08-24, from two projects at once. While a plan is in
# flight the harness refuses Write and Edit with "Permission to use Write has been denied"
# and names no cause, and the session ledger is refused with everything else: three times
# on it alone (2026-08-22 02:02, 2026-08-22 18:37, 2026-08-24 00:09). A model that is told
# to append on every event, and never told that the write can come back refused, goes
# looking for a second route to disk instead: four routes in one turn, then a question to
# a sleeping user. The protocol has to name the refusal, or the instruction it carries is
# the thing that starts the hunt.
LAB_PM="$TMP/labpm"; mkdir -p "$LAB_PM/.claude/hooks"
cp "$KIT/hooks/session-start-prime.sh" "$KIT/hooks/ledger_render.py" \
   "$KIT/hooks/kit_integrity.py" "$LAB_PM/.claude/hooks/"
# The loaded case, not a fixture: every section full and a foreign owner, so the task check
# is raised too. That is the largest block this hook ever emits, and it is the one the cap
# has to hold.
python3 - "$LAB_PM/.claude/session-ledger.md" <<'PY'
import sys
body = "# Session Ledger\n_session: SOMEONE-ELSE_\n\n"
for s in ("TASK", "NEXT", "OPEN", "DECIDED", "VERIFIED", "DROPPED", "PLAN"):
    body += "## %s\n" % s + "- an entry long enough to matter, with the command that proved it\n" * 12 + "\n"
open(sys.argv[1], "w", encoding="utf-8").write(body)
PY
PM_CTX="$(cd "$LAB_PM" && echo '{"source":"startup","session_id":"THIS-ONE"}' \
  | bash .claude/hooks/session-start-prime.sh 2>/dev/null \
  | python3 -c 'import json, sys
raw = sys.stdin.read()
try:
    print(json.loads(raw).get("hookSpecificOutput", {}).get("additionalContext", ""))
except ValueError:
    print(raw)')"
PM_SAYS=""
case "$PM_CTX" in *"lan mode"*) PM_SAYS="names-it" ;; esac
# Naming it is half. The other half is what to do, and it has to rule out the one move that
# costs the turn: measured 2026-08-24 18:22:47, a plan was approved and the next two writes
# were still refused, so the session tried a project path, a shell redirect and a scratchpad
# path before it stopped. A retry would have carried it: on the same day at 16:33:52 and
# 16:44:27, outside plan mode entirely, a refused write went through on the next attempt
# 21 and 38 seconds later.
case "$PM_CTX" in *"retry"*|*"Retry"*) ;; *) PM_SAYS="" ;; esac
case "$PM_CTX" in *"route"*) ;; *) PM_SAYS="" ;; esac
# And the approval, because that is where it keeps costing turns: measured five times now,
# most recently 2026-08-30 in another project on this machine, where a plan approved at
# 10:01:18 was followed by writes refused at 10:02:25, 10:03:57 and, after the user had
# answered a question about it, again at 10:05:20. The window is avoidable rather than
# survivable: end the turn at the approval and the next turn writes.
case "$PM_CTX" in *"approval"*) ;; *) PM_SAYS="" ;; esac
# And the shell route by name, because the rule lost to it in the field. Measured 2026-08-30
# in a project running the 1.6.4 wording: the write was refused, the session wrote "Write and
# Edit are locked in this session; the harness itself points at Bash" and took the heredoc.
# It is not wrong about the harness: bypassPermissions mode carries a system reminder that
# asks for file changes through sed and heredocs. A rule that contradicts a system reminder
# without naming it loses, so this one names it.
case "$PM_CTX" in *"heredoc"*) ;; *) PM_SAYS="" ;; esac
# And the write that never needed to happen. The plan file belongs to the harness, which
# writes it from the ExitPlanMode argument, and plan mode refuses every attempt to write it
# by hand. Measured 2026-09-06: a session met that refusal in a fresh project, and the fact
# lived in exactly one place, a skill body that is only loaded when the skill is invoked.
case "$PM_CTX" in *"ExitPlanMode"*) ;; *) PM_SAYS="" ;; esac
[ "$PM_SAYS" = "names-it" ] \
  && ok "the protocol names the refusal and the one move that costs the turn" \
  || bad "protocol silent on a refused write" \
        "it says append on every event, and not that the harness can say no or what to do"
# The second half, and it is why the loaded case is built above: this block shares one
# 10000-character SessionStart result with the restore, so every sentence added to the
# protocol is taken out of somebody's reasoning. A budget checked against a small fixture
# is not checked at all.
PM_LEN=${#PM_CTX}
{ [ "$PM_LEN" -gt 2000 ] && [ "$PM_LEN" -le 10000 ]; } \
  && ok "the loaded startup block stays inside the cap at $PM_LEN characters" \
  || bad "startup block outside its cap" "$PM_LEN characters against a 10000 cap"

# ---------------------------------------------------------------------------
echo "hooks: a restored ledger says what to do with a blocker only the user can lift"
# WEAKER THAN IT LOOKS, AND SAID SO ON PURPOSE. The rule this covers is prose: nothing in
# this kit detects a model that writes "that one is your call" instead of asking. So this is
# a DELIVERY assertion and not a behaviour one. It proves the sentence reaches the model in
# the block it actually receives (PM_CTX above is a rendered restore, not a source file) and
# that the four carriers still name the tool. Whether the model then asks is unmeasured.
BOU_PROBLEMS=""
# Self-probe, for the reason the meta check further down exists: a pattern that matches
# nothing reads exactly like a clean file, so both patterns are fired at a sentence they
# must match.
printf 'the recommendation is the first option, and its description says why' \
  | grep -qiE "recommendation .{0,80}first option" \
  || BOU_PROBLEMS="$BOU_PROBLEMS,recommendation-pattern-matches-nothing"
printf 'Only what blocks `NEXT`, not the whole section.' | grep -q 'blocks `NEXT`' \
  || BOU_PROBLEMS="$BOU_PROBLEMS,clamp-pattern-matches-nothing"
printf '%s' "$PM_CTX" | grep -q "AskUserQuestion" \
  || BOU_PROBLEMS="$BOU_PROBLEMS,restore-block-never-names-the-tool"
# The clamp is the half that turns a channel rule into a frequency rule when it goes
# missing: without it a session start becomes a queue of questions.
printf '%s' "$PM_CTX" | grep -q 'blocks `NEXT`' \
  || BOU_PROBLEMS="$BOU_PROBLEMS,restore-block-does-not-clamp-it-to-NEXT"
# THE COMMAND FILES ARE IN THIS LIST BECAUSE THEY WERE MISSING FROM IT, and that cost a
# release. `/brief` was driven by commands/brief.md then, which carried the whole procedure itself
# and does not read the skill on the way. The first version of this check asserted the four
# files the change had touched, so it went green over a `/brief` that could not ask, and a
# user found it by running the command. The rule is guard the door that is used, not the
# document that describes it.
for f in CLAUDE.example.md skills/session-ledger/SKILL.md skills/brief/SKILL.md \
         skills/checkpoint/SKILL.md commands/checkpoint.md; do
  grep -q "AskUserQuestion" "$KIT/$f" || BOU_PROBLEMS="$BOU_PROBLEMS,$f-lost-the-rule"
done
# And the contradiction has to go, not just be outvoted by a later paragraph: "report only,
# fix nothing" three lines above a step that asks is an instruction fight the earlier line
# wins, because it is read first and it is absolute.
for f in skills/brief/SKILL.md; do
  tr '\n' ' ' < "$KIT/$f" | grep -qiE "[Rr]eport only[.,]? +[Ww]rite no file" \
    && BOU_PROBLEMS="$BOU_PROBLEMS,$f-still-says-report-only"
done
# brief and checkpoint are the two that build the call themselves, so they are the two that
# can drop the recommendation. An option list without a reason is a pre-selection.
for f in skills/brief/SKILL.md skills/checkpoint/SKILL.md commands/checkpoint.md; do
  tr '\n' ' ' < "$KIT/$f" | grep -qiE "recommendation .{0,80}first option" \
    || BOU_PROBLEMS="$BOU_PROBLEMS,$f-asks-without-recommending"
done
[ -z "$BOU_PROBLEMS" ] && BOU_PROBLEMS="OK"
[ "$BOU_PROBLEMS" = "OK" ] && ok "the ask-the-user rule is delivered, and the restore carries it" \
                           || bad "the ask-the-user rule is not where it is supposed to be" "$BOU_PROBLEMS"

# ---------------------------------------------------------------------------
echo "hooks: the rule reaches a session that has no ledger and no CLAUDE.md block"
# REPORTED FROM THE FIELD ON 2026-08-26, and it is the second carrier this rule was missing.
# 1.6.5 put it in CLAUDE.example.md, a file somebody has to append by hand, and in the brief
# and checkpoint commands. A NORMAL turn has neither. Measured in the project where it
# mattered most: `grep -c AskUserQuestion CLAUDE.md` returned 0, and a session there listed
# four things that were the user's to decide as prose, in a reply that was not a briefing.
# The primed block is the only carrier that arrives without an install step, so the rule
# belongs in it, and this asserts it against a project with NO ledger at all: that is the
# path a fresh session takes, and it must not depend on a restore being present.
LAB_BOU="$TMP/labbou"; mkdir -p "$LAB_BOU/.claude/hooks"
cp "$KIT/hooks/session-start-prime.sh" "$KIT/hooks/ledger_render.py" \
   "$KIT/hooks/kit_integrity.py" "$LAB_BOU/.claude/hooks/"
BOU_CTX="$(cd "$LAB_BOU" && echo '{"source":"startup","session_id":"FRESH-ONE"}' \
  | bash .claude/hooks/session-start-prime.sh 2>/dev/null \
  | python3 -c 'import json, sys
raw = sys.stdin.read()
try:
    print(json.loads(raw).get("hookSpecificOutput", {}).get("additionalContext", ""))
except ValueError:
    print(raw)')"
BOU2=""
printf '%s' "$BOU_CTX" | grep -q "AskUserQuestion" \
  || BOU2="$BOU2,a-fresh-session-is-never-told-about-the-tool"
# And it must say it is about the channel, or it reads as an order to stop more often.
printf '%s' "$BOU_CTX" | grep -qi "channel" \
  || BOU2="$BOU2,says-nothing-about-this-being-the-channel-not-the-frequency"
# AND IT HAS TO SURVIVE A COMPACTION, which is a different hook entirely. `compact`,
# `resume` and `fork` are matched by the re-inject, not by this file, so a rule that lives
# only in the primed block dies at the first compaction and every long session loses it
# exactly when the context is thinnest. That is the transition test this project asks for in
# one sentence: what does the change do to somebody who started before it existed, or who is
# mid-session when it lands.
printf '# Session Ledger\n_session: SOME-ID_\n\n## NEXT\n- BOU-TRANSITION-PROBE\n' \
  > "$LAB_BOU/.claude/session-ledger.md"
cp "$KIT/hooks/session-start-reinject.sh" "$LAB_BOU/.claude/hooks/"
BOU_RE="$(cd "$LAB_BOU" && echo '{"source":"compact","session_id":"SOME-ID"}' \
  | bash .claude/hooks/session-start-reinject.sh 2>/dev/null \
  | python3 -c 'import json, sys
raw = sys.stdin.read()
try:
    print(json.loads(raw).get("hookSpecificOutput", {}).get("additionalContext", ""))
except ValueError:
    print(raw)')"
case "$BOU_RE" in
  *BOU-TRANSITION-PROBE*) ;;
  *) BOU2="$BOU2,the-probe-itself-did-not-run-so-this-measures-nothing" ;;
esac
printf '%s' "$BOU_RE" | grep -q "AskUserQuestion" \
  || BOU2="$BOU2,the-rule-dies-at-the-first-compaction"
[ -z "$BOU2" ] && BOU2="OK"
[ "$BOU2" = "OK" ] && ok "the rule reaches a fresh session and survives a compaction" \
                   || bad "the rule depends on a carrier somebody has to install" "$BOU2"

# ---------------------------------------------------------------------------
echo "guard: a turn that hands the user a list of decisions without asking is sent back"
# WHY A GUARD AT ALL, after this kit spent three releases arguing that prose is enough.
# Measured 2026-08-28 in a project where the rule was delivered THREE times over: the primed
# block carried it (7670 characters, the sentence present), the project's own CLAUDE.md
# demanded the tool under its first non-negotiable rule, and the delivered brief command
# carried the closing step. The reply still ended with a heading naming four things that were
# the user's to decide, one of them a written-out question. That is the adherence floor this
# project already recorded once, and no further wording moves it.
#
# NARROW ON PURPOSE, and the narrowness is the whole design. It fires only where all three
# hold: a list of at least two items, a lead-in that hands those items to the user, and no
# AskUserQuestion call anywhere in the same turn. A status list does not trigger it, and
# neither does a single sentence, because the earlier claim sentinel proved that a guard
# hunting words finds words rather than refusals.
GUARD="$KIT/hooks/ask-guard.sh"
AG=""
LAB_AG="$TMP/labag"; mkdir -p "$LAB_AG/.claude/hooks"
[ -f "$GUARD" ] && cp "$GUARD" "$KIT/hooks/transcript_tail.py" "$LAB_AG/.claude/hooks/"
_ag_run() {  # $1 = transcript file, $2 = stop_hook_active (true/false)
  # THE COOLDOWN FILE HAS TO GO BETWEEN CASES, or every negative passes for the wrong reason.
  # Caught in this suite before it shipped: the positive case writes the state, and the four
  # negatives that follow within the window are then silent because of the cooldown rather
  # than because of the logic. A fixture that routes around the thing under test measures
  # nothing and looks identical to a pass.
  rm -f "$LAB_AG/.claude/.ask-guard-state"
  (cd "$LAB_AG" && printf '{"transcript_path":"%s","stop_hook_active":%s,"session_id":"AG"}' "$1" "$2" \
    | bash .claude/hooks/ask-guard.sh 2>/dev/null)
}
# And the cooldown itself needs its own case, since the line above deliberately defeats it.
_ag_cooldown_holds() {
  rm -f "$LAB_AG/.claude/.ask-guard-state"
  (cd "$LAB_AG" && printf '{"transcript_path":"%s","stop_hook_active":false,"session_id":"AG"}' "$1" \
    | bash .claude/hooks/ask-guard.sh 2>/dev/null) >/dev/null
  (cd "$LAB_AG" && printf '{"transcript_path":"%s","stop_hook_active":false,"session_id":"AG"}' "$1" \
    | bash .claude/hooks/ask-guard.sh 2>/dev/null)
}
_ag_msg() {  # build one assistant text message
  python3 -c 'import json,sys; print(json.dumps({"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":sys.argv[1]}]}}))' "$1"
}
HANDOFF='Der Rest ist gemessen.

**Was bei dir liegt**
1. Der neue Block, jetzt in der richtigen Reihenfolge.
2. Das Label zu Tag 2. An welchem sitzt dein DOL, oder an keinem?
3. Die Regel selbst.'
STATUS='Stand der Arbeit:
1. Suite ist gruen.
2. Der Push ist durch.'
{ _ag_msg '{"role":"user"}' >/dev/null 2>&1; } # noop, keeps shellcheck quiet about the helper
printf '%s\n' "$(_ag_msg "$HANDOFF")" > "$TMP/ag-handoff.jsonl"
printf '%s\n' "$(_ag_msg "$STATUS")"  > "$TMP/ag-status.jsonl"
{ printf '%s\n' "$(_ag_msg "$HANDOFF")"
  python3 -c 'import json; print(json.dumps({"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","name":"AskUserQuestion","input":{}}]}}))'
} > "$TMP/ag-asked.jsonl"

if [ ! -f "$GUARD" ]; then
  AG="$AG,no-guard-ships-at-all"
else
  OUT_AG="$(_ag_run "$TMP/ag-handoff.jsonl" false)"
  printf '%s' "$OUT_AG" | grep -q '"block"' || AG="$AG,a-handoff-list-without-a-call-is-let-through"
  # The reason has to name the tool, or the model is blocked and told nothing usable.
  printf '%s' "$OUT_AG" | grep -q 'AskUserQuestion' || AG="$AG,blocks-without-saying-what-to-do"
  # Negative cases matter more than the positive one: a guard that fires on everything is
  # removed within a day, and then the real cases go unwatched again.
  printf '%s' "$(_ag_run "$TMP/ag-status.jsonl" false)" | grep -q '"block"' \
    && AG="$AG,fires-on-a-plain-status-list"
  printf '%s' "$(_ag_run "$TMP/ag-asked.jsonl" false)" | grep -q '"block"' \
    && AG="$AG,fires-even-though-the-turn-did-ask"
  # ONE ROUND OF GRACE, and it is not a courtesy. Reported from a session that counted its
  # own day: four times it asked through the tool and then, in the NEXT turn, reported the
  # answers and listed what still sat with the user. That shape is a report about a question
  # already put through the right channel, not a handover, and without this the guard would
  # fire roughly once per question round. A guard with that rate is switched off within a day.
  # Purely formal, same signal as before, moved back one turn: no content is inspected.
  { python3 -c 'import json; print(json.dumps({"type":"user","message":{"role":"user","content":"frage"}}))'
    python3 -c 'import json; print(json.dumps({"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","name":"AskUserQuestion","input":{}}]}}))'
    python3 -c 'import json; print(json.dumps({"type":"user","message":{"role":"user","content":"antwort"}}))'
    printf '%s\n' "$(_ag_msg "$HANDOFF")"
  } > "$TMP/ag-after-ask.jsonl"
  printf '%s' "$(_ag_run "$TMP/ag-after-ask.jsonl" false)" | grep -q '"block"' \
    && AG="$AG,fires-on-the-report-that-follows-an-answered-question"
  rm -f "$LAB_AG/.claude/log/ask-guard.log"
  printf '%s' "$(_ag_cooldown_holds "$TMP/ag-handoff.jsonl")" | grep -q '"block"' \
    && AG="$AG,cooldown-does-not-hold-so-it-can-block-twice-in-a-row"
  # A SUPPRESSED CHECK MUST NOT LOOK LIKE A PASSED ONE. Reported by a session that found the
  # same shape in its own latch: silence from a cooldown and silence from a clean turn are
  # indistinguishable from outside, so "did not fire" stops meaning anything. A latch owes
  # three answers, yes, no, and "could not measure", and the third belongs in the log.
  grep -q "suppressed" "$LAB_AG/.claude/log/ask-guard.log" 2>/dev/null \
    || AG="$AG,a-cooldown-suppression-is-silent-exactly-like-a-clean-turn"
  # And it must never be able to loop: the harness sets stop_hook_active on the retry.
  printf '%s' "$(_ag_run "$TMP/ag-handoff.jsonl" true)" | grep -q '"block"' \
    && AG="$AG,can-block-its-own-retry-and-loop"
fi
[ -z "$AG" ] && AG="OK"
[ "$AG" = "OK" ] && ok "the guard sends back a handoff list, and stays quiet on the rest" \
                 || bad "the ask-guard does not hold" "$AG"

# ---------------------------------------------------------------------------
echo "hooks: the write-gate probe blocks once and writes down what the block did"
# This hook is a MEASUREMENT that doubles as a fix, and the assertions below are what keeps
# it from becoming a guard nobody has seen fire. The window it aims at is measured: between
# 2026-08-22 and 2026-08-30, five times in two projects and across three harness versions, a
# plan was approved and every following Write in that same turn came back
# `toolDenialKind: permission-rule`, while the identical call landed in the next turn. What
# is NOT measured is whether a blocked stop counts as that next turn, and the record cannot
# say: zero co-occurrences in either direction. So the hook creates the co-occurrence once
# per turn and logs the verdict, and these cases pin its rate while it does that.
LAB_WG="$TMP/labwg"; rm -rf "$LAB_WG"; mkdir -p "$LAB_WG/.claude/hooks"
cp "$KIT/hooks/write-gate-probe.sh" "$KIT/hooks/transcript_tail.py" "$LAB_WG/.claude/hooks/"
_wg_fixture() {   # <file> <approved yes/no> <kind> <trailing ok/none>
  python3 - "$@" <<'PY'
import json, sys
path, approved, kind, trailing = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
rows = [{"type": "user", "message": {"role": "user", "content": "bau das"}}]
if approved == "yes":
    rows.append({"type": "attachment", "attachment": {"type": "plan_mode_exit"}})
rows.append({"type": "assistant", "message": {"content": [
    {"type": "tool_use", "id": "tu1", "name": "Write",
     "input": {"file_path": "/repo/docs/plan.md", "content": "x"}}]}})
rows.append({"type": "user", "toolDenialKind": kind, "message": {"content": [
    {"type": "tool_result", "tool_use_id": "tu1", "is_error": True,
     "content": "Permission to use Write has been denied."}]}})
if trailing == "ok":
    rows.append({"type": "assistant", "message": {"content": [
        {"type": "tool_use", "id": "tu2", "name": "Write",
         "input": {"file_path": "/repo/docs/plan.md", "content": "x"}}]}})
    rows.append({"type": "user", "message": {"content": [
        {"type": "tool_result", "tool_use_id": "tu2", "is_error": False,
         "content": "File created successfully"}]}})
with open(path, "w", encoding="utf-8") as fh:
    for r in rows:
        fh.write(json.dumps(r) + "\n")
PY
}
_wg_run() {   # <transcript> <stop_hook_active true/false> -> hook stdout
  (cd "$LAB_WG" && printf '{"transcript_path":"%s","stop_hook_active":%s}' "$1" "$2" \
    | bash .claude/hooks/write-gate-probe.sh 2>/dev/null)
}
WG_PROBLEMS=""

# The case it exists for.
_wg_fixture "$LAB_WG/t-fire.jsonl" yes permission-rule none
WG_OUT="$(_wg_run "$LAB_WG/t-fire.jsonl" false)"
case "$WG_OUT" in *'"decision": "block"'*) ;; *) WG_PROBLEMS="$WG_PROBLEMS,does-not-fire-on-the-measured-window" ;; esac
case "$WG_OUT" in *"/repo/docs/plan.md"*) ;; *) WG_PROBLEMS="$WG_PROBLEMS,block-does-not-name-the-write-to-retry" ;; esac
rm -f "$LAB_WG/.claude/.write-gate-probe-state"

# Everything else has to stay silent, and each of these is a rate this guard could have had.
_wg_fixture "$LAB_WG/t-noplan.jsonl" no permission-rule none
[ -z "$(_wg_run "$LAB_WG/t-noplan.jsonl" false)" ] || WG_PROBLEMS="$WG_PROBLEMS,fires-without-an-approved-plan"
rm -f "$LAB_WG/.claude/.write-gate-probe-state"
# A human clicking "no" is user-rejected, and retrying that would be arguing with the user.
_wg_fixture "$LAB_WG/t-human.jsonl" yes user-rejected none
[ -z "$(_wg_run "$LAB_WG/t-human.jsonl" false)" ] || WG_PROBLEMS="$WG_PROBLEMS,fires-when-the-user-said-no"
rm -f "$LAB_WG/.claude/.write-gate-probe-state"
# Already recovered inside the turn: there is nothing left to measure.
_wg_fixture "$LAB_WG/t-ok.jsonl" yes permission-rule ok
[ -z "$(_wg_run "$LAB_WG/t-ok.jsonl" false)" ] || WG_PROBLEMS="$WG_PROBLEMS,fires-after-the-write-already-landed"
rm -f "$LAB_WG/.claude/.write-gate-probe-state"
[ -z "$(SESSION_LEDGER_WRITE_GATE_PROBE=off _wg_run "$LAB_WG/t-fire.jsonl" false)" ] \
  || WG_PROBLEMS="$WG_PROBLEMS,off-switch-does-not-switch-it-off"
rm -f "$LAB_WG/.claude/.write-gate-probe-state"

[ -z "$WG_PROBLEMS" ] && ok "it fires on the measured window and on nothing else" \
  || bad "the write-gate probe has the wrong rate" "${WG_PROBLEMS#,}"

# ---------------------------------------------------------------------------
echo "hooks: the probe cannot loop, and its silence is never a missing answer"
# The block is only half the hook. A probe that blocks and never says what happened is a
# guard, not a measurement, and this kit has already paid once for a latch whose silence
# carried no information: a stand-down and a clean turn have to look different in the log.
WG2=""
# The stop that FOLLOWS a block carries stop_hook_active, and there it must never block again.
WG_OUT="$(_wg_run "$LAB_WG/t-fire.jsonl" true)"
case "$WG_OUT" in *block*) WG2="$WG2,blocks-again-on-its-own-block" ;; esac
grep -q "STILL-REFUSED" "$LAB_WG/.claude/log/write-gate-probe.log" 2>/dev/null \
  || WG2="$WG2,no-verdict-when-the-retry-was-refused-again"
# ... and the case the whole hook exists to find.
WG_OUT="$(_wg_run "$LAB_WG/t-ok.jsonl" true)"
case "$WG_OUT" in *block*) WG2="$WG2,blocks-again-on-its-own-block" ;; esac
grep -q "LIFTED" "$LAB_WG/.claude/log/write-gate-probe.log" 2>/dev/null \
  || WG2="$WG2,no-verdict-when-the-block-lifted-the-gate"
# The latch, and it has to SAY that it stood down.
_wg_run "$LAB_WG/t-fire.jsonl" false >/dev/null
WG_OUT="$(_wg_run "$LAB_WG/t-fire.jsonl" false)"
case "$WG_OUT" in *block*) WG2="$WG2,blocks-twice-in-one-turn" ;; esac
grep -q "stood down" "$LAB_WG/.claude/log/write-gate-probe.log" 2>/dev/null \
  || WG2="$WG2,stand-down-is-invisible"

[ -z "$WG2" ] && ok "one block per turn, and the log carries the verdict either way" \
  || bad "the probe cannot answer the question it was built for" "${WG2#,}"

# ---------------------------------------------------------------------------
echo "wiring: every script a hook command calls directly is mode 100755 in git"
# A command wired as a bare path needs the executable bit, or the hook ends with exit 126 and
# nobody sees it. The list is DERIVED from the wiring files, never typed: a new hook is checked
# the moment it is wired. The mode that counts is the one git records, because that is what a
# plugin install and a clone receive. The installation copy is checked too when it is tracked.
XB=""
XN=0
for w in hooks/hooks.json settings-snippet.json; do
  for s in $(grep '"command"' "$KIT/$w" | sed -n 's|.*/hooks/\([A-Za-z0-9_.-]*\.sh\).*|\1|p' | sort -u); do
    XN=$((XN + 1))
    for p in "hooks/$s" ".claude/hooks/$s"; do
      m="$(git -C "$KIT" ls-files -s -- "$p" 2>/dev/null | cut -d' ' -f1)"
      [ -z "$m" ] || [ "$m" = "100755" ] || XB="$XB,$p=$m"
    done
  done
done
[ "$XN" -gt 0 ] || XB="$XB,no-wired-script-found"
[ -z "$XB" ] && ok "all $XN wired scripts are executable in git" \
  || bad "a wired hook script is not executable in git" "${XB#,}"

# ---------------------------------------------------------------------------
echo "shell: every shipped shell file parses under bash 3.2 (the macOS default)"
# Tools are in scope too, not only hooks: a tool that fails to parse is a command the user
# types and gets nothing back from, which looks exactly like a quiet day.
for f in "$KIT"/hooks/*.sh "$KIT"/tools/*.sh; do
  bash -n "$f" 2>/dev/null || bad "syntax" "$(basename "$f") does not parse"
done
ok "all hooks and tools parse"

echo
echo "passed: $PASS   failed: $FAIL"
[ "$FAIL" -eq 0 ] || exit 1
