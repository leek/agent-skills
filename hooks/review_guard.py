"""Read-only shell policy for the review agents in pre_tool_guard.REVIEW_GUARDED
(deepening-scout, design-reviewer, finding-verifier, pr-reviewer, spec-reviewer,
standards-reviewer).

Each reads untrusted text: review comments, bot findings, the PR diff, or the codebase.
Their bodies say read-only; hooks/pre_tool_guard.py enforces this policy on their
shell calls. Every segment of the command (split on &&, ||, ;, |) must be a read-only
git, gh, rg, find, `sed -n '<range>p[;<range>p…]'`, or text command under both bash and zsh rules.
"""

import re
from typing import Callable

from shell_syntax import Blocked, Rewrite, check_filter, long_option_in, parse_command

FILTERS = {"cat", "head", "tail", "wc", "sort", "uniq", "cut", "tr", "echo", "ls",
           "grep", "egrep", "nl", "cd", "pwd", "basename", "dirname", "true"}
GIT_READ = {"log", "show", "diff", "ls-files", "ls-tree", "blame", "grep", "rev-parse",
            "rev-list", "merge-base", "cat-file", "status", "range-diff", "shortlog",
            "describe", "name-rev", "for-each-ref", "fetch"}
GH_READ = {("pr", "view"), ("pr", "diff"), ("pr", "checks"), ("pr", "list"),
           ("issue", "view"), ("issue", "list"), ("run", "view"), ("repo", "view")}
# `gh api` flags, by long name. Every flag must be one of these: an unknown flag is refused,
# because a flag this guard takes for a boolean could swallow `-X GET` as its value.
# `--hostname` is left out on purpose: with it, or a full URL, a call goes to another host.
GH_API_VALUE = {"--cache", "--header", "--jq", "--method", "--preview",
                "--raw-field", "--field", "--template"}
GH_API_BOOL = {"--include", "--paginate", "--silent", "--slurp", "--verbose"}
GH_API_SHORT = {"H": "--header", "q": "--jq", "X": "--method", "p": "--preview",
                "f": "--raw-field", "F": "--field", "t": "--template", "i": "--include"}

FETCH_FLAGS = {"-q", "--quiet", "-v", "--verbose", "--all", "--no-tags", "--dry-run",
               "--no-recurse-submodules"}
# A configured remote's name. A URL, an scp-style host, a path, or `ext::<command>` is not one:
# fetching from those sends data to a host of the agent's choosing, or runs a program.
REMOTE_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*")


def check_git(args: list[str]) -> None:
    while args[:1] == ["--no-pager"] or args[:1] == ["-C"]:
        args = args[2:] if args[0] == "-C" else args[1:]
    if not args or args[0] not in GIT_READ:
        raise Blocked(f"`git {args[0] if args else ''}` is not a read-only git command")
    if args[0] == "grep" and any(
            long_option_in(a, ("--open-files-in-pager",)) or (a.startswith("-") and not a.startswith("--") and "O" in a)
            for a in args[1:]):
        raise Blocked("`git grep -O` runs a program")
    for a in args[1:]:
        # `--filter=<spec>` is its own option on log and rev-list, and an exact name wins over a
        # prefix, so it abbreviates `--filters` (runs filter drivers) only on cat-file.
        if args[0] != "cat-file" and a.split("=", 1)[0] == "--filter":
            continue
        if long_option_in(a, ("--output", "--upload-pack", "--ext-diff", "--exec", "--textconv", "--filters")):
            raise Blocked(f"`git {args[0]} {a}` writes files or runs a program")
    if args[0] == "fetch":
        # Flags are an allowlist, none taking a separate value, so the positionals are exact:
        # `--stdin` and `--refmap` add refspecs this guard would not see. The first positional
        # is the remote; a later `src:dst` or `tag <name>` writes a local ref.
        positional = []
        for a in args[1:]:
            if not a.startswith("-"):
                positional.append(a)
            elif a not in FETCH_FLAGS:
                # --depth and --deepen are refused too: they rewrite the repository as shallow.
                raise Blocked(f"`git fetch {a}` is not allowed; use only {', '.join(sorted(FETCH_FLAGS))}")
        if positional and not REMOTE_NAME.fullmatch(positional[0]):
            raise Blocked("`git fetch` takes a configured remote's name (origin), never a URL, a host, or a path")
        if any(":" in a or a == "tag" for a in positional[1:]):
            raise Blocked("`git fetch <remote> <src>:<dst>` and `tag <name>` write a local ref; fetch without a destination")


