# Changelog

## 1.9.1 (2026-12-24)

- **A checkpoint you type says again whether `/compact` can run.** 1.9.0 cut the hand-off to one line and
  dropped that with it, so a user had to ask. It now stands on a line of its own below the summary, and it
  says so when it is not ready and what is missing. A checkpoint a hook asked for still says nothing.

## 1.9.0 (2026-12-24)

The checkpoint asks for itself, the compaction waits for it, and the session goes on afterwards. All
of it is off until `SESSION_LEDGER_CHECKPOINT_TRIGGER=on` is set together with the settings in the
README, section "Automatic checkpoint and compaction".

- **An automatic compaction waits for the checkpoint.** `precompact-guard.sh` refuses it silently
  until this session has a marker younger than ten minutes over a ledger with something in it, and
  only between half the threshold and a third above it. Claude Code skips a refused compaction and
  tries again at the next model call [measured on 2.1.354].
- **Whatever breaks in that gate lets the compaction through.** It decides in a subshell, and one exit
  code out of all of them means wait. It also lets go when nobody would ask (`SESSION_LEDGER_LINT=off`),
  when no marker can be written, when the project opted out with `nothing-to-preserve`, when the
  ledger is gone, after an error that says the window is full, and 33000 tokens before the end of a
  window that is declared.
- **The request for a checkpoint picks its moment.** It waits while an agent, a workflow or a teammate
  is running, while the answer ends in a question, and in plan mode, for up to an eighth past the
  threshold. It carries the whole instruction and names the marker, so it needs no skill in the list.
- **After the compaction the session is told to go on**: catch up, think the next steps through, write
  them into `NEXT`, say in three lines what comes next, and continue work that was ordered. A message
  from the user comes before all of it. It opens no dialog.
- **A marker releases one compaction.** It outlived the one it was written for, and two more went through
  in the middle of new work because it was still younger than ten minutes. The restore after a
  compaction removes it now, with the switch on, so a `/compact` you type next needs a new checkpoint as
  well. And the session is told to write only into the sections of its ledger and to leave the marker
  alone: it had set it again unasked and had copied the canary into the file [seen 2026-12-23 in the
  desktop app, 2.1.354].
- **With the switch on, the size warning rides along with that request** and no longer costs a turn of
  its own.
- **`/brief` is one short skill.** At most 1200 characters in three blocks: what is waiting on you,
  what comes next, what is broken. `commands/brief.md` is gone, `/brief` calls the skill.
- **A checkpoint you type ends in one line** instead of four.
- The second wiring check no longer reports a project copy that lies deeper than `.claude/hooks/`.
- 143 assertions. In the desktop app the whole way was watched three times in one test session with
  invented material: twice request, checkpoint, compaction and wake-up, 37 and 47 seconds from the
  request to the next step, and once a turn so long that the compaction came without a checkpoint. In
  that case the work went on where it stood, and what had been decided since the last checkpoint was
  in the summary only, not yet in the ledger. Not watched in the app: `/clear` and a fork.

Upgrading: without the switch, the hooks that run by themselves say what they said in 1.8.2. A
standalone install deletes `.claude/commands/brief.md` by hand, nothing else removes it.
`ledger-lint.sh` now needs `_hook_env.sh` and `transcript_tail.py` beside it to see how
full the window is, so copy the whole `hooks/` folder.

## 1.8.3 (2026-12-23)

A hook wrote into the kit it runs from. CI found it on Linux, right after 1.8.2 went out.

- **`ask-guard.sh` and `write-gate-probe.sh` left `hooks/__pycache__/` behind.** Since 1.8.1 both
  import `transcript_tail.py` from beside them, and Python stores the bytecode of an import next to
  its source. In a clone that turned `sync.sh --check` and three assertions red. The python3 of macOS
  writes none under `-I`, so nothing showed there. Both calls carry `-B` now.
- **The leftover cache of 1.8.1 and 1.8.2 is not reported as a deviation.** With one in the plugin and
  one in `.claude/`, the comparison at session start named it as a differing file. Every delivered
  file is compared as before.
- New assertion: every hook runs under a Python that writes bytecode beside the source, on macOS too,
  and nothing may be left behind (137 assertions).

Upgrading: nothing to do in an installation. In a clone where the hooks of 1.8.1 or 1.8.2 ran on
Linux, delete `hooks/__pycache__/` once; `sync.sh --check` names it until then.

## 1.8.2 (2026-12-23)

The restore arrives again, the briefing stops measuring itself, a worktree session of the desktop
app keeps one ledger, and short runs can be kept off the ledger of a long session. Numbers without
another source were measured on 2026-12-22 on the author's machine and in three real projects.

- **A long ledger was too slow to restore.** Five emptiness tests went through
  `${X//[[:space:]]/}`, which is quadratic in the bash 3.2 that macOS ships. At 5700 characters
  under `de_DE.UTF-8` the prime hook took 25.5 s and the reinject hook 13.8 s, and the harness
  cancels at 10 s, so the session came back without its reasoning. They are pattern matches
  now: 0.08 s each, output byte identical.
- **The log no longer vouches for a restore nobody received.** `FIRED` was written before the
  slow part of the reinject hook, so a cancelled restore read as `FIRED complete=1`. It is
  written after the hand-over.
- **`/brief` took its own call for the last brief**, in 111 of 115 real runs, because tool
  results are recorded as `type: user`. Only text a person typed counts now, so the window
  starts at the brief before.
- **The digest cut the newest lines and kept the oldest.** Failures, your messages and what was
  said now come newest first, and the header says so. The default budget is 16000 characters
  instead of 4000, where 156 of 163 real digests were cut (`SESSION_LEDGER_BRIEF_BUDGET`).
- **The digest judges the ledger the session writes.** The path was fixed; it now follows
  `SESSION_LEDGER_FILE`, `auto` included. A carrier is reported as `NOT MEASURED` instead of
  `current` when there was no transcript entry to compare it with.
- **"Never reported back" is gone**, and the completion count with it. It subtracted two counts
  that do not belong together and called eleven finished agents lost. The start calls remain.
- **Under `SESSION_LEDGER_FILE=auto`, a session that starts empty is told what lies beside it.**
  After startup, `/clear`, a fork, or a compaction without a ledger, one line names the newest
  filled ledger with its path and age. It is named and not restored, because it may belong to a
  session that is still running.
- **A plan archive goes into the project, never into `~/.claude/plans`.** Claude Code deletes
  files there after `cleanupPeriodDays`, 30 days by default (documentation,
  code.claude.com/docs/en/claude-directory, read 2026-12-22).
- The brief reads the ledger file from disk, always, even when a restored block is in context.
- **In a worktree session of the desktop app, the hooks used a ledger the session cannot
  write.** Its hooks run in the main checkout and `CLAUDE_PROJECT_DIR` names it too, while
  Claude Code refuses the session every write to the `.claude/` there [measured 2026-12-22, app
  2.1.354]. The session kept its ledger and its marker in the worktree; the hooks restored the
  other ledger, so `NEXT` was gone after the compaction, and the marker did not count. The
  hooks now go to the checkout the transcript is filed under, if the repository knows it.
  A session that enters a worktree later takes its ledger and its marker along, once: the
  transcript and the right to write move with it (documentation). GUIDE says what happens on
  the way back.
- **The digest goes to the same place.** It read its three files where the last `cd` had left the
  shell, so from a worktree or a subfolder it reported a ledger the session does not use. It now
  asks the rule of the hooks and names the full path when that lies elsewhere. It copies nothing.
