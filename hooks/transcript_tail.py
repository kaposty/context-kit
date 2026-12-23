"""transcript_tail.py: the last turns of a transcript, read from the end of the file.

Imported by ask-guard.sh and write-gate-probe.sh. Both need the last one or two turns and used
to read and parse the whole session for them, at the end of every turn. Measured on a session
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