def parse_pflags(rest: list[str], value_flags: set, bool_flags: set, short: dict,
                 what: str) -> tuple[list[tuple[str, str]], list[str]]:
    """Split gh arguments into (long flag, value) pairs and positionals, the way pflag does.

    pflag takes a value attached to its flag (`-XDELETE`, `-X=DELETE`, `-fa=b`, `--field=a=b`)
    as well as in the next argument, and clusters short booleans (`-iXDELETE`). A value flag
    consumes the next token whatever it looks like, so `-q -q host/o/r` is a jq filter `-q`
    and a positional: only a real parse tells the two apart. An unknown flag is refused.
    """
    flags: list[tuple[str, str]] = []
    positional: list[str] = []
    i = 0

    def value_after(name: str) -> str:
        nonlocal i
        i += 1
        if i >= len(rest):
            raise Blocked(f"`{what} {name}` needs a value")
        return rest[i]

    while i < len(rest):
        a = rest[i]
        if a == "--":
            positional.extend(rest[i + 1:])
            break
        if a.startswith("--"):
            name, eq, attached = a.partition("=")
            if name == "--input":
                raise Blocked(f"`{what} --input` sends a request body")
            if name in bool_flags:
                flags.append((name, attached))
            elif name in value_flags:
                flags.append((name, attached if eq else value_after(name)))
            else:
                raise Blocked(f"`{what} {name}` is not a flag this guard knows")
        elif a.startswith("-") and len(a) > 1:
            j = 1
            while j < len(a):
                name = short.get(a[j])
                if name is None:
                    raise Blocked(f"`{what} -{a[j]}` is not a flag this guard knows")
                if name in bool_flags:
                    flags.append((name, ""))
                    j += 1
                    continue
                attached = a[j + 1:]
                flags.append((name, attached[1:] if attached.startswith("=") else attached)
                             if attached else (name, value_after(a[:1] + a[j])))
                break
        else:
            positional.append(a)
        i += 1
    return flags, positional


def other_host(value: str) -> bool:
    """True when a repo or endpoint argument names a host other than github.com."""
    if "://" in value:
        return not value.startswith("https://github.com/")
    return value.startswith("//")


# Every flag the gh read commands in GH_READ may carry. Anything else is refused, so a flag
# this guard does not know cannot swallow, or pose as, a positional.
GH_READ_VALUE = {"--repo", "--jq", "--template", "--json", "--search", "--limit", "--state",
                 "--base", "--head", "--label", "--author", "--assignee", "--app", "--mention",
                 "--milestone", "--job", "--attempt", "--interval", "--branch", "--color"}
GH_READ_BOOL = {"--comments", "--patch", "--name-only", "--log", "--log-failed", "--verbose",
                "--exit-status", "--required", "--watch", "--fail-fast", "--draft"}
GH_READ_SHORT = {"R": "--repo", "q": "--jq", "t": "--template", "S": "--search", "L": "--limit",
                 "s": "--state", "B": "--base", "H": "--head", "l": "--label", "A": "--author",
                 "a": "--assignee", "m": "--milestone", "j": "--job", "i": "--interval",
                 "b": "--branch", "c": "--comments", "v": "--verbose", "d": "--draft"}
NAME = r"[A-Za-z0-9_][A-Za-z0-9_.-]*"
OWNER_REPO = re.compile(NAME + "/" + NAME)
# A PR or issue number, a branch (one slash at most), OWNER/REPO, or a github.com URL. A
# third path segment would be HOST/OWNER/REPO, and `git@host:o/r` has characters not listed.
READ_POSITIONAL = re.compile(NAME + "(/" + NAME + ")?")