- New: **`SESSION_LEDGER_FOREIGN=readonly` keeps short runs off the ledger of a long session.** The
  prime hook tells every session that finds a foreign ledger to archive it or to sign it over,
  and a scheduled run did, under a session that was still open. With the switch the ledger is
  background: no hook asks for anything that ends in a write to it, and the new
  `foreign-ledger-guard.sh` (`PreToolUse`) refuses `Write`, `Edit`, `MultiEdit` and any Bash
  command that names the file or its directory and does more than read. It judges the text of a
  command, so a path in a variable or inside a script gets through. GUIDE says how to hand the
  ledger over on purpose. Unset, every hook says what it said before.
- **Under `auto` the same switch covers the ledgers beside the own one**, the one a new session is
  told about included: it can be read, and it cannot be cleared away. The own ledger stays writable.
- `tests/run.sh` drops every inherited `SESSION_LEDGER_*` variable first. Run from a session
  that declares its window size, one check went red for the setting and not for the code. The time
  limit on the restore is held under `de_DE.UTF-8` and `C`, with the new switch and without (136
  assertions).

Upgrading: a standalone install that wants `SESSION_LEDGER_FOREIGN=readonly` has to wire the
`PreToolUse` guard by hand, the rest needs no rewiring. A script that reads the digest finds the
newest line first in the three blocks named above, and a full path under `CARRIERS` when the session
lives in another directory. Not measured yet: this release on Linux.

## 1.8.1 (2026-12-22)

Six defects that only show when nobody is at the keyboard. Statements about Claude Code marked
"documentation" come from its hooks reference, read 2026-12-22, and are not measured here.

- **The checkpoint nudge asked in every turn, or once and never again.** It armed itself
  whenever the marker moved, but a checkpoint does not empty the window. A checkpoint that
  wrote the shared marker was followed by the next request at once, six in six turns, and one
  that wrote only the session marker silenced the axis for good. The state now holds the token
  level it asked at, one file per session. It asks again after 90000 further tokens
  (`SESSION_LEDGER_CHECKPOINT_STEP_TOKENS`) and after a compaction.
- New: `SESSION_LEDGER_CHECKPOINT_TRIGGER_TOKENS` sets the threshold as a token count and wins
  over the percentage. `SESSION_LEDGER_CHECKPOINT_TRIGGER_KB=off` switches the growth axis off
  alone; any value that is not a number used to switch off both.
- **Hooks no longer speak to subagents.** All seven ran in a subagent as if it were the
  session: it was handed the ledger, asked for a checkpoint, and wrote state. An input with an
  `agent_id` now ends the hook without output and without a file.
- **The summary is told what is open, on an automatic compaction too.** This kit said in three
  places that a `PreCompact` hook cannot instruct the summary. It can (documentation). The
  guardrail is wired to `manual|auto` and hands over `NEXT`, `OPEN` and `DECIDED`, bounded. It
  never refuses an automatic compaction, and the README no longer reads as if it did.
- **A checkpoint does not wait for an answer.** The marker is written before the question to
  the user. A pass a hook asked for asks nothing, puts the question into `OPEN`, and reports
  at most one line.
- **A `cd` does not move the ledger.** The hooks go to `CLAUDE_PROJECT_DIR`, or climb to the
  project, before they touch a path. After `cd .claude` the restore used to find nothing and
  say nothing. The marker path is handed out whole. A session started in a worktree keeps its
  ledger there.
- **`ask-guard.sh` and `write-gate-probe.sh` read the transcript from its end.** On a real
  session of 372 MB, 3.82 s and 3.41 s became 0.11 s each.
- **`write-gate-probe.sh` was committed without its executable bit.** `hooks.json` calls it as a bare
  path, so through the plugin the Stop hook ended with exit 126, and it had been so since the
  script was added. A new assertion derives every directly called script from `hooks.json` and
  `settings-snippet.json` and requires mode 100755 in git (121 assertions).

Upgrading: a standalone install has to be rewired by hand to profit from `manual|auto` and from
commands that start at `CLAUDE_PROJECT_DIR`; the old wiring keeps working as it did. Existing
`.claude/.claude/` folders are left where they are. Not measured yet: a real automatic
compaction, a hook inside a real subagent, and this release on Linux.

## 1.8.0 (2026-10-03)

- **The checkpoint nudge got a second axis, and the first one was never able to see the thing
  the checkpoint is racing.** `ledger-lint.sh` fired on transcript growth since the last
  marker, which is a proxy for "work happened". Its own comment has said so for five releases
  ("a proxy for work, NOT a measure of how full the context window is"), and that admission
  was the whole defect: a session can do 400 KB of small turns at a fifth of the window, and
  it can sit at nine tenths having done almost nothing since the last pass. The KB axis is
  unchanged and stays, because the two measure different quantities. Either one now fires the
  nudge.
- **No hook is handed the fill level** [measured 2026-10-03 against the shipped binary
  2.1.278: the embedded hook documentation names a token count in exactly one place, the
  model-change notification (`context_tokens`), and a `Stop` payload does not carry it]. It is
  derivable from `transcript_path`, which every hook does get: the last `usage` block on an
  assistant line, `input_tokens` + `cache_creation_input_tokens` + `cache_read_input_tokens`.
  Measured against a live 2.6 MB transcript, that came to 361284 tokens and the whole hook run
  took 0.057 s, because the parse reads the tail of the file and grows its window only until
  the block is found.
- **The denominator has to be declared, and nothing can check it.** The window size is in
  neither the transcript nor the payload, so `SESSION_LEDGER_CONTEXT_TOKENS` (default 200000)
  is a statement by the operator rather than a reading. It decides the verdict completely: the
  same 320062 tokens are 160 percent of 200000 and 32 percent of 1000000. That is why the
  nudge names its base, "context at 61 percent of 200000 tokens", and not just a percentage.
- New: `SESSION_LEDGER_CHECKPOINT_TRIGGER_PCT` (default 60) and `SESSION_LEDGER_CONTEXT_TOKENS`
  (default 200000). Both do nothing unless `SESSION_LEDGER_CHECKPOINT_TRIGGER=on`, which still
  ships **off** for the reason it was switched off in the first place: a pass that fires itself
  interrupts work nobody asked to have interrupted, and the person who dogfooded it called that
  sensory overload. The guardrail still refuses an unprepared `/compact`, so nothing is lost by
  waiting for a human.
- A percentage is a level and not a growth, so once crossed it is crossed in every turn. The
  axis therefore fires at most once per checkpoint cycle: line four of
  `.claude/.checkpoint-trigger-state` holds the marker value it fired for, and a marker that
  moved means a checkpoint ran and the next stretch gets its own nudge. A state file from
  before this release has exactly three lines; the missing fourth reads as "has not fired yet",
  so an upgrading session gets one nudge and then the same silence as everybody else. No
  migration step, no version field.
- Without `python3` the token total is unreachable. The axis then steps aside and writes one
  line into the hook log, the KB axis keeps working because it needs nothing but `wc`, and the
  hook stays silent instead of breaking. The assertion for it uses a `python3` that EXISTS and
  fails, which is the harder case: a presence check on `PATH` waves that one through.
- **A Stop hook was writing to stderr whenever its state file was not writable**, which is the
  one channel this hook exists to stay out of. `printf ... >"$FILE" 2>/dev/null` suppresses
  printf's stderr, and `Is a directory` is not printf's: the shell reports a failed redirection
  before printf runs, to the stderr of the enclosing command. Giving both axes one write site
  would have doubled the line, so the write is now wrapped in a group whose stderr is
  redirected, and the exit status still carries the failure. "No state, no nudge" is unchanged.
- Seven new assertions, 98 to 105. Five were red against the unchanged hook. The two that
  assert ABSENCE cannot be red there, since an axis that does not exist is silent for free, so
  they were run against five single-edit mutations of the finished hook instead and each one
  died: the threshold comparison reversed, the opt-in default flipped to `on`, the window
  default raised to a million, the window knob hardcoded, and the state write dropping the
  value it was handed.
