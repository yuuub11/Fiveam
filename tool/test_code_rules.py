import json
import os
import subprocess
import sys
import tempfile
import unittest

import code_rules as cr

SCRIPT = os.path.abspath(cr.__file__)
RULE = {"id": "no-print", "files": ["*.dart"], "pattern": r"\bprint\(", "message": "Use the log."}


def texts(path, text):
    return [line for rule, _, line, _ in cr.violations(path, text, {})]


class Scan(unittest.TestCase):
    def test_strings_are_not_comments(self):
        for path, text in [
            ("a.dart", "final u = 'https://x.y'; final r = r'\\'; final s = '''// no''';"),
            ("a.dart", "final s = 'a ${m['k // no']} // no ${b ? '//' : \"/*\"}';"),
            ("a.dart", "final s = \"${f({'a': {1}})} // no\";"),
            ("a.js", "const r = /[/]\\/\\//g, t = `// ${a ? `//` : '/*'} //`;"),
            ("a.tsx", "const a = <a>Don't open https://x.y</a>;"),
            ("a.kt", 'val s = "${a["//"]} //"; val c = \'"\''),
            ("a.go", "var s = `\\`"),
            ("a.py", "s = '# no'\nt = '''\n# no\n'''\n"),
            ("a.sh", "#!/bin/sh\ncat <<EOF\n# title\nEOF\necho '#'\n"),
            ("a.css", "a { background: url(//x.y/z.png) }"),
            ("a.ps1", "<#\n.SYNOPSIS\n# a\n#>\n<# b #>\nGet-Item a\n"),
            ("a.dart", "mixin A on State {}\nextension E on String {}"),
            ("a.md", "// text"),
        ]:
            self.assertEqual(texts(path, text), [], text)

    def test_comments_are_found(self):
        for path, text, want in [
            ("a.dart", "/// Doc\nint a; // tail\n/* x /* y */ z */", ["/// Doc", "// tail", "/* x /* y */ z */"]),
            ("a.dart", "final s = '${a}'; // yes", ["// yes"]),
            ("a.js", "const a = b / c; // yes", ["// yes"]),
            ("a.js", "/*\n * a\n */", ["/*", "* a", "*/"]),
            ("a.py", "a = 1  # yes\n", ["# yes"]),
            ("a.sh", "#!/bin/sh\n# yes\n", ["# yes"]),
            ("a.ps1", "<#\nhelp\n#>\n# yes\n", ["# yes"]),
            ("a.sql", "-- yes\nselect 1;", ["-- yes"]),
        ]:
            self.assertEqual(texts(path, text), want, text)

    def test_tool_comments_stay(self):
        for path, text in [
            ("a.dart", "// ignore: x\n// ignore_for_file: y"), ("a.py", "import a  # noqa: F401\n"),
            ("a.ts", "// eslint-disable-next-line\n// @ts-expect-error"), ("a.c", "/* Copyright 2026 A */"),
            ("a.dart", "// GENERATED CODE\n// other"), ("node_modules/a.js", "// a"), ("lib/a.g.dart", "// a"),
        ]:
            self.assertEqual(texts(path, text), [], text)

    def test_project_rule_ignores_comments(self):
        found = cr.violations("a.dart", "// print(1)\nprint(2);", {"off": ["no-comments"], "rules": [RULE]})
        self.assertEqual([(v[0], v[1]) for v in found], [("no-print", 2)])

    def test_rules_for_all_projects(self):
        for path, text, want in [
            ("a.dart", "try {} catch (_) {}", ["silent-error"]), ("a.dart", "try {} catch (e) { log(e); }", []),
            ("a.dart", "f().catchError((_) {});", ["silent-error"]), ("a.dart", "try {} on Error {}", ["silent-error"]),
            ("a.ts", "try { a() } catch {\n}", ["silent-error"]), ("a.ts", "a().catch(() => {})", ["silent-error"]),
            ("a.py", "try:\n    a()\nexcept OSError:\n    pass\n", ["silent-error"]),
            ("a.py", "try:\n    a()\nexcept OSError:\n    return\n", []),
            ("a.js", "setTimeout(() => release(id), 0)", ["zero-timer"]), ("a.js", "setTimeout(() => f(0), 500)", []),
            ("a.dart", "await Future.delayed(Duration.zero);", ["zero-timer"]),
            ("a.dart", "await Future.delayed(const Duration(seconds: 1));", []),
            ("a.ts", "it.only('a', f)", ["switched-off-test"]), ("a_test.dart", "test('a', f, skip: true);", ["switched-off-test"]),
        ]:
            self.assertEqual([v[0] for v in cr.violations(path, text, {})], want, text)
        self.assertEqual(cr.violations("a.dart", "try {} catch (_) {}", {"off": ["silent-error"]}), [])

    def test_only_new_violations(self):
        self.assertEqual(cr.added("a.dart", "// a\nx", "y\n// a", {}), [])
        self.assertEqual(len(cr.added("a.dart", "// a", "// a\n// a", {})), 1)


