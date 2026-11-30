"""Created for project [[nix]]"""
import json
import subprocess
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from archmap_test import GIT_ENV, repo, run  # noqa: E402

FLOW = """```mermaid
flowchart LR
  api:::external -->|quotes| feed
  feed -->|quote| app
  app -->|row| book
  book -->|append| ledger:::store
  app -.->|bad quote| rejects:::store
```
"""
DESIGN = """SOLID: one job per box and dependency direction apply; the other three wait for a second implementation.

```mermaid
graph TD
  %% archmap: lang=py:app,feed,book max_lines=200 max_deps=3 boundary=feed
  app --> feed
  app --> book
```
"""
BEHAVIOUR = """### normal
```mermaid
sequenceDiagram
  api->>feed: quotes
  feed->>app: quote
  app->>book: row
  book->>ledger: append
```
### bad_quote
```mermaid
sequenceDiagram
  api->>feed: quotes
  feed->>app: quote
  app->>rejects: bad quote
```
### empty
```mermaid
sequenceDiagram
  api->>feed: quotes
```
### order
```mermaid
stateDiagram-v2
  [*] --> open: quote
  open --> filled: fill
```
"""
ORDER = """| # | Item | Boxes | Waits on | Test |
|---|---|---|---|---|
| 1 | Thin path: one quote to the ledger | app, feed, book | | `sh tests/run.sh normal` |
| 2 | Reject bad quotes | app | | `sh tests/run.sh bad_quote` |
| 3 | Batch appends | book | | `sh tests/run.sh empty` |
| 4 | Finish line: rows per second | | | `sh tests/run.sh bench` |
| 5 | Look back | | | `true` |
"""
STEPS = {
    "Goal": "Keep a ledger of quotes.\n\nFinish line: `rows_per_s` >= 100\nNon-goals: no UI.\nReuse: nothing found that does this.\n",
    "Screens": "Not needed: no UI.\n",
    "Data flow": FLOW,
    "Data": "Not needed: one append-only text file.\n",
    "Design": DESIGN,
    "Behaviour": BEHAVIOUR,
    "Failures": "| Where | Fault | What happens | Scenario |\n|---|---|---|---|\n| feed to app | bad quote | kept in rejects | `bad_quote` |\n",
    "Deployment": "Not needed: run by hand.\n",
    "Scenarios": "* `normal`\n* `bad_quote`\n* `empty`\n",
    "Thin path": "One quote from a canned reply to a ledger line.\n",
    "Build order": ORDER,
}


def msg(scenario, a, b, text):
    return json.dumps({"scenario": scenario, "from": a, "to": b, "msg": text}) + "\n"


def move(a, on, b):
    return json.dumps({"table": "order", "from": a, "on": on, "to": b}) + "\n"


NORMAL = (
    msg("normal", "api", "feed", "quotes")
    + msg("normal", "feed", "app", "quote")
    + msg("normal", "app", "book", "row")
    + msg("normal", "book", "ledger", "append")
    + move("[*]", "quote", "open")
    + move("open", "fill", "filled")
)
FILES = {
    "app.py": 'import feed\nimport book\n\nTABLE = ".archmap/tables/order.json"\n',
    "feed.py": '"""Reads quotes."""\n',
    "book.py": '"""Appends rows."""\n',
    "tests/run.sh": 'cat "tests/$1.jsonl" >> "$ARCHMAP_TRACE"\n',
    "tests/normal.jsonl": NORMAL,
    "tests/bad_quote.jsonl": msg("bad_quote", "api", "feed", "quotes") + msg("bad_quote", "feed", "app", "quote") + msg("bad_quote", "app", "rejects", "bad quote"),
    "tests/empty.jsonl": msg("empty", "api", "feed", "quotes"),
    "tests/bench.jsonl": '{"number": "rows_per_s", "value": 250}\n',
}


def project(steps=None, files=None, head=""):
    body = "".join(f"## {k}\n{v}\n" for k, v in {**STEPS, **(steps or {})}.items() if v is not None)
    return repo({**FILES, **(files or {}), "ARCHITECTURE.md": f"Design: draft\nProcess: 1\n{head}\n{body}"})