- Found while writing those assertions and NOT fixed here, because it belongs to the existing
  KB axis: the suite's own default-off assertion cannot see the default. This repository runs
  the kit on itself, so its `.claude/settings.json` exports
  `SESSION_LEDGER_CHECKPOINT_TRIGGER=off` into every run of `tests/run.sh`, and that
  assertion also measures zero growth against its own fresh baseline. It stays green on a hook
  whose default is `on`. The new assertions clear both variables with `env -u` rather than
  setting them, so what they measure is the shipped default.

## 1.7.1 (2026-09-08)

- **An explicit span silently emptied the git half of the briefing in a project with no
  transcript.** `brief-digest.sh 2h` turns the span into a cut-off date only when a transcript
  exists to anchor it. Without one the literal string `2h` was handed on as the cut, and the
  commits are compared against it as text: `2026-...` sorts below `2h`, so every one of them
  fell out of the window and the report said nothing had happened while the commits sat right
  there. Losing the anchor costs precision, not the whole git half, so the machine clock now
  stands in and the header names the anchor it used, `explicit span 2h, no transcript,
  measured from the clock`.
- **Found in an installation, not here, and that is the part worth keeping.** The fix existed
  as a hand edit in the plugin cache and in one project, and in neither case in the delivery,
  so every release since carried the defect and the two patched copies were invisible to
  everything that checks. It came to light while updating that cache, when the copy turned out
  to differ from the version it was about to be overwritten with.
- The new assertion builds a project with a commit and no transcript at all, asks for `2h`,
  and requires the commit to appear and the header to say `explicit span`. Seen red on both
  halves against the shipped version. 97 assertions to 98.

## 1.7.0 (2026-09-07)

- **The kit stopped taking a position on automatic compaction, and the position was the
  larger half of what it shipped about compaction.** Removed: the `DISABLE_AUTO_COMPACT`
  recommendation in `settings-snippet.json`, `README.md` and `skills/checkpoint/SKILL.md`,
  the `auto_compact` key in `context-manifest.example.yaml`, the resolver `_autocompact_on`
  in `session-start-prime.sh` together with its report and its `SESSION_LEDGER_AUTOCOMPACT_CHECK`
  switch, and every documented claim that a running automatic compaction raises no
  `SessionStart`. Derived rather than typed, so nothing was missed by hand:
  `grep -rlEi 'auto.?compact|DISABLE_AUTO_COMPACT|autocompact' . --exclude-dir=.git` ran at 19
  files and 133 lines before, and 4 files and 11 lines after, all four of them records that
  are meant to keep naming it: this file, two internal working documents, and the workshop
  environment of this repository.
- **The `PreCompact` guardrail is untouched, and the wiring is the reason.** It is matched on
  `manual` in `hooks/hooks.json` and checks the trigger a second time in its own code, so an
  automatic compaction never reached it in the first place. What went out of it is a comment
  claiming the automatic path is meant to be off alongside it, which was a recommendation
  wearing the clothes of a mechanism.
- **What this does to an install that already ran the old snippet: nothing breaks.** No hook
  reads `DISABLE_AUTO_COMPACT` or `SESSION_LEDGER_AUTOCOMPACT_CHECK` any more, so a settings
  file still carrying either keeps working, and the harness keeps honouring the first one on
  its own terms. The session-start block loses its report and the cap it shares is unchanged:
  the loaded startup case still measures 8686 characters against 10000.
- **A removal that stops halfway now goes red, and it was seen red.** `tests/run.sh` derives
  every `SESSION_LEDGER_*` knob the delivery documents and every knob a shipped script reads,
  and fails on the difference. Proved against the exact defect it exists to catch: one
  documentation line naming `SESSION_LEDGER_AUTOCOMPACT_CHECK` after its reader was gone put
  the suite at `FAIL documented-but-unread`. Records are the one subtraction, since an entry
  saying a knob was removed has to keep naming it. 96 assertions to 97; four went out with
  the two blocks whose subject no longer exists, rather than being left to run against
  nothing.

- **The briefing capped its next steps at four, and that cap was never paid for.** Reported
  from use: past four steps the block dropped the rest without saying so, and the reader
  planned a day around a list missing its second half. "Two to four steps" arrived with the
  first version of the skill and carried no reason beside it
  [`git log -S"Two to four steps" -- skills/brief/SKILL.md`, one commit, `e277086`], and no
  assertion ever held it, while the other four in the same skill names its cause, the limit of
  `AskUserQuestion`. What replaces it is a rule about the unit rather than about the count:
  one step is one piece of work and not one command, a chain that runs in only one order is a
  single line named by its end state and carrying where the work stands and which file holds
  the parts, a step that names only a plan is an identifier standing in for the change, and
  whatever does not fit is counted and located instead of dropped. The block stays bounded by
  the 25 lines it already had. Both carriers changed, `skills/brief/SKILL.md` and
  `commands/brief.md`, and the check that keeps those two in step now fails on a typed count
  and on a missing cut line, seen red on all four halves before the edit
  (`SKILL.md-caps-the-next-steps-by-a-number`, `SKILL.md-lets-the-cut-vanish`, and the same
  two for `brief.md`). No new assertion, so the suite stays at 97.


## 1.6.14 (2026-09-06)

- **The one fact that would have prevented the attempt lived where it is not loaded.** Plan
  mode refuses every hand-written change to the plan file, and it is right to: that file
  belongs to the harness, which writes it from the `ExitPlanMode` argument on approval. The
  kit said so in exactly one place, the body of the `session-ledger` skill, and a skill body
  is only in context when the skill is invoked. Measured 2026-09-06: a session in a fresh
  project read the refusal as a problem with the path and went looking, having never been told
  there was nothing to write. The primed block carries it now, so the attempt does not happen
  rather than being refused.
