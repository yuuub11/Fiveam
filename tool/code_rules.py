"""Turns code rules into checks: the rules for all projects (BUILT_IN and no comments), plus the rules of each project.

  code_rules.py hook         after an edit by Claude (hook JSON on stdin)
  code_rules.py pre-commit   lines added by the staged change, for every agent
  code_rules.py check        the whole project against its baseline, for CI
  code_rules.py baseline     save the old violations; a total can only go down

Project rules live in code_rules.json in the root of the project:
  {"skip": ["glob"], "off": ["id of a rule for all projects"],
   "rules": [{"id": "", "files": ["glob"], "skip": ["glob"], "pattern": "regex", "message": "how to fix"}]}
Old violations live in code_rules_baseline.json.
In a repository of other people: git config coderules.off true
"""
import collections
import fnmatch
import io
import json
import os
import re
import subprocess
import sys
import tempfile
import tokenize

CONFIG = "code_rules.json"
BASELINE = "code_rules_baseline.json"
COMMENTS = "no-comments"
COMMENTS_MESSAGE = ("Delete the comment. Put the reason into a clear name, a test or the commit message. "
                    "If it excuses a workaround, fix the root cause.")

C_LIKE = {".js", ".jsx", ".ts", ".tsx", ".mjs", ".cjs", ".dart", ".kt", ".kts", ".java", ".swift", ".c", ".h",
          ".cc", ".cpp", ".hpp", ".ino", ".cs", ".go", ".rs", ".gradle", ".css", ".scss"}
SCRIPT = {".js", ".jsx", ".ts", ".tsx", ".mjs", ".cjs"}
TEMPLATE = {".dart", ".kt", ".kts"} | SCRIPT
NESTED = {".dart", ".kt", ".kts", ".swift", ".rs"}
TRIPLE = {".dart", ".kt", ".kts", ".swift", ".java"}
LINE_MARK = {".sh": "#", ".bash": "#", ".ps1": "#", ".psm1": "#", ".sql": "--"}
BUILT_IN = [
    {"id": "silent-error", "files": ["*.dart", "*.kt", "*.java", "*.js", "*.jsx", "*.ts", "*.tsx", "*.mjs", "*.cjs", "*.cs"],
     "pattern": r"\bcatch\s*(\([^()]*\)\s*)?\{\s*\}|\}\s*on\s+\w+\s*\{\s*\}|\.catch(Error)?\(\s*\([^()]*\)\s*(=>\s*)?\{\s*\}\s*\)",
     "message": "An error disappears here. Handle it or write it to the project's log."},
    {"id": "silent-error", "files": ["*.py"], "pattern": r"^[ \t]*except\b[^\n]*:\s*(pass|\.\.\.)[ \t]*$",
     "message": "An error disappears here. Handle it or log it."},
    {"id": "zero-timer", "files": ["*.js", "*.jsx", "*.ts", "*.tsx", "*.mjs", "*.dart"],
     "pattern": r"\bsetTimeout\([^;]{0,300}?,\s*0\s*\)|\bsetTimeout\(\s*\w+\s*\)|\b(Future(<\w+>)?\.delayed|Timer)\(\s*(const\s+)?Duration(\.zero|\(\s*\))",
     "message": "A zero timer hides an ordering problem. Find what must finish first and wait for that."},
    {"id": "switched-off-test", "files": ["*.js", "*.jsx", "*.ts", "*.tsx", "*.mjs", "*.py", "*_test.dart"],
     "pattern": r"\b(it|test|describe)\.(only|skip)\(|\bx(it|describe)\(|@(pytest\.mark|unittest)\.skip\b(?!If|if)|\bskip:\s*true\b",
     "message": "Fix the test or delete it with its feature. Do not switch it off."},
]

KNOWN = C_LIKE | {".py"} | set(LINE_MARK)

SKIP_FOLDERS = {"build", "dist", "out", "node_modules", "vendor", "third_party", "generated", "Pods", "venv",
                "site-packages", "__pycache__", "ephemeral"}
SKIP_NAMES = re.compile(r"\.(g|freezed|gr|mocks|pb)\.dart$|\.min\.(js|css)$|\.d\.ts$|^generated_|GeneratedPluginRegistrant")
GENERATED = re.compile(r"GENERATED CODE|DO NOT (EDIT|MODIFY)|@generated|auto-?generated", re.I)
ALLOWED = re.compile(
    r"^\W*(ignore(_for_file)?:|@dart\s*=|dart format|coverage:|eslint|@ts-|prettier-|biome-|stylelint-|webpack\w+:"
    r"|[@#]__PURE__|<reference|# ?sourceMapping|noqa|type:|pragma|pylint:|mypy:|ruff:|fmt:|isort:|shellcheck"
    r"|gitleaks:allow|noinspection|NOLINT|clang-format|swiftlint:|go:|nolint|region\b|endregion\b|requires\b"
    r"|-\*- coding|coding[:=]|copyright|\(c\)|spdx-|licen[cs]ed? )", re.I)