def commit(root):
    subprocess.run(["git", "-C", str(root), "add", "-A"], check=True, env=GIT_ENV)
    subprocess.run(["git", "-C", str(root), "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "x"], check=True, env=GIT_ENV)


def ready(steps=None, files=None):
    root = project(steps, files)
    run("gen", root)
    code, out = run("approve", root)
    assert code == 0, out
    commit(root)
    return root


def finish(root, *items):
    for n in items:
        code, out = run("done", n, root)
        assert code == 0, out


def checked(steps=None, files=None):
    root = project(steps, files)
    run("gen", root)
    return run("check", root)


class Draft(unittest.TestCase):
    def test_a_complete_design_passes(self):
        self.assertEqual(checked(), (0, ""))

    def test_a_missing_step_is_named(self):
        self.assertIn("step `## Failures` is missing", checked({"Failures": None})[1])

    def test_the_thin_path_cannot_be_written_off(self):
        self.assertIn("step `## Thin path` cannot be written off", checked({"Thin path": "Not needed: small.\n"})[1])

    def test_the_goal_needs_a_measured_finish_line(self):
        self.assertIn("`## Goal` needs a line ``Finish line:", checked({"Goal": "Keep a ledger.\nNon-goals: x\nReuse: y\n"})[1])

    def test_a_store_has_one_writer(self):
        out = checked({"Data flow": FLOW.replace("  app -.->", "  app -->|x| ledger\n  app -.->")})[1]
        self.assertIn("store ledger has 2 writers (app, book)", out)

    def test_a_sequence_may_only_use_data_flow_arrows(self):
        out = checked({"Behaviour": BEHAVIOUR.replace("  app->>book: row\n", "  app->>book: row\n  book->>feed: more\n")})[1]
        self.assertIn("sequence `normal` sends book → feed, an arrow the data flow lacks", out)

    def test_each_scenario_has_a_sequence_diagram(self):
        self.assertIn("scenario `odd` has no sequence diagram", checked({"Scenarios": "* `normal`\n* `bad_quote`\n* `odd`\n"})[1])

    def test_the_build_order_starts_thin_and_names_real_boxes(self):
        out = checked({"Build order": ORDER.replace("Thin path: one", "One").replace("| book | |", "| ghost | |")})[1]
        self.assertIn("build order item 1 must be `Thin path: ...`", out)
        self.assertIn("build order item 3 names box ghost, which the Design lacks", out)

    def test_boundary_boxes_are_the_ones_that_touch_outside_systems(self):
        out = checked({"Design": DESIGN.replace("boundary=feed", "boundary=app")})[1]
        self.assertIn("touch an outside system in the data flow are feed, and the Design block's `boundary=` lists app", out)

    def test_a_box_holds_only_its_drawn_language(self):
        self.assertIn("box feed is drawn as py and holds feed.sh", checked(files={"feed.sh": "echo hi\n"})[1])

    def test_a_box_over_its_size_limit_fails(self):
        self.assertIn("box app is at 4 against the design's max_lines=3", checked({"Design": DESIGN.replace("max_lines=200", "max_lines=3")})[1])

    def test_a_guarded_library_is_imported_only_by_boundary_boxes(self):
        out = checked({"Design": DESIGN.replace("boundary=feed", "boundary=feed guarded=socket")}, {"book.py": "import socket\n", "feed.py": "import socket\n"})[1]
        self.assertIn("book.py imports socket, which only the boundary boxes (feed) may import", out)
        self.assertNotIn("feed.py imports", out)

    def test_a_listed_step_is_compared_with_what_its_command_prints(self):
        data = "| Field | Type |\n|---|---|\n| id | int |\n"
        self.assertIn("`## Data`  has no ``Actual: `command` `` line", checked({"Data": data})[1])
        out = checked({"Data": data + "\nActual: `cat schema.txt`\n"}, {"schema.txt": "id | int\nts | float\n"})[1]
        self.assertEqual(out, "`## Data`: the code has `ts | float`, which the design lacks\n")

    def test_a_table_file_older_than_its_diagram_fails(self):
        root = project()
        run("gen", root)
        doc = root / "ARCHITECTURE.md"
        doc.write_text(doc.read_text().replace("open --> filled: fill", "open --> filled: fill\n  open --> dead: cancel"))
        self.assertEqual(run("check", root), (1, "table .archmap/tables/order.json is stale: run `archmap gen`\n"))

    def test_a_generated_file_is_rebuilt_when_its_source_changes(self):
        root = project(head="Generated: `lines.txt` by `wc -l < app.py > lines.txt` from `app.py`\n")
        self.assertIn("lines.txt is older than the code", run("check", root)[1])
        run("gen", root)
        self.assertEqual((root / "lines.txt").read_text().strip(), "4")
        self.assertEqual(run("check", root), (0, ""))
        (root / "app.py").write_text(FILES["app.py"] + "RATE = 2\n")
        self.assertEqual(run("check", root), (1, "lines.txt is older than the code it is generated from: run `archmap gen`\n"))


class Approval(unittest.TestCase):
    def test_only_a_terminal_can_approve(self):
        root = project()
        code, out = run("approve", root, tty=False)
        self.assertIn("only the user approves a design", out)
        self.assertIn("Design: draft", (root / "ARCHITECTURE.md").read_text())

    def test_an_incomplete_design_is_not_approved(self):
        root = project({"Failures": None})
        self.assertEqual(run("approve", root)[0], 1)
        self.assertIn("Design: draft", (root / "ARCHITECTURE.md").read_text())

    def test_a_step_edited_after_approval_fails_and_other_text_does_not(self):
        root = ready()
        doc = root / "ARCHITECTURE.md"
        doc.write_text(doc.read_text().replace("## Goal\n", "## Look back\nThe thin path was too thick.\n\n## Goal\n", 1))
        self.assertEqual(run("check", root), (0, ""))
        doc.write_text(doc.read_text().replace(">= 100", ">= 10"))
        self.assertIn("the design changed after it was approved", run("check", root)[1])


class Gate(unittest.TestCase):
    def test_a_draft_blocks_source_and_leaves_the_design_and_spikes_free(self):
        root = project()
        code, out = run("gate", root / "app.py")
        self.assertEqual(code, 1)
        self.assertIn("the design in ARCHITECTURE.md is not approved", out)
        self.assertEqual(run("gate", root / "ARCHITECTURE.md", root / "spike/try.py", root / "README.md"), (0, ""))

    def test_an_approved_design_opens_the_thin_path_boxes(self):
        root = ready()
        self.assertEqual(run("gate", root / "app.py", root / "feed.py", root / "book.py"), (0, ""))

    def test_after_item_one_only_the_next_item_and_finished_boxes_are_open(self):
        root = ready()
        finish(root, 1)
        code, out = run("gate", root / "book.py")
        self.assertEqual(code, 1)
        self.assertIn("box book is built next by item 3 (Batch appends), which waits on item 2. Open now: 2 (Reject bad quotes)", out)
        self.assertEqual(run("gate", root / "app.py", root / "feed.py", root / "tests/test_book.py"), (0, ""))

    def test_a_shell_edit_out_of_order_is_caught_by_the_repo_gate_and_by_check(self):
        root = ready()
        finish(root, 1)
        (root / "book.py").write_text('"""Appends rows in batches."""\n')
        self.assertIn("book.py changed out of order: box book is built next by item 3", run("gate", root)[1])
        self.assertIn("book.py changed out of order", run("check", root)[1])

    def test_the_done_marks_are_not_edited_by_hand(self):
        root = ready()
        code, out = run("gate", root / ".archmap/done.json")
        self.assertEqual(code, 1)
        self.assertIn("only `archmap done`, run by the user in their own terminal, writes .archmap/done.json", out)
        self.assertEqual(run("gate", root / ".archmap/tables/order.json"), (0, ""))

    def test_a_repo_outside_the_process_is_not_gated(self):
        root = repo({"a.py": ""}, "  a\n")
        self.assertEqual(run("gate", root / "a.py", root), (0, ""))


class Done(unittest.TestCase):
    def test_items_are_marked_in_order(self):
        root = ready()
        self.assertEqual(run("done", 2, root), (1, "item 2 waits on item 1: finish that first\n"))
        finish(root, 1)
        self.assertIn("Build order: 1 of 5 items done.\nOpen: 2. Reject bad quotes | boxes: app | test: `sh tests/run.sh bad_quote`", run("next", root)[1])

    def test_uncommitted_work_cannot_be_marked_done(self):
        root = ready()
        (root / "app.py").write_text(FILES["app.py"] + "X = 1\n")
        self.assertIn("commit your work before marking an item done; uncommitted: app.py", run("done", 1, root)[1])

    def test_committed_work_in_a_locked_box_cannot_be_marked_done(self):
        root = ready()
        finish(root, 1)
        (root / "book.py").write_text(FILES["book.py"] + "X = 1\n")
        commit(root)
        self.assertIn("book.py changed out of order: box book is built next by item 3", run("done", 2, root)[1])
        self.assertIn("Build order: 1 of 5", run("next", root)[1])

    def test_away_from_a_terminal_done_runs_the_checks_and_marks_nothing(self):
        root = ready()
        code, out = run("done", 1, root, tty=False)
        self.assertEqual(code, 0)
        self.assertIn("item 1 passes its checks and is not marked: the user marks it by running `archmap done 1` in their own terminal", out)
        self.assertIn("Build order: 0 of 5", run("next", root)[1])

    def test_a_failing_test_leaves_the_item_open(self):
        root = ready({"Build order": ORDER.replace("sh tests/run.sh normal", "echo boom; false")})
        code, out = run("done", 1, root)
        self.assertIn("item 1's test `echo boom; false` failed:\nboom", out)
        self.assertIn("Build order: 0 of 5", run("next", root)[1])

    def test_a_message_the_data_flow_does_not_draw_fails(self):
        root = ready(files={"tests/normal.jsonl": NORMAL + msg("", "book", "feed", "more")})
        self.assertIn("a test sent book → feed: more, an arrow the data flow lacks", run("done", 1, root)[1])

    def test_a_scenario_that_runs_out_of_the_drawn_order_fails(self):
        lines = NORMAL.splitlines(keepends=True)
        root = ready(files={"tests/normal.jsonl": "".join([lines[0], lines[2], lines[1], *lines[3:]])})
        self.assertIn("scenario `normal` step 2: the test ran app → book: row; the sequence diagram draws feed → app: quote", run("done", 1, root)[1])

    def test_a_move_outside_the_table_fails(self):
        root = ready(files={"tests/normal.jsonl": NORMAL + move("filled", "undo", "open")})
        self.assertIn("a test made the move filled --undo--> open, which table `order` lacks", run("done", 1, root)[1])

    def test_a_number_under_its_target_fails(self):
        root = ready(files={"tests/bench.jsonl": '{"number": "rows_per_s", "value": 50}\n'})
        finish(root, 1, 2, 3)
        self.assertIn("`rows_per_s` measured 50; the design requires >= 100", run("done", 4, root)[1])

    def test_a_box_may_be_missing_until_its_item_is_marked_done(self):
        design = DESIGN.replace("app,feed,book", "app,feed,book,report").replace("  app --> book\n", "  app --> book\n  report --> book\n")
        root = ready({"Design": design, "Build order": ORDER.replace("| book | |", "| book, report | |")})
        finish(root, 1, 2)
        self.assertIn("design has module report the code lacks", run("done", 3, root)[1])

    def test_the_last_item_runs_every_test_and_wants_every_arrow_exercised(self):
        root = ready({"Data flow": FLOW.replace("  app -.->", "  app -->|ack| feed\n  app -.->")})
        finish(root, 1, 2, 3, 4)
        code, out = run("done", 5, root)
        self.assertIn("item 3 (Batch appends): passed", out)
        self.assertIn("no test sent app → feed, an arrow the data flow draws", out)

    def test_the_last_item_wants_the_code_to_read_its_table(self):
        root = ready(files={"app.py": "import feed\nimport book\n"})
        finish(root, 1, 2, 3, 4)
        self.assertIn("no code reads .archmap/tables/order.json", run("done", 5, root)[1])

    def test_a_whole_build_passes_and_stays_checked(self):
        root = ready()
        finish(root, 1, 2, 3, 4, 5)
        self.assertEqual(run("check", root), (0, ""))
        self.assertIn("Build order: 5 of 5 items done.", run("next", root)[1])
        self.assertEqual(run("gate", root / "book.py"), (0, ""))


if __name__ == "__main__":
    unittest.main()