- **The block gained a fact and came out 53 characters shorter, and the cap came down with
  it.** 1280 to 1240. The five append triggers were spelled out twice over ("a decision locked
  (DECIDED, with what it beat)" says once what "DECIDED (with what it beat)" says), and the
  same held for the sentence about questions. A ratchet that only ever loosens stops measuring
  anything, so it is re-tightened after a pass like this, or the next addition spends room
  nobody looked at.


## 1.6.13 (2026-08-30)

- **The rule said "no second route" and lost to a system reminder that says the opposite.**
  Measured 2026-08-30, in a project running the `1.6.4` wording: a write was refused, the
  session wrote that `Write` and `Edit` were locked and that "the harness itself points at
  Bash", and took the heredoc. It was not wrong about the harness. `bypassPermissions` mode
  carries a reminder asking for file changes through `sed`, heredocs or short scripts, which
  is right for normal work and is walking around a permission decision on a refusal. A rule
  that contradicts a system reminder without naming it loses to it, so the primed block now
  names it, and the `session-ledger` skill carries the case. Cap 1210 to 1280.
- **"The next turn writes" was too loose, and the sharper version is measured.** The gate is
  bound to the assistant turn, so what matters is what actually starts a new one. A tool
  result does not: an `AskUserQuestion` answer leaves the next write refused, three times. A
  message from another session does not either, and that one was tested rather than assumed:
  on 2026-08-30 a peer message reached a blocked session as an `attachment` of type
  `queued_command` at 11:45:57, inside the running turn, and the identical write was refused
  again at 11:47:59. What has worked, four times, is a person typing into the session while it
  is idle. The `session-ledger` skill now says that instead of "the next turn".
- **For the record, because it was asked: the refusals are older than every guard in this
  kit.** Counted over every transcript on the measuring machine, refused `Write`/`Edit` calls
  with `toolDenialKind: permission-rule`: 680 of them, the first on 2026-07-24, the heaviest
  single day 2026-07-26 with 100. `ask-guard.sh` shipped on 2026-08-28 and the first line
  about refused writes on 2026-08-24, five weeks after the phenomenon starts. The kit wires no
  `PreToolUse` hook and cannot refuse a tool call at all. What changed this week is that the
  refusal gets named instead of quietly worked around, which makes it visible rather than
  more frequent.


## 1.6.12 (2026-08-30)

- **`hooks/write-gate-probe.sh`, and it is a measurement before it is a fix.** The harness
  refuses `Write` and `Edit` for the rest of the turn in which a plan was approved, with
  `toolDenialKind: permission-rule` and no cause named; `1.6.11` avoids that window by ending
  the turn there, which costs the user one message. The better shape would be a `Stop` block
  that drives the retry itself, and whether that works is genuinely unknown: a block ends the
  stop and the model continues, but nothing says the continuation counts as the next turn. The
  record cannot settle it either. Every transcript on the measuring machine was searched for a
  `Stop hook feedback` block sitting between a `permission-rule` refusal and a write that then
  succeeded, and there were **zero cases in either direction**, the two events have never met.
  So this hook makes them meet, once per turn, and writes `LIFTED` or `STILL-REFUSED` to
  `.claude/log/write-gate-probe.log`. Until that log says one of them, neither may be claimed.
- **Narrow by construction, because rate is what gets a guard switched off.** It fires only
  where all four hold: the turn carries an approved plan, a `Write` or `Edit` in it came back
  `permission-rule`, nothing has written successfully since, and the stop is not itself the
  result of a block. A human clicking "no" arrives as `user-rejected` and is left alone. Six
  negative cases hold that rate, and all of them were seen red against a naive version that
  blocked on every stop.
- **The silence is answerable too.** A stand-down writes `stood down` to the log, and the stop
  after a block writes the verdict instead of blocking again, so "it did not fire" carries
  information rather than looking exactly like a clean turn.
- **The shell trap that the suite caught rather than the reviewer.** An apostrophe inside a
  quoted heredoc that sits inside a command substitution does not parse under bash 3.2, the
  macOS default. The hook was written, read twice and looked fine; `bash -n` in the suite is
  what found it.


## 1.6.11 (2026-08-30)

- **The refused write had one half missing, and it is the half that costs the turns: the
  approval does not lift the gate.** `1.6.4` told the model that a refused write is plan mode
  rather than the path, and to retry once instead of hunting for a second route. That held.
  What it did not say is that an approved plan changes nothing about the gate, so the model
  keeps trying to write inside the same turn and keeps being refused. Measured five times
  across two projects and three harness versions, most recently 2026-08-30: plan approved at
  10:01:18, `Write` refused at 10:02:25 and 10:03:57, the user asked whether the refusal was
  intended, answered "an oversight, try again", and the identical write refused once more at
  10:05:20, because an answer inside the turn is a tool result and not a new turn. The primed
  block now says to end the turn at the approval instead, which avoids the window rather than
  fighting inside it, and costs one message the user was going to send anyway. That raised
  the block's cap from 1150 to 1210 characters, 58 of them spent here.
- **Not built: a `Stop` guard that drives the retry itself.** It is the better shape and it is
  unproven. Every transcript on the measuring machine was searched for a `Stop hook feedback`
  block sitting between a `permission-rule` refusal and a write that then succeeded: zero
  cases, in either direction. A guard nobody has seen fire is structure, and the underlying
  refusal is a harness defect that was reported on 2026-08-28.


## 1.6.10 (2026-08-28)

- **The guard would have fired once per question round, which is the rate that gets a guard
  switched off.** Reported from a session that counted its own day: four times it asked
  through the tool and then, in the NEXT turn, reported the answers and listed what still sat
  with the user. That shape is a report about a question already put through the right
  channel, not a handover, and the guard as shipped could not tell the two apart. It now stays
  silent in a turn that directly follows one containing an `AskUserQuestion` call. Same
  signal, moved back exactly one turn, no content inspected.
- **The gap this leaves is named in the hook rather than solved.** Only one round. If the
  turns after that keep handing decisions over as prose, it fires again. Closing that would
  mean counting decision points since the last answered question, which is no longer a
  question of form, and a guard that starts reading meaning produces exactly the false alarms
  this design exists to avoid.
- **A suppressed check must not look like a passed one.** The cooldown was consulted before
  the turn was examined, so a turn nobody looked at and a turn that came back clean produced
  exactly the same nothing: "it did not fire" carried no information. Reported from a sibling
  project that found the same shape in its own latch. The order is reversed now, the turn is
  examined first, and a suppression is written to `.claude/log/ask-guard.log` saying the turn
  WOULD have been sent back. A latch owes three answers, yes, no, and "I could not measure",
  and the third one has to be visible.
- **The check was passing its negative cases for the wrong reason.** The positive case wrote
  the cooldown file, and the four negatives that ran within the window were silent because of
  the cooldown rather than because of the logic. A fixture that routes around the thing under
  test measures nothing and looks identical to a pass. The state file is removed between
  cases now, and the cooldown gets its own case, since defeating it everywhere else would
  otherwise leave it untested.

## 1.6.9 (2026-08-28)

- **`1.6.8` was published broken, and this is the repair. Do not use `v1.6.8`.** Its tree is
  missing `hooks/ask-guard.sh` entirely while `hooks/hooks.json` wires it, so the plugin
  points at a file that does not exist and five assertions are red in the published
  repository. The kit itself was never wrong; the publication was.
- **The cause was a derived list with a blind spot.** The publication takes its file list from
  what the public repository already tracks, which is right for catching a forgotten edit and
  silently wrong for a NEW file: a file that does not exist over there yet is not in
  `ls-files`, so it is never copied. Adding a hook is exactly the case it could not do. The
  list is now derived from both sides, the target's tracked files plus `.kit-manifest`, which
  `sync.sh` writes from the filesystem, plus `hooks/hooks.json`. Anything not yet tracked in
  the target is printed as `NEW` before the copy rather than assumed.
- **Nothing in the kit's behaviour changed between `1.6.8` and `1.6.9`.** The guard, its
  wiring, its cap and its check are the same. If you are on `1.6.7`, upgrade straight to
  `1.6.9`.

## 1.6.8 (2026-08-28)

- **Prose was measured and it was not enough, so there is a guard now.** Three releases argued
  that a rule of this shape does not need a mechanism. Measured 2026-08-28 in a project where
  the rule was delivered three times over: the primed block carried it (7670 characters, the
  sentence present in the emitted payload, `prime source=startup FIRED` in that project's hook
  log), the project's own `CLAUDE.md` demanded the tool under its first non-negotiable rule,
  and the delivered `brief` command carried the closing step. The reply still ended with a
  heading naming four things that were the user's to decide, one of them a written-out
  question. That is the adherence floor, and no further wording moves it.
- **`hooks/ask-guard.sh`, on `Stop`, and it blocks rather than whispers.** A Stop hook that
  returns `additionalContext` reaches the model after the turn is over, which helps next time
  and not this time. `{"decision":"block","reason":...}` ends the stop instead, so the user
  gets the answer they were going to get PLUS the question. The reason names what to do: at
  most four, recommendation first with its reason, do not repeat the list as prose.
- **Narrow, and the narrowness is the design.** It fires only where all three hold: a list of
  at least two items, a lead-in that hands those items to the user, and no `AskUserQuestion`
  call anywhere in the same turn. A status list does not trigger it, a single sentence does
  not, and a turn that did ask does not. The earlier claim sentinel in a sibling project
  proved the alternative: a guard hunting words finds words rather than refusals.
- **It cannot loop**: `stop_hook_active` returns immediately, and a cooldown file is the second
  belt. Off with `SESSION_LEDGER_ASK_GUARD=off`. The check covers all five behaviours, the one
  positive and the four negatives, and was seen red with `no-guard-ships-at-all` first.

## 1.6.7 (2026-08-26)

- **The rule had no carrier for an ordinary turn.** 1.6.5 put it in `CLAUDE.example.md`, a
  file somebody has to append by hand, and 1.6.6 put it in the `brief` and `checkpoint`
  commands, which only a slash command reaches. A normal reply has neither. Measured in the
  largest project installed here: `grep -c AskUserQuestion CLAUDE.md` returned 0, and a
  session there closed a report with four things that were the user's to decide, listed as
  prose. The primed session-start block carries the rule now, because it is the one carrier
  that arrives in every project without an install step, and the block's cap goes from 880 to
  1150 characters for it. That cap has been raised twice before, both times for a fact no
  session can derive on its own, and this is the same test.
- **And it had to survive a compaction, which is a different hook.** `compact`, `resume` and
  `fork` are matched by the re-inject, not by the primed block, so a rule carried only in the
  latter dies at the first compaction, exactly when a session is most likely to hand a
  decision back as a sentence. The re-inject carries the same text now, word for word, so the
  two cannot drift.
- **The check asserts both**, against a project with no ledger at all (the path a fresh
  session takes) and against a real re-inject with a probe token, so the transition is
  measured rather than hoped for. Seen red first: two findings before the primed block was
  written, and one more, `the-rule-dies-at-the-first-compaction`, before the re-inject was.

## 1.6.6 (2026-08-26)

- **1.6.5 put the new step in the skill and not in the command, and the command is what
  runs.** `/brief` is driven by `commands/brief.md`, which carries the whole procedure itself
  and never reads the skill on the way, so the closing step existed in a document nobody
  executes. Worse than absent: line 6 of that file said `Report only. Write no file, commit
  nothing, fix nothing`, three lines above nothing, and an absolute instruction read first
  wins over a paragraph that is not there. Found by the first real `/brief` after the
  release, in a project whose own `CLAUDE.md` already demands the tool on any unclarity: the
  command text beat the project rule. `commands/brief.md` and `commands/checkpoint.md` carry
  the step now, and the contradiction is gone rather than outvoted.
- **The assertion went green over it, because it checked the four files the change had
  touched.** That is the design document, not the door that is used. It now covers the two
  command files as well, and it fails on a `report only` line surviving next to a step that
  asks. Seen red against the broken state first: five findings, one per real defect.

## 1.6.5 (2026-08-25)

- **A question that only the user can settle was allowed to stay a sentence.** "That one is
  your call", "this stays open", an `OPEN` item written down and never put to anybody: all of
  them look like the question was handled, and none of them can be answered by clicking. The
  kit now says, in the four places a model reads, that when a question cannot be settled from
  the code, the repository or a sensible default, and `AskUserQuestion` exists, that tool is
  the channel, with a recommended option first and its reason in that option's description.
  `CLAUDE.example.md` carries the rule, the `session-ledger` skill carries it for an `OPEN`
  item, and `brief` and `checkpoint` end by putting what is blocked on the user to the user:
  at most four, the ones that hold up the most, and the rest named in the report so a cut is
  visible rather than silent. A restored ledger says the same for whatever stands in the way
  of `NEXT`.
- **It is a rule about the channel, not about how often to stop.** Nothing here asks for more
  questions. What can be decided from the work is still decided without asking, and the
  re-presentation at a session start is clamped to what blocks `NEXT`, because the whole
  `OPEN` section would turn every start into a queue. The condition is the tool's presence,
  not a kind of session: a sub agent, a headless run and a scheduled run do not have
  `AskUserQuestion` in their tools, so the rule resolves itself there and names a fallback
  instead of becoming a dead letter.
- **Its effect is unmeasured, and the check knows it.** There is no detector: a guard that
  fires on the words "your call" would find words rather than refusals, which is the failure
  this kit already recorded once. The suite asserts delivery only, that the sentence reaches
  the model in a rendered restore and that the four carriers still name the tool. Whether a
  model then asks instead of writing the sentence is not tested, and no document here claims
  otherwise.

## 1.6.4 (2026-08-24)

- **The protocol told the model to write on every event and never that the write can be
  refused.** Plan mode refuses `Write` and `Edit`, the session ledger included, and the
  refusal names no cause at all: `Permission to use Write has been denied`, nothing else, so
  it reads like a rule about the path when it is a gate on the mode. Reported from the field
  on 2026-08-24 out of two unrelated projects at once: a session read it as a path problem
  and tried the plan file, a project directory and twice a shell heredoc, then asked a
  sleeping user which route to take, while the events it was holding went nowhere. Three of
  those refusals landed on the ledger itself (2026-08-22 02:02, 2026-08-22 18:37,
  2026-08-24 00:09), and the gate can outlast the approval: after one approved plan, four
  writes in the same turn were refused across 58 minutes, and the identical write went
  through unchanged in the turn after the next user message. One line in the primed protocol
  now names it, which is what raised that block's cap from 800 to 880 characters, and the
  `session-ledger` and `checkpoint` skills carry the measurement and what to do instead. A
  planning pass is the phase that produces the most `DECIDED` and `DROPPED` material of any,
  so this was losing exactly the content the ledger exists for.
- **Naming the refusal was half of it: the other half is one retry.** Reported again the same
  evening, with the approval timestamped: a plan approved at 18:22:47, the next two writes
  refused anyway, and the session tried a project path, a shell redirect and a scratchpad
  path before stopping to ask, 29 minutes in. A single retry would have carried it, and not
  only in a plan pass: on the same day at 16:33:52 and 16:44:27, outside any plan mode, a
  refused write went through unchanged on the next attempt 21 and 38 seconds later. So the
  protocol now says retry once, never take a second route, and the skills add the rest: after
  an approval the first act is not a write, and a write that stays refused ends the turn
  rather than starting a hunt. Where a stop condition is running the next turn starts by
  itself, so the recovery costs nobody a message.
- **A derived path set swallowed a directory the harness owns.** The install-recipe check
  collected every `.claude/<dir>` named in a delivered command or skill and required the
  recipe to create it. It anchored nowhere, so writing `~/.claude/plans` in a sentence about
  where the harness saves an approved plan put the recipe in the red for a path no install
  may create. The set is now anchored at the project.

## 1.6.3 (2026-08-23)

- **The briefing digest read two clocks as one.** A transcript stamp is UTC, while git output,
  file modification times and the hook log are local. The digest printed both side by side and
  COMPARED them in four further places, all the while stripping the zone instead of converting
  it. Measured 2026-08-22 under CEST: a window header reading `to 14:00` stood directly above a
  commit list running to `15:51`, the same moment two hours apart. That much is only confusing.
  The reason it is a defect is the line underneath: the carrier called the session ledger
  current while a quarter of an hour of entries had already landed after it was written,
  because the offset moves the UNSAVED count in the direction that HIDES unsaved reasoning,
  which is the one number the briefing exists to raise. The window filter, the git filter and
  the hook filter carried the same error. The conversion now happens once, on the way in, so
  all five sites agree; correcting the display sites instead would have fixed the header and
  left the four comparisons broken. Per stamp rather than by one offset, so a window that spans
  a summer time change stays honest.
- **Four test fixtures stamped local time and labelled it `Z`.** They round-tripped for exactly
  as long as the subject stripped the zone, so they could never have caught the defect above: a
  fixture that lies in the same direction as the bug is not a test. They now emit real UTC, and
  the new assertion forces a zone instead of reading the machine's, because none of this is
  visible in UTC and the suite has to fail in Reykjavik too.

## 1.6.2 (2026-08-19)

- **Documentation that 1.6.0 and 1.6.1 had just made false.** Next to the backup step the
  README still explained that an update is about to overwrite a file you adopted on purpose,
  which stopped being true one release earlier; the backup is still worth taking, for the
  file you changed and never listed, and it now says that instead. The GUIDE still credited
  the foreign-ledger flag to the startup hook alone, and named the restore hook as doing
  nothing but handing the ledger back. Both are the shipped explanation of a mechanism that
  had changed under them, which is the failure this kit exists to prevent, so they are
  corrected rather than left to the next release.

## 1.6.1 (2026-08-19)

- **Half of a two-clause promise was true.** Next to the install block the README says that a
  file you adopt on purpose goes into `.claude/.kit-adopted`, that the integrity check then
  stops reporting it, **and that an update leaves it alone instead of quietly replacing a
  decision you made**. The first clause held: the integrity check parses that list. The second
  did not, because the update is the same copy block as the install and the block never read
  it, so every documented update overwrote every adopted file without a word. Found while
  preparing to update real installations, two of which carry 16 and 10 such lines. The block
  now skips them, parsed exactly the way the integrity check parses them, so the two cannot
  drift apart. On a first install the list does not exist and the change is a no-op, and a
  file the list does not name is still replaced, which is asserted in both directions.

## 1.6.0 (2026-08-19)

- **The ownership verdict was missing from the door that gets used all day.** All of the
  attribution logic lived in the prime hook, which runs on `startup` and `clear`, while the
  restore hook covers `compact`, `resume` and `fork` and carried none of it. Reported from
  the field and then found in this repository's own log, two hooks in the same second: prime
  logging `foreign=1` and the restore hook handing the very same ledger to the model with
  nothing said. Another session's TASK stood in that context twice with no sign it was not
  its own. A restore on those three sources now names the owner, before the body rather than
  after it, and the log carries `foreign=` so the decision is visible without reading the
  payload. It still restores: a session that has taken the work over needs the reasoning, and
  refusing would turn an attribution problem into a lost-context problem. Foreign only, and
  that is a decision rather than an omission, because an unsigned ledger names nobody to be
  wrong about and a warning there would fire on every resume of every ledger nobody stamped.

- **A plugin user who had ever updated was running the tools they first installed.** The
  documented line for locating `brief-digest.sh` and `effect-probe.sh` globbed the plugin
  cache and stopped at the first hit, and a shell glob sorts lexically, so `1.0.0` beat
  `1.5.1`. The cache keeps every version ever installed: measured with eight of them in one
  cache, `/brief` ran the digest from the first release and every fix since had never reached
  that reader, silently, with no error to notice. The line now takes the newest by write time.
  Found while repairing a shell alias that had the same glob and had turned into a multiple
  read, which was the visible half of the same mistake.

- **In a working copy shared by several sessions, quoted lines said nothing about where they
  came from.** The digest resolves transcripts by working directory, so it reads all sessions
  in that directory, which is right for a briefing about a person's day. What was wrong is
  that messages the user had sent to OTHER sessions were listed together with their own,
  unmarked, and the budget then cut the blocks that carried the difference. Lines now carry a
  short session mark, and only when the window actually holds more than one session, so the
  ordinary single-session case pays nothing for a distinction it does not have.

## 1.5.1 (2026-08-18)

- **Following the documentation could wire the kit twice.** The two install paths are written
  as alternatives and nothing said they are exclusive, so somebody who already has the plugin,
  here or at user scope, and then runs the standalone block ends up with both. Measured by
  following this page: every hook fires twice and the restore is placed in the context twice,
  against a budget meant to cap it once. It is not an error, both copies exit 0, and that is
  what makes it expensive, because nothing looks wrong. The kit has reported the doubling at
  session start since 1.2.0, and a report after the fact is second best; the recipe now rules
  it out before it copies, with the one command that shows an existing install.

## 1.5.0 (2026-08-18)

- **The carrier path from 1.4.0 was unreachable for the case that motivated it.** Sessions
  started from a desktop or IDE surface get no environment of their own: counted in a real
  session record, 24 fields, none of them env, args or command. So the only place a user could
  set `SESSION_LEDGER_FILE` was the `env` block in settings.json, which is per DIRECTORY and
  therefore puts every session back on one file, which is precisely what the variable exists to
  avoid. It shipped with an instruction ("in the shell that starts the session") that a whole
  class of users cannot follow, and nothing said so. `SESSION_LEDGER_FILE=auto` moves the
  resolution to where the knowledge already is: the hooks receive the session id, so one
  setting in settings.json gives every session its own `.claude/session-ledger.<id>.md`,
  including sessions nobody can hand an environment to. Fail-safe, and that branch is asserted
  rather than assumed: a missing id, or one that could escape the directory, falls back to the
  shared default instead of building a path out of it. Opt-in, because it also ends continuity
  between sessions in one directory, which is the point in parallel and a loss in series.
  Found by the same measurement that found the lint judging one carrier and naming another,
  because its session id was parsed after the size had already been taken.

## 1.4.0 (2026-08-18)

- **A directory carried exactly one ledger, and settling ownership turned that into a dead
  end.** The path was hardcoded in all four hooks and had no variable among fifteen. Measured
  in a working copy running five concurrent sessions: once the owner had stamped the ledger,
  the other four had nowhere at all to put their reasoning, and every route the ownership
  block offers was closed to them, since claiming it would be theft and archiving it would
  delete somebody else's work. `SESSION_LEDGER_FILE` gives each session its own carrier. All
  four hooks read it, unset behaves exactly as before, and a separate git worktree per session
  remains the recommendation, because it separates everything rather than only the carrier.
  The size warning names the file when it is not the default, since with several carriers in
  one directory "the session ledger" identifies nothing.

- **Two checks stood down without saying so.** The shadow check and the double-wiring check
  both need a second reference point on the machine, so both are gated on where the hook runs
  from and stand down when it is the project's own copy under `.claude/hooks`, which is the
  majority shape. That is correct, and it was invisible. Measured on 2026-08-18: two sessions
  compared notes on a field run, saw four checks stay quiet, and both got the tally wrong in
  opposite directions, because silence that means "passed" and silence that means "could not
  apply here" look identical in a log. They are logged as their own result now. The same run
  showed the integrity check is self-referential in a copied tree, verifying the copy against
  the manifest beside it, which is the limit the checker already states in its own header.
- The `_session:` line in the unsigned-ledger block ran to 110 characters against the ~88 the
  surrounding paragraph is set to, because the id was inlined into a line that was already
  near the limit. It sits on its own indented line now. Cosmetic, found in a field run of
  1.3.0, and held back from a release of its own rather than spending a tag and five
  installation updates on a line break.

## 1.3.1 (2026-08-18)

- **Updating an installation left mess in the adopter's repository, and the kit caused it.**
  An update overwrites files somebody may have adopted on purpose, so whoever runs one keeps a
  backup first, and the only sensible place for it is beside what it backs up, under
  `.claude/`. Nothing covered that path. Measured in a real project: 18 files from two backup
  directories tracked in git, on top of three markers and the hook log, because `.gitignore`
  said nothing about `.claude/` at all. Both ignore lists now cover
  `.claude/.kit-backup-*/`, and the README documents the update itself, with the backup
  under the name the ignore list knows and a pointer at `.kit-adopted` for what to keep.
  The derived check could not have caught this and that is not a flaw in it: it reads the
  paths the SCRIPTS write, and no script writes a backup. A procedure in the README does, so
  the new assertion derives from the README, the same rule the phrase-trigger check follows.
  86 assertions.

## 1.3.0 (2026-08-18)

Seven defects, none of them found here. Two sessions running the kit in other projects
measured their own installation and reported what it did, which is the only way most of these
could have surfaced: every one of them looks correct from inside a working checkout.

- **A ledger nobody signed was silently adopted as your own.** The owner check compares the
  `_session:` stamp against the running session, and a ledger with no stamp at all skipped the
  comparison entirely, so "cannot attribute" came out as "mine". Measured in a project with
  five concurrent sessions: one was handed another session's decisions, open questions and
  measurements as its own, with `foreign=0` in the log throughout, and came within a step of
  appending to them. Every ledger seeded before the stamp existed is in that state, as is every
  one written by an adopted checkpoint that does not know about it. There is now a third
  verdict between mine and foreign: unsigned ledgers say so, ask the session to compare
  `## TASK` against its actual task, and offer both the claim and the archive. The costs are
  not symmetric, which is what decided it: a wrong "foreign" costs a paragraph of context, a
  wrong "mine" invites a session to trim or archive reasoning that has no second copy.
- **The compaction guardrail waved a session through on another session's marker.** The shared
  marker is a fallback for sessions that started before the per-session one existed, and the
  reasoning shipped with it was that the fallback would expire on its own once checkpoints
  wrote only the new path. It does not: the checkpoint still offers the shared path whenever
  the session id cannot be found, so shared markers keep being produced and the migration never
  ends. Measured: a compaction allowed on a marker written one minute earlier by a different
  session, with two more from dead sessions beside it. The fallback stays, because locking a
  session out of its own window is still worse, and it becomes attributable instead: a
  checkpoint that falls back writes its id into the file, and a marker naming somebody else is
  refused. An unsigned shared marker still passes, which is the pre-migration case.
- **The double-wiring warning asserted two things it had never measured**, one release after
  it was added. It said the restore was in the context twice and that the log showed two
  identical lines per event. Both were checked in the field and both were false there, because
  the settings file it had found the wiring in was invalid JSON and the harness had discarded
  it, so only the plugin was firing. It now reports what it can see, the wirings, and says in
  the same breath that firings are a different question and the log is where they are.
- **A settings file the harness threw away is not a wiring, and now it is reported.** One
  trailing comma made `.claude/settings.json` invalid, and the harness discarded the whole
  file: `env`, `permissions.allow` and `permissions.deny` inert for 19 hours, including a rule
  protecting `.env` and one blocking `rm -rf`, with nothing anywhere saying a word. Not a
  defect in this kit, and reported anyway, because the kit reads those files already and is
  the only thing in the room that can see the hole (`SESSION_LEDGER_SETTINGS_CHECK`).
- **The wiring report said "twice" and counted files, not wirings.** A settings file can wire
  the same script more than once inside itself: measured, `session-start-reinject.sh` twice
  under SessionStart, so with the plugin that hook fired three times while the text said twice.
  It counts now. The first version of the count used `grep -c`, which counts matching LINES,
  and a settings file written by a tool is one line, so three wirings counted as one. That was
  caught by the assertion written for the fix.
- **The wiring report recommended the lossy direction first.** It offered "drop the settings
  entries and keep the plugin" and "disable the plugin and keep the local copy" as equals. In
  the project that reported it the LOCAL copies were the newer ones, four hooks of five,
  deliberately adopted and documented, and a session followed the order the text named first
  and had to retract it after diffing. This is the same mistake the integrity report already
  fixed once: a digest cannot tell an old file from an improved one, so it must not point at a
  direction. The report now says which way is not knowable and names `.kit-adopted`.
- **`brief-digest.sh` reported stale git facts in the voice of measurements.** On a checkout 32
  commits behind its upstream it printed "no commits in window" while 24 commits sat on the
  branch inside that window, and called a carrier file unsaved that had been written an hour
  earlier. A briefing repeating that tells somebody they wrote nothing all day. The tree is
  deliberately NOT swapped for the upstream, since the local checkout is what the session
  worked in; it is declared in the header instead, in the same voice as `INCOMPLETE` and
  `CUT FOR SPACE`, and silent on a tree that is current or has no upstream.
- Five more assertions, 85 in total, each seen red against the version that still carried the
  defect. Four of the existing ones had to be re-anchored: they matched the wording of the
  warning rather than the log line, so improving a sentence turned them red without any
  behaviour changing, which is the substring trap this suite already has a rule about.

## 1.2.0 (2026-08-17)

- **The kit wired twice fired twice, and nothing said so.** A plugin brings its own wiring in
  `hooks/hooks.json`, a project can wire the same scripts again in `.claude/settings.json`,
  and the harness honours both. Measured in this repository straight out of the hook log:
  four events carry an identical line twice, in the same second. The cost is not cosmetic,
  because the restore is placed in the context twice, so a 6076 byte block becomes 12152
  against a budget of 6000 and the budget that exists to protect the window is bypassed by a
  factor of two while every log line still reads healthy. The session-start hook now names
  the second wiring and asks for one spoken sentence. Reported rather than suppressed on
  purpose: suppressing means one instance deciding the other already ran, and a wrong
  decision there silently drops the restore, which is the loss this kit exists to prevent.
  Silent on a plain standalone install, on a plain plugin install, and inside the kit
  repository, where both wirings are deliberate (`SESSION_LEDGER_DOUBLE_WIRE_CHECK`).
- One more assertion, 80 in total, seen red against the version that still had the defect.

## 1.1.0 (2026-08-17)

Every defect below was found the same way: by installing the kit somewhere that is not this
repository, or by reading the logs of installations that had been running for weeks, and
measuring what actually happened. Most of them were invisible from inside a working
checkout, which is why the test suite grew a third install layout before anything else was
touched. Two entries correct a premise rather than a line of code, and they say so.

- **`/brief` and `/prove` could never find their scripts on a plugin install.** The shipped
  line resolved through `${CLAUDE_PLUGIN_ROOT}`, which is substituted for hook commands and
  is empty in a call the model makes, so the plugin branch never matched. It also probed for
  a DIRECTORY, so a project with its own `tools/`, or with half a copy under `.claude/tools/`,
  won the lookup and the call died with exit 127. Measured twice in a real project, four days
  apart. The line now walks candidates, tests for the FILE, and finds the cache through
  `CLAUDE_CONFIG_DIR`.
- **The test suite could not see that.** It checked for the substring `CLAUDE_PLUGIN_ROOT`
  and ran the line in two layouts that both live inside this checkout, so it pinned the defect
  in place instead of catching it. It now executes the line in four layouts, two of them the
  ones that were failing in the field.
- **The kit denied a settings key that exists.** Three places said `autoCompactEnabled` is not
  real and is silently ignored. The binary carries it in the schema and resolves
  `if (DISABLE_COMPACT) return false; if (truthy(DISABLE_AUTO_COMPACT)) return false; return
  autoCompactEnabled ?? true`. The recommendation was right, the reason was invented.
- **Nothing ever checked whether auto-compaction was actually off.** Every file here assumed
  it, the guardrail is wired to the `manual` matcher so an automatic compaction runs straight
  past it, and a plugin cannot ship an `env` block, so a plugin-only install had it wrong by
  default. Measured on the machine this kit was built on: the global settings carried no `env`
  block at all. The session-start hook now says so once, and it reads the VALUE rather than the
  presence, because the harness accepts only `1`, `true`, `yes` and `on`: `DISABLE_AUTO_COMPACT=0`
  and a typo both leave auto-compaction running while reading to a human like the opposite. It
  stays quiet when either of the other two doors (`DISABLE_COMPACT`, `autoCompactEnabled: false`)
  is already closed.
- **The standalone install overwrote without a word.** Five `cp -R` lines, over the most
  generic names in the namespace (`brief`, `checkpoint`, `prove`, `session-ledger`), with
  nothing about collisions, backups or removal anywhere in the docs. There is now a check that
  prints what would be overwritten, a real `jq` merge for `settings.json` that appends to your
  hook arrays instead of replacing them, an uninstall block, and a section on what the kit
  needs permission to write. Running those blocks in a test found two more: `cp -R hooks/.`
  carried the plugin wiring into standalone installs, and the mode glob touched scripts
  belonging to the project.
- **`DISABLE_AUTO_COMPACT` now states its price** where it is recommended. It removes the
  harness's own net for a full window, and the kit's replacement ships off.
- **The ledger warning fired after the restore had already cut.** `ledger-lint.sh` stated its
  own rule as "MAX_CHARS must equal the smallest restore budget", which was written before the
  tolerance band existed. The warning does not fire at MAX_CHARS, it fires at MAX_CHARS plus
  the band, so 6000 and 15 percent left a ledger free to sit at 6899 characters against a 6000
  restore with nothing said. Measured over 217 restores in two dogfooded projects: 11 came back
  INCOMPLETE, and every one of them emitted between 6480 and 6593 bytes, inside that silent
  stretch. The rule is now `MAX_CHARS * (1 + TOLERANCE) <= smallest restore budget`, the
  default moves to 5200 (5980 with the band), and the suite derives both sides from the shipped
  files, the settings snippet included, instead of trusting the comment.
- **A stale partial copy under `.claude/` overrode a current plugin, and nothing could notice.**
  The commands probe `.claude/` first, so an old file there wins over the plugin instead of
  sitting beside it. The one mechanism against going stale is part of the installation, so a
  partial copy without `hooks/` has no checker at all, and the checker in the plugin cache
  verifies the cache against the manifest next to it and is therefore always clean. The
  session-start hook now compares the local copy against the installed plugin, which is the
  question a travelling manifest can never answer. Silent when they match, when the local
  version is adopted, and inside the kit repository itself, where the two differ by design.
- **The integrity report told you to overwrite in one direction.** A digest cannot tell an old
  file from an improved one. Measured in a real project whose installation was AHEAD of the
  kit: following that advice would have deleted the better files. It now says which way is not
  knowable and leaves the call to the reader.
- **A marker from one session waved another one through.** `.claude/.checkpoint-ready` was a
  single shared file, and the guardrail tests freshness, not authorship, so a session that had
  never checkpointed passed the moment any other session set the marker. Measured in a
  repository with four concurrent sessions: two of them reported the same marker timestamp to
  the second, because it was the same file. The marker is now derived from the session id the
  hook already receives, both session-start hooks state the exact path so the checkpoint can
  write it, the block text repeats it, and stale ones are reaped after seven days
  (`SESSION_LEDGER_MARKER_TTL_DAYS`). Without an id nothing can be attributed, so the shared
  marker still counts: a guardrail that locks a session out of its own window would be worse
  than the case it prevents.
  **The shared marker is a fallback, not a competitor**, and that distinction was learned the
  hard way within an hour of the first attempt: treating its presence as "some other session
  checkpointed" refused two sessions that had just run the checkpoint and been told they were
  safe to compact. Every session already in flight when the hooks are updated writes the
  shared path, as does every project with its own adopted checkpoint command. Blocking work
  that was done correctly is worse than the defect being fixed, because that is how a
  guardrail gets switched off. So it is judged by its own marker when one exists, by the
  shared one when none does, and refused only when neither is there. The rule then arrives on
  its own: updated checkpoints write only the per-session path, the empty shared marker is
  reaped with the rest after the TTL, and the fallback finds nothing to fall back to.
- **The size warning told a session to delete another session's reasoning.** It asks for content
  to be REMOVED, silently and without mentioning it, and it had no notion of who a ledger
  belongs to. The obvious fix is worse than the defect, and that is measured too: a version that
  simply skipped the check on a foreign stamp ran 566 times in a real project and skipped 491 of
  them, 86.7 percent, then stopped checking entirely for the last four days of its log, because
  a stamp is written once at seeding and refreshed by nobody. So the finding is still reported
  and only the instruction changes: settle ownership first, take the ledger over by updating the
  `_session:` line, then trim. The session-start hook hands over both the id and the archive
  command. Only the first token of the stamp is compared, because a human-readable suffix
  otherwise declares the rightful owner foreign, which is the same silent failure again.
- **The canary was forgeable.** It is a verdict the re-inject hook issues, and the project
  instruction keys off it: no canary means read the ledger from disk. A restored block is
  exactly the kind of text that gets pasted into a ledger, and once it was there the body
  carried a canary nobody had vouched for, so an INCOMPLETE restore read as a complete one and
  suppressed the fallback in the case that needs it. The body is now stripped of canary lines
  before it is wrapped, and a body that was nothing but canary lines is a no-op.
- **The assertion count check forced the changelog to falsify its own history**, demanding the
  current number in the 1.0.0 entry, which shipped with 66. Released sections are history and
  are no longer swept forward.
- **The citation file was a fourth copy of the version number that nothing checked.** Three
  files were compared against each other, and `CITATION.cff` was not one of them, so it was
  free to keep announcing the previous release from the box GitHub renders in the sidebar and
  every citation manager reads. Found while cutting this release: the version and the release
  date were both a version behind. The check now covers all four, and compares the date in
  `date-released` against the date in the changelog heading.
- Fourteen more assertions, 79 in total, each one seen red against the version that still carried
  the defect before it was kept. Two of the fourteen caught defects in the fix itself: BSD `tr`
  reads `' \t\n'` as three literal characters and deletes every `t` and `n` in the file, and
  BSD `sed` has no `\|` in a basic expression.

## 1.0.0 (2026-08-03)

First public release. Every number below carries the command that produced it, because a
claim without its provenance is a belief.

- **Session ledger**: the carrier that survives a compaction. Written during the session,
  budgeted to 6000 characters, re-injected at the next session start as a suppressed result
  so it costs no screen.
- **`/checkpoint`**: the deliberate pass before `/compact`. It sweeps the session, flushes the
  ledger, syncs the plan file, and reconciles every durable store the project keeps (project
  state, memory, knowledge docs) so nothing durable is left stale.
- **Compaction guardrail** (`PreCompact`): refuses a `/compact` from an unprepared state, and
  equally refuses a fresh marker sitting over an empty ledger.
- **`/brief`**: a briefing for the person rather than the model, in six blocks, taken from the
  transcript, git and the hook log. It writes no file and changes nothing.
- **`/prove`**: the effect probe. It plants a token in the ledger sections a bad budget would
  evict first and grades, from the transcript, whether the reasoning came back without a file
  being opened.
- **Phrase trigger** (`UserPromptSubmit`): "compact vorbereiten", "prepare for compaction" and
  the like start the checkpoint. It lives in a hook rather than in a skill description on
  purpose, because descriptions are the one piece of startup content a compaction does not
  restore, and that is exactly when the phrase gets said.
- **Integrity check** plus a `.kit-manifest` that travels with an installation, so a copy that
  has fallen behind says so instead of looking healthy. It found both defects that actually
  happened here: a hook file missing entirely, and a set of files a generation old.
- **`sync.sh`**, which derives what to copy from the filesystem rather than from a typed list.
  The typed list was itself a defect: a newly added hook shipped, never reached the
  installation, and `--check` still reported "identical".
- **66 assertions** in `tests/run.sh`, green on macOS with bash 3.2 and on Ubuntu 24.04 with
  bash 5.2 and Python 3.12. Every one of them was seen red against the version that still had
  the defect. One is aimed at the suite itself: a checker that dies must go red, not silently
  green.

### Honest limits at this version

- Effect is evidenced, not proven: one green probe run on a short session, plus the runs
  behind the numbers in the README. Run `/prove` in your own project rather than trusting
  someone else's transcript.
- `.kit-manifest` answers "are my files the ones that shipped", never "is there a newer
  version". An installation is offline and has no delivery beside it to compare against.
- No Windows outside WSL, and `python3` is required for the silent, budgeted path. Without it
  the kit degrades out loud (`INCOMPLETE`) instead of pretending.
