#!/usr/bin/env python3
"""Does this tool call write to a ledger, or can its text not rule that out?

Called by foreign-ledger-guard.sh with the hook input on stdin and the paths of the ledgers as
arguments, from the project directory. Exit 0: let it through. Exit 10: refuse, and the ledger it
is about is on stdout. Any other exit is a failure, and the caller falls back to the file name.
"""
import fnmatch, json, os, re, shlex, sys

data = json.load(sys.stdin)
given = data.get("tool_input") or {}
cwd = data.get("cwd") or os.getcwd()

# Commands that only read, whatever their arguments are. sed is judged on its own below.
READERS = {"cat", "head", "tail", "grep", "wc", "ls", "stat", "shasum", "diff", "cd", "echo", "pwd"}


def refuse():
    print(shown)
    raise SystemExit(10)


def parts(path):
    return [p for p in path.lower().split("/") if p]


def matches(pattern, path):
    """Component by component, as a shell does it, and without case, as macOS does it."""
    a, b = parts(pattern), parts(path)
    if any("**" in p for p in a):
        return fnmatch.fnmatchcase("/".join(b), "/".join(a))
    return len(a) == len(b) and all(
        fnmatch.fnmatchcase(y, x) and (not y.startswith(".") or x[0] in ".[") for x, y in zip(a, b))


def named(word, bases):
    """The ledger, or the directory it lies in as a whole."""
    word = re.sub(r"\{[^{}]*\}", "*", word.strip("\"'`,:;[]")) if "{" in word else word.strip("\"'`,:;")
    if not word:
        return False
    if NAME.lower() in word.lower():
        return True
    # `find . -name "session-ledger*"` names it without its directory. A pattern as wide as *.md
    # names nothing, so it takes a piece of five letters that is really in the name.
    if "/" not in word and max(map(len, re.split(r"[*?\[\]]+", word))) >= 5 and matches(word, NAME):
        return True
    word = os.path.expanduser(word)
    # A path that starts in a variable: only its end is visible.
    if word.startswith("$"):
        tail = parts(os.path.normpath(word))[1:]
        return bool(tail) and any(matches("/".join(tail), "/".join(parts(p)[-len(tail):])) for p in (LEDGER, FOLDER))
    return any(matches(os.path.normpath(os.path.join(b, word)), p) for b in bases for p in (LEDGER, FOLDER))


def sed_only_prints(args):
    script, quiet, take = None, False, False
    for arg in args:
        if take:
            script, take = arg, False
        elif arg in ("-n", "-nE", "-En", "-ne", "-E", "-r", "-e"):
            quiet = quiet or "n" in arg
            take = arg.endswith("e")
        elif arg.startswith("-"):
            return False
        elif script is None:
            script = arg
    return quiet and script is not None and re.match(
        r"^\s*(\d+|\$|/[^/\n]*/)(\s*,\s*(\d+|\$|\+\d+|/[^/\n]*/))?\s*p\s*$", script) is not None


def only_reads(command, bases):
    # Whatever can hide a second command from this parser is not a reading command.
    if re.search(r"`|\$\(|\$'|[<>]\(|<<", command):
        return False
    lex = shlex.shlex(command.replace("\\\n", ""), posix=True, punctuation_chars=";|&()<>\n")
    lex.whitespace, lex.whitespace_split, lex.commenters = " \t\r", True, ""
    try:
        tokens = list(lex)
    except ValueError:
        return False
    simple, current, i = [], [], 0
    while i < len(tokens):
        token = tokens[i]
        if token and not set(token) - set(";|&\n"):
            simple.append(current)
            current = []
        elif token in (">", ">>", ">|", "&>", "&>>", ">&", "<"):
            i += 1
            target = tokens[i] if i < len(tokens) else ""
            if token != "<" and target != "/dev/null" and not (token == ">&" and target.isdigit()):
                if not target or re.search(r"[$*?\[{]", target) or named(target, bases):
                    return False
        elif token and not set(token) - set(";|&()<>\n"):
            return False
        else:
            current.append(token)
        i += 1
    for words in simple + [current]:
        if words and words[0] == "sed":
            if not sed_only_prints(words[1:]):
                return False
        elif words and words[0] not in READERS:
            return False
    return True


for shown in sys.argv[1:]:
    LEDGER = os.path.abspath(shown)
    FOLDER, NAME = os.path.split(LEDGER)
    if data.get("tool_name") != "Bash":
        path = given.get("file_path") or ""
        path = os.path.join(cwd, os.path.expanduser(path))
        if os.path.exists(path) and os.path.samefile(path, LEDGER):
            refuse()
        continue

    command = given.get("command") or ""
    # As the shell sees it once quotes and backslashes are gone, cut into words. `cd` into the
    # directory names nothing yet, it only moves the place the other words are read from.
    plain = re.sub(r"[\"'\\]", "", command.replace("\\\n", ""))
    bases = {cwd}
    for target in re.findall(r"(?:^|[\s;&|(])(?:cd|pushd)\s+([^\s;&|()<>]+)", plain):
        target = os.path.normpath(os.path.join(cwd, os.path.expanduser(target)))
        bases.add(FOLDER if matches(target, FOLDER) or parts(target)[-1:] == parts(FOLDER)[-1:] else target)
    rest = re.sub(r"(^|[\s;&|(])(cd|pushd)\s+[^\s;&|()<>]+", r"\1", plain)
    if any(named(word, bases) for word in re.split(r"[\s;|&()<>=]+", rest)) and not only_reads(command, bases):
        refuse()
