"""Created for project [[nix]]"""
import atexit
import contextlib
import io
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import archmap  # noqa: E402

GIT_ENV = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}


def repo(files, design=None):
    root = Path(tempfile.mkdtemp(prefix="archmap-"))
    for path, text in files.items():
        f = root / path
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(text)
        if text.startswith("#!"):
            f.chmod(0o755)
    if design is not None:
        (root / "ARCHITECTURE.md").write_text(
            "Design: draft\n\n## Design\n```mermaid\ngraph TD\n" + design + "```\n"
        )
    subprocess.run(["git", "init", "-q", str(root)], check=True, env=GIT_ENV)
    # Without this, a global core.fsmonitor=true leaves one daemon running per temp repo.
    subprocess.run(["git", "-C", str(root), "config", "core.fsmonitor", "false"], check=True, env=GIT_ENV)
    atexit.register(shutil.rmtree, root, ignore_errors=True)
    return root


def run(*argv, tty=True):
    out = io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
        try:
            code = archmap.main([str(a) for a in argv], tty=tty)
        except SystemExit as e:
            code = e.code
            print(e.code, file=out)
    return code, out.getvalue()


def built(root):
    text = (root / "ARCHITECTURE.md").read_text()
    return text[text.index(archmap.BEGIN) : text.index(archmap.END)]


def edges(root):
    return {
        tuple(line.split(" --> "))
        for line in map(str.strip, built(root).splitlines())
        if " --> " in line
    }


PY = {
    "core/__init__.py": '"""Domain types every other package shares."""\n',
    "core/money.py": "X = 1\n",
    "feeds/__init__.py": "",
    "feeds/kalshi.py": '"""Kalshi book reader."""\nfrom core.money import X\nimport json\n',
    "cli.py": '"""Command line."""\nimport feeds.kalshi\n\nif __name__ == "__main__":\n    pass\n',
    "tests/test_cli.py": "import cli\nimport core\n",
    "README.md": "# demo\n",
}


class Gen(unittest.TestCase):
    def test_modules_edges_and_entry_points_come_from_the_code(self):
        root = repo(PY)
        self.assertEqual(run("gen", root)[0], 0)
        text = built(root)
        self.assertIn("| `core` | Domain types every other package shares. |", text)
        self.assertIn("| `cli` | Command line. |", text)
        self.assertEqual(edges(root), {("cli", "feeds"), ("feeds", "core")})
        self.assertIn("* `cli.py`", text)
        self.assertNotIn("tests", text)
        self.assertNotIn("README", text)

    def test_gen_keeps_hand_written_text_and_is_stable(self):
        root = repo(PY, design="  cli --> feeds\n")
        run("gen", root)
        first = (root / "ARCHITECTURE.md").read_text()
        self.assertTrue(first.startswith("Design: draft\n\n## Design\n```mermaid\n"))
        run("gen", root)
        self.assertEqual((root / "ARCHITECTURE.md").read_text(), first)

    def test_descend_makes_the_children_of_a_folder_the_modules(self):
        root = repo(
            {
                "src/app/a.py": "from app import b\n",
                "src/app/b.py": "",
                "tools/x.py": "",
            },
            design="  %% archmap: descend=src/app\n",
        )
        run("gen", root)
        self.assertEqual(edges(root), {("a", "b")})
        self.assertIn("| `tools` |", built(root))

    def test_qualify_names_children_by_their_path_and_init_is_the_folder(self):
        root = repo(
            {
                "pm/__init__.py": '"""The whole package."""\n',
                "pm/ops/audit.py": "from pm.core import net\n",
                "pm/core/net.py": "",
                "ops/run.sh": "#!/bin/sh\npython3 pm/ops/audit.py\n",
            },
            design="  %% archmap: descend=pm qualify=pm\n  ops --> pm_ops --> pm_core\n  pm\n",
        )
        run("gen", root)
        self.assertIn("| `pm` | The whole package. |", built(root))
        self.assertEqual(edges(root), {("ops", "pm_ops"), ("pm_ops", "pm_core")})
        self.assertEqual(run("check", root), (0, ""))

    def test_one_name_for_two_folders_is_reported(self):
        root = repo(
            {"pm/ops/audit.py": "", "ops/run.py": ""},
            design="  %% archmap: descend=pm\n  ops\n",
        )
        run("gen", root)
        code, out = run("check", root)
        self.assertEqual(code, 1)
        self.assertIn("module name ops stands for ops and pm/ops", out)

    def test_ignore_drops_paths(self):
        root = repo(PY, design="  %% archmap: ignore=feeds,cli.py\n")
        run("gen", root)
        self.assertNotIn("feeds", built(root))
        self.assertNotIn("cli", built(root))

    def test_public_writes_the_module_diagram_only(self):
        root = repo(PY, design="  %% archmap: public\n")
        run("gen", root)
        self.assertNotIn("Entry points", built(root))
        self.assertIn("cli --> feeds", built(root))


