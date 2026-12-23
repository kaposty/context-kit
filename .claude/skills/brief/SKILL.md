---
name: brief
description: >
  Short briefing for a person who comes back to autonomous work: what waits on them, what comes
  next, what is wrong. TRIGGERS: "/brief", "brief me", "what happened", "where do we stand",
  "catch me up", "was ist passiert", "wo stehen wir", and the same intent in any other language.
---

# Brief

For a person, on screen, once. It writes no file and changes nothing.

1. **Look.** Read the session ledger FILE from disk, even when a restored block is in context,
   and of the plan the part `NEXT` points to. Hold both against git and against what is still
   running. Only with an argument (`24h`, `3d`, a date), or when asked what happened, run the
   digest as well, the argument after the script name, and pass on what it says it had to cut:
   ```bash
   for d in .claude/tools tools "$(ls -dt "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/plugins/cache/*/context-kit/*/tools 2>/dev/null | head -1)"; do [ -f "$d/brief-digest.sh" ] && { bash "$d/brief-digest.sh"; break; }; done
   ```
2. **Judge, do not relay.** A failure that was fixed is not a problem, and a step that was
   overtaken is not next. Which step makes another one cheaper or unnecessary? What can go wrong
   with the first one?
3. **Write at most 1200 characters**, in the user's language, three blocks in this order. A block
   with nothing in it does not appear.
   - **From you**: what only the user can settle, each with your recommendation and its reason.
   - **Next**: at most five steps, the one that saves the others work first, each with a rough
     effort and startable from its own line.
   - **Problems**: what is broken, unsaved or unproven right now.

   Say what changed, and never let an identifier stand in for the change. What does not fit is
   counted and located in one line. Progress and lessons only when asked.
4. **Ask.** What stands under From you goes into one `AskUserQuestion` call, at most four, the
   recommendation as the first option with its reason, and then it does not stand in the text as
   well. Where that tool does not exist, it stays in the text. Nothing waits on them, no call.
