<!-- Append these two blocks to the CLAUDE.md your project already has. Never replace that
     file: it carries your own rules, and this adds to them.
       cat path/to/context-kit/CLAUDE.example.md >> CLAUDE.md   -->

# Compact instructions

Keep the reasoning, drop the bookkeeping: decisions and what they beat, facts with the
command that proved them, abandoned paths and why, and the single next action. Leave out
re-derivable state (branch, open reviews, build status) and raw tool output.

## After a compaction

If you do not see a `Canary CTX-LEDGER-RESTORED` line in context, read
`.claude/session-ledger.md` before continuing.

Before answering "I have no record of that": the ledger carries this task only. Anything
older lives in the project state file named in the ledger's `PLAN` section. Read it instead
of declining.

## When only you can answer it

Some questions cannot be settled from the code, from the repository or from a sensible
default: a release, an access, a trade off that is the user's to make. When one of those
stays open and `AskUserQuestion` is available, that tool is the channel, with a recommended
option first and the reason for it in that option's description.

Not: "whether the tag goes out today is your call."
Instead: the same question as an `AskUserQuestion` call, recommendation first.

This is about the channel, not about how often to stop. Anything that can be decided from
the work itself is still decided without asking.