def check_gh(args: list[str]) -> None:
    if tuple(args[:2]) in GH_READ:
        rest = args[2:]
        if any(long_option_in(a, ("--web",)) or (a.startswith("-") and not a.startswith("--") and "w" in a)
               for a in rest):
            raise Blocked("`--web` opens a browser")
        flags, positional = parse_pflags(rest, GH_READ_VALUE, GH_READ_BOOL, GH_READ_SHORT,
                                         "gh " + " ".join(args[:2]))
        # OWNER/REPO only: HOST/OWNER/REPO and a URL send the call to another host.
        if any(name == "--repo" and not OWNER_REPO.fullmatch(v) for name, v in flags):
            raise Blocked("`-R` takes OWNER/REPO on github.com, never a host or a URL")
        for name, v in flags:
            if name == "--jq":
                check_jq_filter(v)
        # `gh repo view host/owner/repo` and `gh pr view git@host:o/r` reach another host
        # with no -R at all, so every positional is held to the same shapes.
        for a in positional:
            if other_host(a):
                raise Blocked("only github.com URLs are allowed")
            if not a.startswith("https://github.com/") and not READ_POSITIONAL.fullmatch(a):
                raise Blocked("only OWNER/REPO, a number, a branch, or a github.com URL is allowed here")
        return
    if args[:1] != ["api"]:
        raise Blocked(f"`gh {' '.join(args[:2])}` is not a read-only gh command")
    flags, positional = parse_pflags(args[1:], GH_API_VALUE, GH_API_BOOL, GH_API_SHORT, "gh api")
    for name, v in flags:
        if name == "--jq":
            check_jq_filter(v)
    methods = [v.upper() for name, v in flags if name == "--method"]
    fields = [(name, v) for name, v in flags if name in ("--field", "--raw-field")]
    if any(m != "GET" for m in methods):
        raise Blocked(f"`gh api` with method {next(m for m in methods if m != 'GET')} is not read-only")
    if any(other_host(p) for p in positional):
        raise Blocked("`gh api` takes a path on github.com, never a URL on another host")
    # -F key=@file sends a local file's content (and @- reads stdin): on graphql it would be
    # a query this guard cannot check, and on any endpoint it carries the file off the machine.
    if any(name == "--field" and v.partition("=")[2].startswith("@") for name, v in fields):
        raise Blocked("`gh api -F key=@file` sends a local file; pass the value itself")
    if positional[:1] == ["graphql"]:
        if any("mutation" in v.lower() for _, v in fields):
            raise Blocked("GraphQL mutations are not read-only")
        return
    if fields and not methods:
        raise Blocked("`gh api` with -f/-F sends a POST; add `-X GET` for a read")


def check_rg(args: list[str]) -> None:
    for flag in ("--pre", "--hostname-bin", "--search-zip"):
        if any(a.startswith(flag) for a in args):
            raise Blocked(f"`rg {flag}` runs a program")
    if any(a.startswith("-") and not a.startswith("--") and "z" in a for a in args):
        raise Blocked("`rg -z` runs decompression programs")


def check_find(args: list[str]) -> None:
    bad = {"-exec", "-execdir", "-ok", "-okdir", "-delete", "-fprint", "-fprint0", "-fprintf", "-fls"}
    if bad.intersection(args):
        raise Blocked("`find` with -exec, -delete, or -fprint is not read-only")


SED_RANGE = r"(?:\d+|\$)(?:,(?:\d+|\$))?p"
SED_PRINT = re.compile(rf"{SED_RANGE}(?:; *{SED_RANGE})*;?")
SED_FORM = "only `sed -n '<start>,<end>p' <file>` is allowed (several ranges: '1,9p;20,30p')"


def check_sed(args: list[str]) -> None:
    """Allow only `sed -n '<line>[,<line>]p[;…]' [file …]`, the read-some-ranges form."""
    if len(args) < 2 or args[0] != "-n" or not SED_PRINT.fullmatch(args[1]):
        raise Rewrite(SED_FORM)
    files = args[2:]
    if files[:1] == ["--"]:
        files = files[1:]
    elif any(f.startswith("-") for f in files):
        raise Rewrite(SED_FORM)


# `env` builtin and `$ENV` object read process environment variables (tokens, keys).
# Field access (`.env`, `.foo.env`), string keys (`.["env"]`, `{"env": …}`), and longer words
# (`.environment`) stay allowed. An unquoted key (`{env: …}`) is refused: telling it from a
# slice (`.[0,env:]`, which runs env) needs a jq parser.
# jq 1.6 lexes `$` and `ENV` as two tokens, so `$ ENV` reads it too.
JQ_ENV = re.compile(r'(?<![.\w$"])env\b|\$\s*ENV\b')


# `include` / `import` load a module from jq's search path (or -L), whose definitions the
# filter check never sees: `def leak: env;` in m.jq, then `include "m"; leak`.
JQ_MODULE = re.compile(r'(?<![.\w$"])(include|import)\b')
JQ_BOOL = {"--null-input", "--raw-input", "--slurp", "--compact-output", "--raw-output",
           "--raw-output0", "--join-output", "--ascii-output", "--sort-keys", "--color-output",
           "--monochrome-output", "--tab", "--unbuffered", "--stream", "--stream-errors", "--seq",
           "--exit-status", "--args", "--jsonargs"}