class Run(unittest.TestCase):
    def setUp(self):
        home = tempfile.TemporaryDirectory()
        self.addCleanup(home.cleanup)
        self.root = os.path.join(home.name, "проєкт a")
        os.mkdir(self.root)
        self.env = {**os.environ, "GIT_CONFIG_GLOBAL": os.devnull, "TEMP": os.path.join(home.name, "t"), "TMP": os.path.join(home.name, "t"),
                    "TMPDIR": os.path.join(home.name, "t")}
        os.mkdir(self.env["TEMP"])
        self.git("init", "-q")

    def git(self, *args):
        subprocess.run(["git", "-C", self.root, "-c", "user.name=a", "-c", "user.email=a@b", *args], check=True, env=self.env, capture_output=True)

    def write(self, name, text):
        with open(os.path.join(self.root, name), "w", encoding="utf-8") as f:
            f.write(text)

    def run_mode(self, mode, data=None):
        r = subprocess.run([sys.executable, SCRIPT, mode], cwd=self.root, env=self.env, capture_output=True,
                           input=json.dumps(data or {}).encode())
        return r.returncode, r.stderr.decode("utf-8")

    def edit(self, name, **call):
        return self.run_mode("hook", {"tool_input": {"file_path": os.path.join(self.root, name), **call}})

    def test_hook(self):
        self.write("a.dart", "// old\nint b;\n")
        self.assertEqual(self.edit("a.dart", old_string="int a;", new_string="int b;")[0], 0)
        self.write("a.dart", "// old\nint b; // нове\n")
        code, text = self.edit("a.dart", old_string="int b;", new_string="int b; // нове")
        self.assertEqual(code, 2)
        self.assertIn("a.dart:2: // нове", text)
        self.assertEqual(self.edit("a.dart", content="")[0], 2)
        self.git("config", "coderules.off", "true")
        self.assertEqual(self.edit("a.dart", content="")[0], 0)

    def test_hook_uses_project_rules(self):
        self.write("code_rules.json", json.dumps({"rules": [RULE]}))
        self.write("a.dart", "print(1);")
        self.assertIn("Use the log.", self.edit("a.dart", content="")[1])

    def test_pre_commit(self):
        self.write("файл.dart", "// old\nint a;\nint b;\nint c;\n")
        self.git("add", ".")
        self.assertEqual(self.run_mode("pre-commit")[0], 1)
        self.git("commit", "-qm", "a")
        self.git("mv", "файл.dart", "b.dart")
        self.assertEqual(self.run_mode("pre-commit")[0], 0)
        self.write("b.dart", "// old\nint a;\nint b;\nint c; // new\n")
        self.assertEqual(self.run_mode("pre-commit")[0], 0)
        self.git("add", ".")
        self.assertEqual(self.run_mode("pre-commit")[0], 1)

    def test_first_commit_of_an_old_project(self):
        self.write("a.dart", "// old\n")
        self.run_mode("baseline")
        self.git("add", ".")
        self.assertEqual(self.run_mode("pre-commit")[0], 0)
        self.write("a.dart", "// old\n// new\n")
        self.git("add", ".")
        self.assertEqual(self.run_mode("pre-commit")[0], 1)

    def test_check_and_baseline(self):
        self.write("a.dart", "// one\n// two\n")
        self.assertEqual(self.run_mode("check")[0], 1)
        self.assertEqual(self.run_mode("baseline")[0], 0)
        self.assertEqual(self.run_mode("check")[0], 0)
        self.write("a.dart", "// one\n// two\n// three\n")
        self.assertEqual(self.run_mode("check")[0], 1)
        self.assertEqual(self.run_mode("baseline")[0], 1)
        self.write("a.dart", "// one\n")
        self.assertEqual(self.run_mode("baseline")[0], 0)
        self.write("a.dart", "// one\n// two\n")
        self.assertEqual(self.run_mode("check")[0], 1)


if __name__ == "__main__":
    unittest.main()