REGEX_BEFORE = re.compile(r"(^|[(,=:\[!&|?{};+\-*%~^<>]|\b(return|typeof|case|in|of|do|else|void|delete))\s*$")


def c_comments(text, ext):
    found, i, n = [], 0, len(text)
    stack = []
    template, nested, triple = ext in TEMPLATE, ext in NESTED, ext in TRIPLE
    quotes = "\"'`" if ext in SCRIPT or ext == ".go" else "\"'"

    def string(i, quote, raw):
        multiline = len(quote) == 3 or quote == "`"
        holes = template and not raw and (quote == "`" or ext not in SCRIPT)
        while i < n:
            if text[i] == "\\" and not raw and not (quote == "`" and ext == ".go"):
                i += 2
            elif text.startswith(quote, i):
                return i + len(quote), False
            elif holes and text.startswith("${", i):
                stack.append([quote, 1])
                return i + 2, True
            elif text[i] == "\n" and not multiline:
                return i, False
            else:
                i += 1
        return n, False

    while i < n:
        c = text[i]
        if text.startswith("//", i) and ext != ".css" and not (i and text[i - 1] == ":"):
            end = text.find("\n", i)
            end = n if end < 0 else end
            found.append((i, end))
            i = end
        elif text.startswith("/*", i):
            start, depth = i, 1
            i += 2
            while i < n and depth:
                if text.startswith("*/", i):
                    depth -= 1
                    i += 2
                elif nested and text.startswith("/*", i):
                    depth += 1
                    i += 2
                else:
                    i += 1
            found.append((start, i))
        elif c in quotes:
            quote = c * 3 if triple and text.startswith(c * 3, i) else c
            raw = ext == ".dart" and i > 0 and text[i - 1] == "r" and not (i > 1 and (text[i - 2].isalnum() or text[i - 2] in "_$"))
            i, _ = string(i + len(quote), quote, raw)
        elif c == "/" and ext in SCRIPT and REGEX_BEFORE.search(text[max(0, i - 40):i]):
            j, group = i + 1, False
            while j < n and text[j] != "\n" and (text[j] != "/" or group):
                if text[j] == "\\":
                    j += 1
                elif text[j] == "[":
                    group = True
                elif text[j] == "]":
                    group = False
                j += 1
            i = j + 1 if j < n and text[j] == "/" else i + 1
        elif c == "{" and stack:
            stack[-1][1] += 1
            i += 1
        elif c == "}" and stack:
            stack[-1][1] -= 1
            i += 1
            if not stack[-1][1]:
                i, _ = string(i, stack.pop()[0], False)
        else:
            i += 1
    return found


def python_comments(text):
    starts = [0]
    for line in text.splitlines(keepends=True):
        starts.append(starts[-1] + len(line))
    found = []
    try:
        for t in tokenize.generate_tokens(io.StringIO(text, newline="").readline):
            if t.type == tokenize.COMMENT:
                found.append((starts[t.start[0] - 1] + t.start[1], starts[t.end[0] - 1] + t.end[1]))
    except (tokenize.TokenError, SyntaxError):
        return found
    return found


def line_comments(text, ext):
    found, pos, until, mark = [], 0, None, LINE_MARK[ext]
    for line in text.splitlines(keepends=True):
        s = line.strip()
        if until:
            if until == "#>" and until in s or (s.startswith(until) if ext in (".ps1", ".psm1") else s == until):
                until = None
        elif ext in (".ps1", ".psm1") and s.startswith("<#"):
            until = None if "#>" in s else "#>"
        elif s.startswith(mark) and not s.startswith("#!"):
            found.append((pos + line.index(mark), pos + len(line.rstrip("\r\n"))))
        elif ext in (".sh", ".bash"):
            m = re.search(r"(?<!<)<<-?\s*[\"']?(\w+)[\"']?", line)
            until = m[1] if m else None
        elif ext in (".ps1", ".psm1"):
            m = re.search(r"@([\"'])$", s)
            until = m[1] + "@" if m else None
        pos += len(line)
    return found