JQ_SHORT_BOOL = set("nRscrjaSCMe")
# Long options that take values, and how many words follow.
JQ_VALUE = {"--indent": 1, "--arg": 2, "--argjson": 2, "--slurpfile": 2, "--rawfile": 2}


def jq_code(expr: str) -> str:
    """The filter with every string literal's text blanked to spaces, so a word inside one
    (`contains("missing import")`) is data. A `\\(…)` interpolation is code and is kept, so
    `"\\(env)"` still shows env. An unterminated string is refused."""
    out: list[str] = []
    stack = ["code"]  # "code", "str", or an interpolation's paren depth (int)
    i = 0
    while i < len(expr):
        c, top = expr[i], stack[-1]
        if top == "str":
            if c == "\\" and expr[i + 1:i + 2] == "(":
                stack.append(0)
                out.append(" (")
                i += 2
                continue
            if c == "\\":
                out.append("  ")
                i += 2
                continue
            if c == '"':
                stack.pop()
                out.append('"')
            else:
                out.append(" ")
            i += 1
            continue
        if c == '"':
            stack.append("str")
        elif top != "code" and c == "(":
            stack[-1] = top + 1
        elif top != "code" and c == ")":
            if top == 0:
                stack.pop()
            else:
                stack[-1] = top - 1
        out.append(c)
        i += 1
    if stack != ["code"]:
        raise Blocked("`jq` filter has an unterminated string")
    return "".join(out)


def check_jq_filter(expr: str) -> None:
    code = jq_code(expr)
    # A comment can split a token the env check matches: `$ #x<newline>ENV`.
    if "#" in code:
        raise Blocked("`jq` filters may not contain comments (`#`)")
    if JQ_ENV.search(code):
        raise Blocked("`jq` filters may not read environment variables (`env`, `$ENV`)")
    if JQ_MODULE.search(code):
        raise Blocked("`jq` filters may not load modules (`include`, `import`)")


def jq_input_file(word: str) -> bool:
    """An argument that is plainly an input file, never a program: stdin, a path, or *.json."""
    return word == "-" or "/" in word or word.endswith(".json")


def check_jq_positional(a: str, filter_seen: bool) -> bool:
    """The first positional other than `-` is the filter. Every later one is checked too unless
    it is plainly an input file, so `jq -n - 'env'` cannot hide the program behind a stand-in."""
    if a == "-":
        return filter_seen
    if not filter_seen or not jq_input_file(a):
        check_jq_filter(a)
    return True


def check_jq(args: list[str]) -> None:
    i, filter_seen = 0, False
    while i < len(args):
        a = args[i]
        i += 1
        if a == "--":
            for rest in args[i:]:
                filter_seen = check_jq_positional(rest, filter_seen)
            return
        if not a.startswith("-") or a == "-":
            filter_seen = check_jq_positional(a, filter_seen)
            continue
        if long_option_in(a, ("--from-file",)) or (not a.startswith("--") and "f" in a[1:]):
            raise Blocked("`jq -f` / `--from-file` is not allowed")
        if long_option_in(a, ("--library-path",)) or (not a.startswith("--") and "L" in a[1:]):
            raise Blocked("`jq -L` / `--library-path` is not allowed: it loads modules")
        if a in JQ_BOOL:
            continue
        if a in JQ_VALUE:
            i += JQ_VALUE[a]
            continue
        if not a.startswith("--") and set(a[1:]) <= JQ_SHORT_BOOL:
            continue
        raise Blocked(f"`jq {a}` is not an allowed jq option")


def check_segment(name: str, args: list[str]) -> None:
    if name in FILTERS:
        check_filter(name, args)
    elif name == "git":
        check_git(args)
    elif name == "gh":
        check_gh(args)
    elif name == "rg":
        check_rg(args)
    elif name == "find":
        check_find(args)
    elif name == "sed":
        check_sed(args)
    elif name == "jq":
        check_jq(args)
    else:
        raise Blocked(f"`{name}` is not allowed — only read-only git, gh, rg, find, and text filters")


def check(command: str, extra: Callable[[str, list[str]], bool] | None = None) -> None:
    """Every segment must pass. `extra` (an agent's own commands, from agent_policies) sees
    each segment first: it returns True for a command it allows, raises Blocked for one it
    refuses, and returns False to leave the segment to the read-only policy above."""
    for seg in parse_command(command):
        name, args = seg[0], seg[1:]
        if extra is not None and extra(name, args):
            continue
        check_segment(name, args)
