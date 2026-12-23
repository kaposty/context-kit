---
description: Briefing on what happened since you last looked, so you stay in the loop over autonomous work
argument-hint: "[24h | 90m | 3d | a date]"
---

Run the brief skill now. Report, and close by putting what is blocked on the user to the
user. Write no file, commit nothing, fix nothing else.

1. **Facts.** Run exactly this, it resolves the install itself instead of making you guess:
   ```bash
   for d in .claude/tools tools "$(ls -dt "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/plugins/cache/*/context-kit/*/tools 2>/dev/null | head -1)"; do [ -f "$d/brief-digest.sh" ] && { bash "$d/brief-digest.sh" $ARGUMENTS; break; }; done
   ```
   With no argument the window is everything since the last
   run of this command, taken from the transcript. Repeat any `CUT FOR SPACE` or `INCOMPLETE`
   note in the briefing instead of hiding it.
2. **Reasons.** Read the session ledger FILE from disk before the report, always, even when a
   restored block is in context: the block is older than the file. `CARRIERS` in the digest
   names its path. Then the project state file its `PLAN` section names, if there is one. Use them to explain the facts, do not copy them.
3. **Write six blocks in this order**, leaving out every block that has nothing in it:
   🟢 Progress, 🟡 In progress, 🔴 Blocked, 💡 Learned, ⚠️ Open problems, ➡️ Next.
   These exact words, translated but not replaced by synonyms: a heading that moves between
   runs cannot be scanned by habit.
   `➡️ Next` always appears. It is the guide to the next stretch of work, in the cheapest
   useful order, each step with a rough effort in the coarsest honest unit, minutes, an hour,
   a day. One step is one piece of work, not one command: a chain that runs in only one order
   is a single line, named by its end state and carrying where the work stands and which file
   holds the parts. A step that names only a plan is an identifier standing in for the change
   and says nothing. There is no fixed number of steps, and whatever does not fit is counted
   and located in one line under the list, never dropped.
   `🔴 Blocked` covers everything waiting on the user or on the outside world, and every line
   says which of the two, because only one of them is the reader's to act on now.
4. **Tag every line** `[measured]` or `[read]`, so evidence and impression never share a voice.
5. **Never let an identifier stand in for the change.** `#3021 merged` says only that a
   number moved; write what it does and put the identifier in parentheses if it is needed at
   all. Same for tickets, decision records, commits and branches.

6. **Close by putting what is blocked on the user to the user.** After the six blocks, never
   before: the report then stands complete even if the dialog is dismissed. Only items where
   the user is the blocker, a release, an access, a decision that is theirs. Something waiting
   on the outside world is a fact for the report, not a question. One `AskUserQuestion` call,
   at most four items, the recommendation as the first option with its reason in that option's
   description. Whatever does not fit is named in the report as not asked, so the cut is
   visible instead of looking like a short list. Nothing blocked on them, no call.

Open with one line naming the window and its real span, and put anything that limits how far
the report can be trusted into that same line: a cut, an `INCOMPLETE`, a window the digest
widened or you set by hand. Never as a footnote at the end.

Every number carries what it is measured against, or it only looks like evidence: not
`0 of 16 chunks over 507 tokens` but `no chunk over the 512 limit, the largest is 507`.

Bullets, bold the load bearing word, plain language, around 25 lines. Write it in the
language the user writes in.