def comments(path, text):
    ext = os.path.splitext(path)[1].lower()
    if ext in C_LIKE:
        spans = c_comments(text, ext)
    elif ext == ".py":
        spans = python_comments(text)
    elif ext in LINE_MARK:
        spans = line_comments(text, ext)
    else:
        return []
    return [(a, b) for a, b in spans if not (text.startswith("#!", a) and a == 0)]


def matches(path, globs):
    return any(fnmatch.fnmatchcase(path, g) for g in globs)


def skipped(path, config):
    parts = path.split("/")
    return (any(p in SKIP_FOLDERS or (p.startswith(".") and len(p) > 1) for p in parts[:-1])
            or bool(SKIP_NAMES.search(parts[-1])) or matches(path, config.get("skip", [])))


def violations(path, text, config):
    """(rule, line number, line, message) for each violation in the file."""
    if skipped(path, config):
        return []
    text = text.replace("\r\n", "\n")
    spans = comments(path, text)
    if GENERATED.search(text[:600]) and any(GENERATED.search(text[a:b]) for a, b in spans if a < 600):
        return []
    found = []
    off_rules = config.get("off", [])
    if COMMENTS not in off_rules:
        for a, b in spans:
            if ALLOWED.search(text[a:b]):
                continue
            first = text.count("\n", 0, a) + 1
            for k, line in enumerate(text[a:b].split("\n")):
                found.append((COMMENTS, first + k, line.strip(), COMMENTS_MESSAGE))
    code = None
    for rule in [r for r in BUILT_IN if r["id"] not in off_rules] + config.get("rules", []):
        if not matches(path, rule["files"]) or matches(path, rule.get("skip", [])):
            continue
        if code is None:
            code = text
            for a, b in spans:
                code = code[:a] + re.sub(r"[^\n]", " ", code[a:b]) + code[b:]
            lines = text.split("\n")
        for m in re.finditer(rule["pattern"], code, re.M):
            number = code.count("\n", 0, m.start()) + 1
            found.append((rule["id"], number, lines[number - 1].strip(), rule["message"]))
    return found


def added(path, before, after, config, old_path=None):
    old = collections.Counter((r, line) for r, _, line, _ in violations(old_path or path, before, config))
    new = []
    for v in violations(path, after, config):
        if old[(v[0], v[2])]:
            old[(v[0], v[2])] -= 1
        else:
            new.append(v)
    return new


def git(root, *args):
    r = subprocess.run(["git", "-C", root, *args], capture_output=True)
    return r.stdout.decode("utf-8", "replace") if r.returncode == 0 else None


def load(root):
    try:
        with open(os.path.join(root, CONFIG), encoding="utf-8") as f:
            config = json.load(f)
    except FileNotFoundError:
        return {}
    for rule in config.get("rules", []):
        missing = {"id", "files", "pattern", "message"} - set(rule)
        if missing:
            raise ValueError(f"{CONFIG}: rule {rule.get('id', '?')} has no {', '.join(sorted(missing))}")
        re.compile(rule["pattern"])
    return config


def report(found, title):
    print(title, file=sys.stderr)
    groups = collections.defaultdict(list)
    for path, (rule, number, line, message) in found:
        groups[(rule, message)].append(f"{path}:{number}: {line[:120]}")
    for (rule, message), places in groups.items():
        print(f"\n[{rule}] {message}", file=sys.stderr)
        for p in places[:12]:
            print("  " + p, file=sys.stderr)
        if len(places) > 12:
            print(f"  and {len(places) - 12} more", file=sys.stderr)


def project_root(folder):
    top = git(folder, "rev-parse", "--show-toplevel")
    if top:
        return top.strip()
    here = folder
    while True:
        if os.path.isfile(os.path.join(here, CONFIG)):
            return here
        parent = os.path.dirname(here)
        if parent == here:
            return folder
        here = parent


def off(root):
    return (git(root, "config", "--bool", "coderules.off") or "").strip() == "true"


def run_hook():
    data = json.loads(sys.stdin.buffer.read().decode("utf-8") or "{}")
    call, answer = data.get("tool_input") or {}, data.get("tool_response")
    answer = answer if isinstance(answer, dict) else {}
    path = os.path.realpath(call.get("file_path") or "")
    if os.path.splitext(path)[1].lower() not in KNOWN or not os.path.isfile(path):
        return 0
    if os.path.normcase(path).startswith(os.path.normcase(os.path.realpath(tempfile.gettempdir())) + os.sep):
        return 0
    root = project_root(os.path.dirname(path))
    if off(root):
        return 0
    name = os.path.relpath(path, os.path.realpath(root)).replace(os.sep, "/")
    with open(path, encoding="utf-8", errors="replace") as f:
        after = f.read()
    before = answer.get("originalFile")
    if not isinstance(before, str):
        if call.get("new_string"):
            before = after.replace(call["new_string"], call.get("old_string") or "", -1 if call.get("replace_all") else 1)
        elif "old_string" in call:
            before = after
        else:
            before = git(root, "show", f"HEAD:./{name}") or ""
    found = [(name, v) for v in added(name, before, after, load(root))]
    if not found:
        return 0
    report(found, "Your edit breaks the code rules. Fix it now:")
    return 2


