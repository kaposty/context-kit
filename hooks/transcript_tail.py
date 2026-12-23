"""transcript_tail.py: the last turns of a transcript, read from the end of the file.

Imported by ask-guard.sh and write-gate-probe.sh, and through _hook_env.sh by ledger-lint.sh and
precompact-guard.sh. The first two need the last one or two turns and used to read and parse the
whole session for them, at the end of every turn. Measured on a session
of 387 MB: up to 4.4 seconds and 1.4 GB per hook, with 13891 Stop hooks cancelled.
"""
import json

BLOCK = 1 << 20
# A turn longer than this is not examined, and the hook says so in its log. Reading on would be
# the defect again, and calling the turn clean would be a verdict nobody measured.
LIMIT = 64 << 20


class NotExamined(Exception):
    pass


def _lines(path, limit):
    """Yield the lines of the file, last one first. Raises once `limit` bytes were not enough."""
    with open(path, "rb") as handle:
        pos = handle.seek(0, 2)
        floor = max(0, pos - limit)
        tail = []                       # pieces of a line whose beginning is further up
        while pos > floor:
            step = min(BLOCK, pos - floor)
            pos -= step
            handle.seek(pos)
            head, newline, rest = handle.read(step).partition(b"\n")
            if not newline:
                tail.append(head)
                continue
            tail.append(rest)
            yield from reversed(b"".join(reversed(tail)).split(b"\n"))
            tail = [head]
        if floor:
            raise NotExamined("the turn is longer than the %d MB read from the end" % (limit >> 20))
        yield b"".join(reversed(tail))


def last_turns(path, is_prompt, count, limit=LIMIT):
    """Records from the `count`-th last user prompt to the end, in file order. All of them if
    the file holds fewer prompts than that."""
    records = []
    for raw in _lines(path, limit):
        raw = raw.strip()
        if not raw:
            continue
        try:
            rec = json.loads(raw.decode("utf-8", "replace"))
        except ValueError:
            continue
        if not isinstance(rec, dict):
            continue
        records.append(rec)
        if is_prompt(rec):
            count -= 1
            if not count:
                break
    records.reverse()
    return records


FULL = ("prompt is too long", "context limit reached", "exceed context limit")


def context_tokens(path, limit=LIMIT):
    """How full the window was on the last model turn, 0 if the transcript does not say.

    The last usage block on an assistant line. A block of zeros is an API error, not an empty
    window. Parsed and not grepped, because the keys repeat inside iterations[]. One error does
    end the reading: at a full window no checkpoint can run any more, and whoever holds a
    compaction back on a level has to let go. Three texts, all read in the binary of 2.1.354."""
    newest = last_turns(path, lambda rec: rec.get("type") == "assistant", 1, limit)
    if newest and newest[0].get("isApiErrorMessage"):
        said = str(newest[0].get("message")).lower()
        if any(text in said for text in FULL):
            return 0
    def filled(rec):
        message = rec.get("message")
        use = message.get("usage") if isinstance(message, dict) else None
        if rec.get("type") != "assistant" or not isinstance(use, dict):
            return 0
        return sum(v for k in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens")
                   for v in (use.get(k),) if isinstance(v, int))
    records = last_turns(path, filled, 1, limit)
    return filled(records[0]) if records else 0