class Languages(unittest.TestCase):
    def edges(self, files, design=None):
        root = repo(files, design=design)
        run("gen", root)
        return edges(root), built(root)

    def test_typescript_and_javascript_imports(self):
        got, text = self.edges(
            {
                "web/app.ts": '// Browser app.\nimport { a } from "../shared/util.js";\nconst b = require("../core");\n',
                "web/app.test.ts": 'import "../never/x";\n',
                "shared/util.ts": "export const a = 1;\n",
                "core/index.js": "export * from '../shared/util';\nconst lazy = () => import('./local.mjs');\n",
                "core/local.mjs": "",
            }
        )
        self.assertEqual(got, {("web", "shared"), ("web", "core"), ("core", "shared")})
        self.assertIn("| `web` | Browser app. |", text)

    def test_an_import_of_a_workspace_package_by_name(self):
        got, _ = self.edges(
            {
                "package.json": '{"workspaces": ["apps/*", "shared", "convex"]}\n',
                "apps/web/package.json": '{"name": "web"}\n',
                "apps/web/main.ts": 'import { a } from "@app/shared/util";\nimport React from "react";\nimport { api } from "backend";\n',
                "apps/mobile/package.json": '{"name": "mobile"}\n',
                "apps/mobile/App.tsx": 'const s = require("@app/shared");\n',
                "shared/package.json": '{"name": "@app/shared"}\n',
                "shared/index.ts": "export * from './util';\n",
                "shared/util.ts": "export const a = 1;\n",
                "convex/package.json": '{"name": "backend"}\n',
                "convex/api.ts": "export const api = {};\n",
            },
            design="  %% archmap: descend=apps\n",
        )
        self.assertEqual(got, {("web", "shared"), ("web", "convex"), ("mobile", "shared")})

    def test_rust_mod_and_crate_paths(self):
        got, text = self.edges(
            {
                "engine/Cargo.toml": '[package]\nname = "pm-engine"\n',
                "engine/src/main.rs": "//! Trading engine.\nmod book;\nmod feed;\nuse pm_core::types::Price;\nfn main() {}\n",
                "engine/src/book.rs": "use crate::feed::{ws, rest};\n",
                "engine/src/feed/mod.rs": "pub mod ws;\npub mod rest;\n",
                "engine/src/feed/ws.rs": "",
                "engine/src/feed/rest.rs": "fn f() { crate::book::top(); }\n",
                "core/Cargo.toml": '[package]\nname = "pm-core"\n',
                "core/src/lib.rs": "pub mod types;\n",
                "core/src/types.rs": "",
            },
            design="  %% archmap: descend=engine/src\n",
        )
        self.assertEqual(got, {("main", "book"), ("main", "feed"), ("main", "core"), ("book", "feed"), ("feed", "book")})
        self.assertIn("* `engine/src/main.rs`", text)

    def test_nix_paths_and_flake_outputs(self):
        got, text = self.edges(
            {
                "modules/hosts/box/default.nix": "{ self, ... }: {\n  modules = with self.nixosModules; [ standard extra ];\n  imports = [ ./_hw.nix ../../system/core.nix ];\n}\n",
                "modules/hosts/box/_hw.nix": "{ }\n",
                "modules/system/core.nix": "{ }\n",
                "modules/bundles/standard.nix": "{ self, ... }: {\n  flake.nixosModules.standard.imports = [ self.homeModules.tmux ];\n  flake.nixosModules.extra = { };\n}\n",
                "modules/apps/tmux/default.nix": "# Terminal multiplexer.\n{ self, ... }: {\n  flake.homeModules.tmux = { home.packages = [ self'.packages.terms ]; x = self.lib.user.name; };\n  systemd.user.services.tmux-save = { };\n}\n",
                "modules/apps/terms/default.nix": "{ ... }: { perSystem = { pkgs, ... }: { packages.terms = pkgs.hello; }; }\n",
                "modules/lib/user.nix": "{ flake.lib.user = { name = \"u\"; }; }\n",
            },
            design="  %% archmap: descend=modules\n",
        )
        self.assertEqual(
            got,
            {("hosts", "bundles"), ("hosts", "system"), ("bundles", "apps"), ("apps", "lib")},
        )
        self.assertIn("* `tmux-save` in `modules/apps/tmux/default.nix`", text)

    def test_shell_sources_runs_and_units(self):
        got, text = self.edges(
            {
                "ops/up.sh": '#!/bin/sh\n# Starts everything.\n. "$(dirname "$0")/lib/env.sh"\n# python3 never/x.py\nsystemd-run --user --unit=pm-rec \\\n  python3 "$ROOT/rec/recorder.py" --fast\n',
                "ops/lib/env.sh": "export A=1\n",
                "rec/recorder.py": "",
                "never/x.py": "",
                "units/pm-daily.service": "[Service]\nExecStart=/usr/bin/env python3 %h/pm/rec/recorder.py daily\n",
                "units/pm-daily.timer": "[Timer]\nOnCalendar=daily\n",
            }
        )
        self.assertEqual(got, {("ops", "rec"), ("units", "rec")})
        self.assertIn("* `ops/up.sh`", text)
        self.assertIn("* `pm-rec` in `ops/up.sh`, starts `rec/recorder.py`", text)
        self.assertIn("* `pm-daily.service` in `units/pm-daily.service`, starts `rec/recorder.py`", text)
        self.assertIn("* `pm-daily.timer` in `units/pm-daily.timer`", text)

    def test_a_string_that_is_a_repo_file_name_is_a_dependency(self):
        got, _ = self.edges(
            {
                "run/start.ts": "// Starts the worker.\nBun.spawn(['bun', join(import.meta.dir, '../work/worker.ts')])\nlog('see ../docs/notes.py for more')\n",
                "run/launch.py": '"""Not `docs/notes.py` nor "docs/notes.py"."""\nimport subprocess, sys\n# "docs/notes.py"\nsubprocess.run([sys.executable, "tools/gen.py", "/home/u/x/missing.py"])\n',
                "run/note.ts": "// 'docs/notes.py'\n/* 'docs/notes.py' */\n",
                "work/worker.ts": "",
                "tools/gen.py": "",
                "docs/notes.py": "",
            }
        )
        self.assertEqual(got, {("run", "work"), ("run", "tools")})

    def test_group_names_a_module_for_a_set_of_files(self):
        got, text = self.edges(
            {
                "bin/kalshi_feed.py": "import model\n",
                "bin/poly_feed.py": "",
                "bin/model.py": "import util\n",
                "bin/util.py": "",
            },
            design="  %% archmap: descend=bin group=feeds:bin/*_feed.py group=core:bin/model.py,bin/util.py\n",
        )
        self.assertEqual(got, {("feeds", "core")})
        self.assertIn("| `feeds` | `kalshi_feed.py`, `poly_feed.py` |", text)

    def test_c_includes(self):
        got, text = self.edges(
            {
                "kv.h": "/* Log-structured key-value store. */\nint get(void);\n",
                "kv.c": '#include "kv.h"\n#include <stdio.h>\n',
                "bench.c": '#include "kv.h"\nint main(void) { return 0; }\n',
                "test.c": '#include "kv.h"\n',
            }
        )
        self.assertEqual(got, {("bench", "kv")})
        self.assertIn("| `kv` | Log-structured key-value store. |", text)
        self.assertIn("* `bench.c`", text)

    def test_java_imports_and_same_folder_classes(self):
        got, _ = self.edges(
            {
                "src/main/java/dev/app/Api.java": "package dev.app;\nimport dev.app.db.Store;\n// Ghost is only mentioned here\nclass Api { Loan l; Store s; }\n",
                "src/main/java/dev/app/Loan.java": "package dev.app;\nclass Loan { }\n",
                "src/main/java/dev/app/Ghost.java": "package dev.app;\nclass Ghost { }\n",
                "src/main/java/dev/app/db/Store.java": "package dev.app.db;\nclass Store { }\n",
                "src/test/java/dev/app/ApiTest.java": "class ApiTest { Ghost g; }\n",
            },
            design="  %% archmap: descend=src/main/java/dev/app\n",
        )
        self.assertEqual(got, {("Api", "Loan"), ("Api", "db")})

    def test_csharp_using_names_the_folder_that_declares_the_namespace(self):
        got, _ = self.edges(
            {
                "src/Api/Program.cs": "using System.Text.Json;\nusing App.Store;\n// using App.Ghost;\nusing static App.Util.Clock;\nvar db = new Db();\n",
                "src/Store/Db.cs": "namespace App.Store;\nclass Db { }\n",
                "src/Ghost/Ghost.cs": "namespace App.Ghost { class Ghost { } }\n",
                "src/Util/Clock.cs": "namespace App.Util { static class Clock { } }\n",
                "tests/App.Tests/ApiTests.cs": "using App.Ghost;\n",
            },
            design="  %% archmap: descend=src\n",
        )
        self.assertEqual(got, {("Api", "Store"), ("Api", "Util")})

    def test_a_folder_of_terraform_is_a_module(self):
        _, text = self.edges({"deploy/main.tf": 'resource "a" "b" {}\n', "run.sh": "#!/bin/sh\n"})
        self.assertIn("| `deploy` | `main.tf` |", text)