def run_pre_commit():
    root = (git(".", "rev-parse", "--show-toplevel") or "").strip()
    if not root or off(root) or git(root, "rev-parse", "-q", "--verify", "MERGE_HEAD"):
        return 0
    config, known = load(root), read_baseline(root)
    parts = (git(root, "diff", "--cached", "--name-status", "-z", "-M", "--diff-filter=AMR") or "").split("\0")
    found, i = [], 0
    while i + 1 < len(parts):
        renamed = parts[i].startswith("R")
        old, new = parts[i + 1], parts[i + 2] if renamed else parts[i + 1]
        i += 3 if renamed else 2
        if os.path.splitext(new)[1].lower() not in KNOWN and not any(matches(new, r["files"]) for r in config.get("rules", [])):
            continue
        after = git(root, "show", f":{new}")
        if after is None:
            continue
        before = git(root, "show", f"HEAD:{old}")
        items = added(new, before or "", after, config, old)
        if before is None:
            count = collections.Counter(v[0] for v in items)
            items = [v for v in items if count[v[0]] > known.get(v[0], {}).get(new, 0)]
        found += [(new, v) for v in items]
    if not found:
        return 0
    report(found, "\nSTOP: commit cancelled, the change breaks the code rules.")
    return 1


def all_violations(root, config):
    names = git(root, "ls-files", "-z", "--cached", "--others", "--exclude-standard")
    if names is None:
        names = "\0".join(os.path.relpath(os.path.join(d, f), root).replace(os.sep, "/")
                          for d, folders, files in os.walk(root) for f in files
                          if not folders.__setitem__(slice(None), [x for x in folders if x not in SKIP_FOLDERS and x[0] != "."]))
    found = collections.defaultdict(lambda: collections.defaultdict(list))
    for name in sorted(set(names.split("\0"))):
        path = os.path.join(root, name)
        wanted = os.path.splitext(name)[1].lower() in KNOWN or any(matches(name, r["files"]) for r in config.get("rules", []))
        if not name or not wanted or not os.path.isfile(path):
            continue
        with open(path, encoding="utf-8", errors="replace") as f:
            for v in violations(name, f.read(), config):
                found[v[0]][name].append(v)
    return found


def read_baseline(root):
    try:
        with open(os.path.join(root, BASELINE), encoding="utf-8") as f:
            return json.load(f)
    except FileNotFoundError:
        return {}


def run_check():
    root = project_root(os.getcwd())
    old, found, total = read_baseline(root), [], 0
    for rule, files in all_violations(root, load(root)).items():
        for name, items in files.items():
            total += len(items)
            allowed = old.get(rule, {}).get(name, 0)
            if len(items) > allowed:
                found += [(f"{name} ({len(items)} now, {allowed} allowed)", v) for v in items]
    if found:
        report(found, "The code rules are broken.")
        return 1
    print(f"Code rules: ok ({total} old violations left).")
    return 0


def run_baseline():
    root = project_root(os.getcwd())
    old = read_baseline(root)
    new = {rule: {name: len(items) for name, items in sorted(files.items())}
           for rule, files in sorted(all_violations(root, load(root)).items())}
    for rule, files in new.items():
        if rule in old and sum(files.values()) > sum(old[rule].values()):
            print(f"[{rule}] {sum(old[rule].values())} violations before, {sum(files.values())} now. "
                  "Fix the new ones; the baseline can only go down.", file=sys.stderr)
            return 1
    for rule in old:
        new.setdefault(rule, {})
    with open(os.path.join(root, BASELINE), "w", encoding="utf-8", newline="\n") as f:
        json.dump(new, f, indent=1, sort_keys=True, ensure_ascii=False)
        f.write("\n")
    for rule, files in new.items():
        print(f"{rule}: {sum(files.values())} in {len(files)} files")
    return 0


def main():
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8")
    modes = {"hook": run_hook, "pre-commit": run_pre_commit, "check": run_check, "baseline": run_baseline}
    mode = modes.get(sys.argv[1] if len(sys.argv) > 1 else "")
    if not mode:
        print(__doc__)
        return 2
    return mode()


if __name__ == "__main__":
    sys.exit(main())