class Check(unittest.TestCase):
    GOOD = "  cli --> feeds\n  feeds --> core\n"

    def check(self, design, files=PY, gen=True):
        root = repo(files, design=design)
        if gen:
            run("gen", root)
        return run("check", root)

    def test_matching_design_passes(self):
        self.assertEqual(self.check(self.GOOD), (0, ""))

    def test_stale_as_built_section_fails(self):
        code, out = self.check(self.GOOD, gen=False)
        self.assertEqual(code, 1)
        self.assertIn("stale", out)

    def test_module_missing_from_design(self):
        code, out = self.check("  cli --> feeds\n")
        self.assertEqual(code, 1)
        self.assertIn("code has module core the design lacks", out)
        self.assertIn("code has dependency feeds --> core the design lacks", out)

    def test_module_missing_from_code(self):
        code, out = self.check(self.GOOD + "  cli --> ghost\n")
        self.assertEqual(code, 1)
        self.assertIn("design has module ghost the code lacks", out)
        self.assertIn("design has dependency cli --> ghost the code lacks", out)

    def test_dotted_edge_is_allowed_but_optional(self):
        self.assertEqual(self.check(self.GOOD + "  cli -.-> core\n")[0], 0)
        self.assertEqual(self.check("  cli -.-> feeds\n  feeds --> core\n")[0], 0)

    def test_external_nodes_are_not_compared(self):
        design = (
            self.GOOD
            + "  feeds --> kalshi[(Kalshi API)]:::external\n"
            + "  cli -->|reads| broker\n  class broker external\n"
        )
        self.assertEqual(self.check(design), (0, ""))

    def test_labels_chains_and_subgraphs_parse(self):
        design = (
            '  subgraph app [The app]\n    cli["Command -> line"] -- starts --> feeds(Feeds)\n  end\n'
            "  feeds ==> core{{Core}}\n  classDef external fill:#eee\n"
        )
        self.assertEqual(self.check(design), (0, ""))

    def test_layers_allow_imports_downward_only(self):
        files = dict(PY, **{"cli.py": "import feeds.kalshi\nimport core\n"})
        design = "  %% archmap: layers=cli,feeds,core\n  cli --> feeds --> core\n"
        self.assertEqual(self.check(design, files), (0, ""))
        files["core/money.py"] = "import cli\n"
        code, out = self.check(design, files)
        self.assertEqual(code, 1)
        self.assertIn("code has dependency core --> cli against the layers order (core/money.py uses cli.py)", out)

    def test_approve_records_the_design_hash_and_check_passes(self):
        root = repo(PY, design=self.GOOD)
        run("gen", root)
        before = (root / "ARCHITECTURE.md").read_text()
        self.assertEqual(run("approve", root), (0, ""))
        after = (root / "ARCHITECTURE.md").read_text()
        first, rest = after.split("\n", 1)
        self.assertRegex(first, r"^Design: approved \d{4}-\d{2}-\d{2} [0-9a-f]{12}$")
        self.assertEqual(rest, before.split("\n", 1)[1])
        self.assertEqual(run("check", root), (0, ""))

    def test_a_design_edited_after_approval_fails(self):
        root = repo(PY, design=self.GOOD)
        run("gen", root)
        run("approve", root)
        doc = root / "ARCHITECTURE.md"
        doc.write_text(doc.read_text().replace("  feeds --> core\n", "  feeds --> core\n  cli -.-> core\n"))
        code, out = run("check", root)
        self.assertEqual(code, 1)
        self.assertIn("the Design block changed after it was approved", out)

    def test_no_design_diagram_fails(self):
        root = repo(PY)
        run("gen", root)
        code, out = run("check", root)
        self.assertEqual(code, 1)
        self.assertIn("Design", out)


if __name__ == "__main__":
    unittest.main()
