"""Created for project [[nix]]"""
import datetime
import fnmatch
import hashlib
import json
import operator
import os
import re
import subprocess
import time
from pathlib import Path

import archmap

STEPS = ["Goal", "Screens", "Data flow", "Data", "Design", "Behaviour", "Failures", "Deployment", "Scenarios", "Thin path", "Build order"]
REQUIRED = {"Goal", "Design", "Thin path", "Build order"}
LISTED = ["Screens", "Data", "Deployment"]
MARK = re.compile(r"^Process: 1[ \t]*$", re.M)
FENCE = re.compile(r"^```mermaid\n(.*?)^```", re.S | re.M)
NUMBER = re.compile(r"^(Number|Finish line): `([\w.-]+)` (<=|>=|<|>) (-?\d[\d.e-]*)", re.M)
OPS = {"<=": operator.le, ">=": operator.ge, "<": operator.lt, ">": operator.gt}
SEND = re.compile(r"^\s*([\w-]+)\s*--?(?:>>|>|x|\))[+-]?\s*([\w-]+)\s*:\s*(.+?)\s*$")
MOVE = re.compile(r"^\s*(\[\*\]|[\w-]+)\s*-->\s*(\[\*\]|[\w-]+)(?:\s*:\s*(.+?))?\s*$")
BRANCH = re.compile(r"([\w-]+)(?:\s*[\[({].*?[\])}]+)?\s*-->\s*\|\"?([^|\"]*)\"?\|\s*([\w-]+)")
ACTUAL = re.compile(r"^Actual: `(.+)`[ \t]*$", re.M)
GENERATED = re.compile(r"^Generated: `([^`]+)` by `([^`]+)` from `([^`]+)`", re.M)
NOT_APPROVED = (
    "the design in ARCHITECTURE.md is not approved, so no source file may change"
    " (ARCHITECTURE.md, spike/ and files that are not code stay free):"
    " finish the design steps and show the user, who runs `archmap approve`"
)


def sections(text):
    parts = re.split(r"^## +(.+?)[ \t]*$", text.split(archmap.BEGIN)[0], flags=re.M)
    return dict(zip(parts[1::2], parts[2::2]))


def process_hash(text):
    secs = sections(text)
    return hashlib.sha256("\n".join(f"## {s}\n{secs.get(s, '').strip()}" for s in STEPS).encode()).hexdigest()[:12]


def approved(text):
    m = re.search(r"^Design: approved \S+ ([0-9a-f]{12})$", text, re.M)
    return bool(m) and m.group(1) == process_hash(text)


def waived(body):
    return re.search(r"^Not needed: \S", body, re.M)


def live(secs, step):
    return bool(secs.get(step, "").strip()) and not waived(secs[step])


def chunks(body):
    parts = re.split(r"^### +(.+?)[ \t]*$", body, flags=re.M)
    return [("", parts[0])] + list(zip(parts[1::2], parts[2::2]))


def cells(line):
    return [c.strip().strip("`").replace("\\|", "|") for c in re.split(r"(?<!\\)\|", line.strip().strip("|"))]


def table(body):
    rows = [cells(line) for line in body.splitlines() if line.lstrip().startswith("|")]
    return [dict(zip([h.lower() for h in rows[0]], r)) for r in rows[2:]]


def build_order(secs):
    out = []
    for i, r in enumerate(table(secs.get("Build order", "")), 1):
        waits = [int(w) for w in re.findall(r"\d+", r.get("waits on", ""))] or ([i - 1] if i > 1 else [])
        boxes = re.findall(r"[\w-]+", r.get("boxes", ""))
        out.append({"n": i, "num": r.get("#", ""), "item": r.get("item", ""), "boxes": boxes, "waits": waits, "test": r.get("test", "")})
    return out


def load(path):
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return {}


def done_marks(root):
    return {int(k): v for k, v in load(root / ".archmap/done.json").items()}


def current(rows, marks):
    return [r for r in rows if r["n"] not in marks and all(w in marks for w in r["waits"])]


def unbuilt(text, root, also=()):
    marks = set(done_marks(root)) | set(also)
    return {b for r in build_order(sections(text)) if r["n"] not in marks for b in r["boxes"]}


def classed(lines, cls):
    found = set()
    for line in lines:
        found |= set(re.findall(r"([\w-]+):::%s\b" % cls, line))
        m = re.match(r"\s*class\s+([\w,-]+)\s+%s\b" % cls, line)
        if m:
            found |= set(m.group(1).split(","))
    return found


def flow(secs):
    block = FENCE.search(secs.get("Data flow", ""))
    if not live(secs, "Data flow") or not block:
        return None
    lines = block.group(1).splitlines()
    nodes, solid, dotted, external = archmap.parse_design(lines)
    return {"nodes": nodes, "edges": solid | dotted, "external": external, "stores": classed(lines, "store")}


def behaviour(secs):
    seqs, tables, bad = {}, {}, []
    for name, chunk in chunks(secs["Behaviour"]) if live(secs, "Behaviour") else []:
        for block in FENCE.findall(chunk):
            lines = block.splitlines()
            kind = (lines[0].split() or [""])[0] if lines else ""
            if not name:
                bad.append("a diagram under `## Behaviour` has no `### name` heading above it")
            elif kind == "sequenceDiagram":
                seqs[name] = [m.groups() for m in map(SEND.match, lines) if m]
            elif kind.startswith("stateDiagram"):
                tables[name] = sorted([a, on or "", b] for a, b, on in (m.groups() for m in map(MOVE.match, lines[1:]) if m))
            elif kind in ("graph", "flowchart"):
                tables[name] = sorted([a, on.strip(), b] for line in lines for a, on, b in BRANCH.findall(line))
            else:
                bad.append(f"`### {name}` under Behaviour is a {kind}: draw a sequenceDiagram, a stateDiagram-v2 or a flowchart")
    return seqs, tables, bad


def scenarios(secs):
    return re.findall(r"^\s*[*-] `([\w-]+)`", secs["Scenarios"], re.M) if live(secs, "Scenarios") else []


def fault_scenarios(secs):
    return [r.get("scenario", "") for r in table(secs["Failures"])] if live(secs, "Failures") else []


def numbers(secs):
    text = secs.get("Goal", "") + secs.get("Data flow", "")
    return {name: (op, float(value)) for _, name, op, value in NUMBER.findall(text)}


def facts(kind, lines):
    if kind == "flow":
        nodes, solid, dotted, _ = archmap.parse_design(lines)
        return nodes | {f"{a} --> {b}" for a, b in solid | dotted}
    if kind == "table":
        return {" | ".join(cells(line)) for line in lines if line.strip()}
    return {" ".join(line.split()) for line in lines if line.strip() and not line.lstrip().startswith("%%")}


def drawn(chunk):
    block = FENCE.search(chunk)
    if not block:
        return "table", facts("table", [line for line in chunk.splitlines() if line.lstrip().startswith("|")][2:])
    lines = block.group(1).splitlines()
    kind = "flow" if lines and lines[0].split()[:1] in (["graph"], ["flowchart"]) else "lines"
    return kind, facts(kind, lines if kind == "flow" else lines[1:])


def design_problems(text):
    secs, out = sections(text), []
    if [h for h in secs if h in STEPS] != [s for s in STEPS if s in secs]:
        out.append("the step headings are out of order; the order is " + ", ".join(STEPS))
    for step in STEPS:
        body = secs.get(step)
        if body is None or not body.strip():
            out.append(f"step `## {step}` is {'missing' if body is None else 'empty'}: write it, or one line `Not needed: <reason>`")
        elif waived(body) and step in REQUIRED:
            out.append(f"step `## {step}` cannot be written off")

    goal = secs.get("Goal", "")
    if not any(kind == "Finish line" for kind, *_ in NUMBER.findall(goal)):
        out.append("`## Goal` needs a line ``Finish line: `name` >= number`` (or <=, <, >) that a benchmark measures")
    out += [f"`## Goal` needs a line `{key}: ...`" for key in ("Non-goals", "Reuse") if not re.search(rf"^{key}: \S", goal, re.M)]

    block = archmap.design_block(text) or []
    cfg = archmap.config(block)
    nodes, _, _, external = archmap.parse_design(block)
    boxes = nodes - external
    if not re.search(r"^SOLID: \S", secs.get("Design", ""), re.M):
        out.append("`## Design` needs a line `SOLID: ...` saying which of the five principles apply here and why the others do not")
    langs = {box for _, names in cfg["lang"] for box in names}
    out += [f"box {b} has no language: add `%% archmap: lang=<language>:{b}` to the Design block" for b in sorted(boxes - langs)]
    known = set(archmap.EXT.values())
    out += [f"`lang={lang}:...` names no language archmap reads ({', '.join(sorted(known))})" for lang, _ in cfg["lang"] if set(lang.split("+")) - known]
    out += [f"the Design block sets no `{key}=`: state the limit that stands for one job per box" for key in ("max_lines", "max_deps") if not cfg[key]]
    out += [f"contract `{c}` names {i}, which is not a box in the Design" for c, impls in cfg["contract"] for i in impls if i not in boxes]

    f = flow(secs)
    if live(secs, "Data flow") and not f:
        out.append("`## Data flow` has no Mermaid flowchart")
    if f:
        out += [f"data flow box {n} is not a box in the Design" for n in sorted(f["nodes"] - f["external"] - f["stores"] - boxes)]
        for store in sorted(f["stores"]):
            writers = sorted({a for a, b in f["edges"] if b == store})
            if len(writers) != 1:
                out.append(f"store {store} has {len(writers)} writers ({', '.join(writers) or 'none'}): a store has exactly one")
        touching = {x for a, b in f["edges"] for x, y in ((a, b), (b, a)) if y in f["external"] and x not in f["external"]}
        if touching != set(cfg["boundary"]):
            out.append(
                f"the boxes that touch an outside system in the data flow are {', '.join(sorted(touching)) or 'none'},"
                f" and the Design block's `boundary=` lists {', '.join(sorted(cfg['boundary'])) or 'none'}"
            )

    seqs, _, bad = behaviour(secs)
    out += bad
    if f:
        out += [f"sequence `{n}` sends {a} → {b}, an arrow the data flow lacks" for n, msgs in sorted(seqs.items()) for a, b, _ in msgs if (a, b) not in f["edges"]]
    if live(secs, "Scenarios"):
        names = scenarios(secs)
        if len(names) < 3:
            out.append("`## Scenarios` needs three cases (normal, a failure, an odd one), each a list item with its name in backticks")
        out += [f"scenario `{n}` has no sequence diagram under `### {n}` in Behaviour" for n in names if n not in seqs]
    if live(secs, "Failures") and not all(fault_scenarios(secs) or [""]):
        out.append("`## Failures` needs a table whose every row names its fault-injection test in a `Scenario` column")
    for step in LISTED:
        parts = [(n, c) for n, c in chunks(secs[step]) if FENCE.search(c) or table(c)] if live(secs, step) else []
        if live(secs, step) and not parts:
            out.append(f"`## {step}` holds no diagram or table")
        out += [f"`## {step}` {n} has no ``Actual: `command` `` line: the command prints the same facts read from the code" for n, c in parts if not ACTUAL.search(c)]

    rows = build_order(secs)
    if live(secs, "Build order") and len(rows) < 3:
        out.append("`## Build order` needs a table with the columns #, Item, Boxes, Waits on, Test")
    elif rows:
        if [r["num"] for r in rows] != [str(r["n"]) for r in rows]:
            out.append("number the build order rows 1, 2, 3, ... in the `#` column")
        for r in rows:
            out += [f"build order item {r['n']} names box {b}, which the Design lacks" for b in r["boxes"] if b not in boxes]
            out += [f"build order item {r['n']} waits on item {w}, which is not above it" for w in r["waits"] if not 0 < w < r["n"]]
            out += [f"build order item {r['n']} has no test command"] * (not r["test"])
        starts = [r["item"].lower() for r in rows]
        if not starts[0].startswith("thin path"):
            out.append("build order item 1 must be `Thin path: ...`, the thinnest path that runs for real end to end")
        if not any(s.startswith("finish line") for s in starts):
            out.append("the build order needs an item `Finish line: ...` whose test measures the Goal's number")
        if not starts[-1].startswith("look back"):
            out.append("the last build order item must be `Look back`")
    return list(dict.fromkeys(out))


def generated(text, root, repo):
    for path, cmd, globs in GENERATED.findall(text.split(archmap.BEGIN)[0]):
        h = hashlib.sha256()
        for p in repo.paths:
            if any(fnmatch.fnmatch(p, g.strip()) for g in globs.split(",")) and (root / p).is_file():
                h.update(p.encode() + b"\0" + (root / p).read_bytes())
        yield path, cmd, h.hexdigest()[:12]


def code_problems(text, root, repo, final):
    secs, cfg, out = sections(text), repo.cfg, []
    rows, marks = build_order(secs), done_marks(root)
    final = final or bool(rows) and all(r["n"] in marks for r in rows)
    langs = {box: set(lang.split("+")) for lang, names in cfg["lang"] for box in names}
    for box, paths in sorted(repo.modules.items()):
        wrong = sorted(p for p in paths if box in langs and repo.lang[p] not in langs[box])
        if wrong:
            out.append(f"box {box} is drawn as {'+'.join(sorted(langs[box]))} and holds {wrong[0]}")
        size = {"max_lines": sum(repo.text[p].count("\n") for p in paths), "max_deps": sum(a == box for a, _ in repo.edges)}
        out += [f"box {box} is at {got} against the design's {key}={cfg[key][0]}: split it, in the design first" for key, got in size.items() if cfg[key] and got > int(cfg[key][0])]
    if cfg["guarded"]:
        names = "|".join(map(re.escape, cfg["guarded"]))
        pat = re.compile(r"^\s*(?:import|from|use|using|#\s*include|(?:const|let|var)\b.*\brequire)\b.*?\b(%s)\b" % names, re.M)
        for path, src in sorted(repo.text.items()):
            m = pat.search(src)
            if m and repo.module(path) not in cfg["boundary"]:
                out.append(f"{path} imports {m.group(1)}, which only the boundary boxes ({', '.join(cfg['boundary']) or 'none'}) may import")

    for name, moves in sorted(behaviour(secs)[1].items()):
        if load(root / ".archmap/tables" / f"{name}.json") != moves:
            out.append(f"table .archmap/tables/{name}.json is stale: run `archmap gen`")
        elif final and not any(f"tables/{name}.json" in src for src in repo.text.values()):
            out.append(f"no code reads .archmap/tables/{name}.json: the code runs from the table, so a move outside it fails")

    for step in LISTED:
        for name, chunk in chunks(secs[step]) if live(secs, step) else []:
            m = ACTUAL.search(chunk)
            if not m:
                continue
            kind, want = drawn(chunk)
            p = subprocess.run(m.group(1), shell=True, cwd=root, capture_output=True, text=True)
            where = f"`## {step}` {name}".strip()
            if p.returncode:
                out += [f"{where}: `{m.group(1)}` failed: {(p.stderr or p.stdout).strip()[-200:]}"] * bool(final)
                continue
            got = facts(kind, p.stdout.splitlines())
            out += [f"{where}: the code has `{x}`, which the design lacks" for x in sorted(got - want)]
            out += [f"{where}: the design has `{x}`, which the code lacks" for x in sorted(want - got) if final]

    if approved(text):
        out += order_problems(text, root, repo)
    seen = load(root / ".archmap/generated.json")
    out += [f"{path} is older than the code it is generated from: run `archmap gen`" for path, _, h in generated(text, root, repo) if seen.get(path) != h or not (root / path).exists()]
    return out


def gen(text, root, repo):
    for name, moves in behaviour(sections(text))[1].items():
        archmap.write(root / ".archmap/tables" / f"{name}.json", json.dumps(moves, indent=1) + "\n")
    seen = load(root / ".archmap/generated.json")
    for path, cmd, h in generated(text, root, repo):
        if seen.get(path) != h or not (root / path).exists():
            subprocess.run(cmd, shell=True, cwd=root, check=True)
            seen[path] = h
            archmap.write(root / ".archmap/generated.json", json.dumps(seen, indent=1, sort_keys=True) + "\n")


def gated(root, rel):
    parts = rel.split("/")
    if any(p.startswith(".") for p in parts) or parts[0] == "spike" or parts[-1] == "devenv.nix":
        return False
    stem, _, ext = parts[-1].rpartition(".")
    if stem:
        return ext in archmap.EXT
    try:
        with open(root / rel, "rb") as f:
            return f.read(2) == b"#!"
    except OSError:
        return False


def is_test(rel):
    parts = rel.split("/")
    stem, _, ext = parts[-1].rpartition(".")
    return bool(archmap.TEST_DIRS & set(parts[:-1]) or archmap.TEST_STEM.search(stem or ext))


def locked(text, root, rel, placer):
    if not gated(root, rel):
        return None
    if not approved(text):
        return NOT_APPROVED
    if is_test(rel):
        return None
    rows, marks = build_order(sections(text)), done_marks(root)
    box, open_now = placer.module(rel), current(rows, marks)
    mine = [r for r in rows if box in r["boxes"]]
    if not mine or all(r["n"] in marks for r in mine) or any(r in open_now for r in mine):
        return None
    nxt = next(r for r in mine if r["n"] not in marks)
    waits = ", ".join(str(w) for w in nxt["waits"] if w not in marks)
    now = "; ".join(f"{r['n']} ({r['item']})" for r in open_now) or "none"
    return (
        f"box {box} is built next by item {nxt['n']} ({nxt['item']}), which waits on item {waits}. Open now: {now}."
        " Work the build order in order; changing the order is a design change the user approves"
    )


def git(root, *args):
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    return subprocess.run(["git", "-C", str(root), *args], capture_output=True, text=True, env=env).stdout


def base(root):
    marks = done_marks(root)
    if marks:
        return max(marks.values(), key=lambda m: m["at"])["commit"]
    return git(root, "log", "-1", "--format=%H", "-G^Design: approved", "--", "ARCHITECTURE.md").strip() or "HEAD"


def order_problems(text, root, placer):
    names = git(root, "diff", "--name-only", base(root)).split("\n") + git(root, "ls-files", "--others", "--exclude-standard").split("\n")
    return [f"{p} changed out of order: {why}" for p in sorted(set(filter(None, names))) for why in [locked(text, root, p, placer)] if why]


MARKS_ONLY = "only `archmap done`, run by the user in their own terminal, writes .archmap/done.json"


def find_root(path):
    start = path if path.is_dir() else path.parent
    return next((p for p in [start, *start.parents] if (p / "ARCHITECTURE.md").exists()), None)


def gate(paths):
    out = []
    for raw in paths:
        path = Path(raw).resolve()
        root = find_root(path)
        text = (root / "ARCHITECTURE.md").read_text() if root else ""
        if not MARK.search(text):
            continue
        placer = archmap.Repo(root, archmap.config(archmap.design_block(text)), paths=[])
        if path.is_dir():
            out += order_problems(text, root, placer)
        else:
            rel = path.relative_to(root).as_posix()
            why = MARKS_ONLY if rel == ".archmap/done.json" else locked(text, root, rel, placer)
            out += [f"{raw}: {why}"] * bool(why)
    return out


def status(text, root):
    if not MARK.search(text):
        return "ARCHITECTURE.md carries no `Process: 1` line, so the design process does not gate this repo."
    if not approved(text):
        return "Design not approved: " + NOT_APPROVED + "."
    rows, marks = build_order(sections(text)), done_marks(root)
    lines = [f"Build order: {len(marks)} of {len(rows)} items done."]
    lines += [f"Open: {r['n']}. {r['item']} | boxes: {', '.join(r['boxes']) or 'none'} | test: `{r['test']}`" for r in current(rows, marks)]
    return "\n".join(lines + ["Commit an item's work, then `archmap done <n>` runs its test and the checks; the user's run of it in their own terminal is what marks the item done."] * (len(marks) < len(rows)))


def trace_problems(text, recs, final):
    secs, out = sections(text), []
    f, (seqs, tables, _), limits = flow(secs), behaviour(secs), numbers(secs)
    faults = fault_scenarios(secs)
    for r in recs:
        if "msg" in r and f and (r["from"], r["to"]) not in f["edges"]:
            out.append(f"a test sent {r['from']} → {r['to']}: {r['msg']}, an arrow the data flow lacks")
        elif "table" in r and [r["from"], r["on"], r["to"]] not in tables.get(r["table"], []):
            out.append(f"a test made the move {r['from']} --{r['on']}--> {r['to']}, which table `{r['table']}` lacks")
        elif "number" in r and r["number"] not in limits:
            out.append(f"a test measured `{r['number']}`, a number the design does not state")
        elif "number" in r and not OPS[limits[r["number"]][0]](r["value"], limits[r["number"]][1]):
            op, want = limits[r["number"]]
            out.append(f"`{r['number']}` measured {r['value']}; the design requires {op} {want:g}")
    ran = dict.fromkeys(r["scenario"] for r in recs if r.get("scenario"))
    for name in ran:
        got = list(dict.fromkeys((r["from"], r["to"], r["msg"]) for r in recs if r.get("scenario") == name and "msg" in r))
        want = list(dict.fromkeys(seqs.get(name, [])))
        if name not in seqs and name not in faults:
            out.append(f"a test ran scenario `{name}`, which no diagram names")
        elif name in seqs and got != want:
            i = next((i for i, (g, w) in enumerate(zip(got, want)) if g != w), min(len(got), len(want)))
            show = lambda m: "%s → %s: %s" % m[i] if i < len(m) else "nothing"  # noqa: E731
            out.append(f"scenario `{name}` step {i + 1}: the test ran {show(got)}; the sequence diagram draws {show(want)}")
    if final:
        sent = {(r["from"], r["to"]) for r in recs if "msg" in r}
        out += [f"no test sent {a} → {b}, an arrow the data flow draws" for a, b in sorted(f["edges"] - sent)] if f else []
        out += [f"no test ran scenario `{n}`" for n in dict.fromkeys(scenarios(secs) + faults) if n not in ran]
        moved = {(r["table"], r["from"], r["on"], r["to"]) for r in recs if "table" in r}
        out += [f"no test made the move {a} --{on}--> {b} of table `{t}`" for t, moves in sorted(tables.items()) for a, on, b in moves if (t, a, on, b) not in moved]
        out += [f"no test measured the number `{n}`" for n in limits if n not in {r.get("number") for r in recs}]
        tested = {(r["contract"], r["impl"]) for r in recs if "contract" in r}
        cfg = archmap.config(archmap.design_block(text))
        out += [f"contract `{c}` never ran against {i}" for c, impls in cfg["contract"] for i in impls if (c, i) not in tested]
    return list(dict.fromkeys(out))


def run_row(root, row):
    path = root / ".archmap/trace" / f"{row['n']}.jsonl"
    archmap.write(path, "")
    if not (root / ".archmap/.gitignore").exists():
        archmap.write(root / ".archmap/.gitignore", "trace/\n")
    start = time.time()
    p = subprocess.run(row["test"], shell=True, cwd=root, env={**os.environ, "ARCHMAP_TRACE": str(path)}, capture_output=True, text=True)
    print(f"item {row['n']} ({row['item']}): {'FAILED' if p.returncode else 'passed'} in {time.time() - start:.1f}s", flush=True)
    tail = "\n".join((p.stdout + p.stderr).splitlines()[-15:])
    recs = [json.loads(line) for line in path.read_text().splitlines() if line.strip()]
    return [f"item {row['n']}'s test `{row['test']}` failed:\n{tail}"] * bool(p.returncode), recs


def verify(root, text):
    out, recs = [], []
    for row in build_order(sections(text)):
        bad, got = run_row(root, row)
        out += bad
        recs += got
    return out + trace_problems(text, recs, True) + archmap.check(root, final=True)


def done(root, text, n, mark=True):
    rows, marks = build_order(sections(text)), done_marks(root)
    if not approved(text):
        return ["the design is not approved, so no item can be marked done"]
    if not 0 < n <= len(rows):
        return [f"the build order has no item {n}"]
    waits = [str(w) for w in rows[n - 1]["waits"] if w not in marks]
    if waits:
        return [f"item {n} waits on item {', '.join(waits)}: finish that first"]
    dirty = sorted(line[3:] for line in git(root, "status", "--porcelain", "-uall").splitlines() if gated(root, line[3:]))
    if dirty:
        return [f"commit your work before marking an item done; uncommitted: {', '.join(dirty[:5])}"]
    if n == len(rows):
        out = verify(root, text)
    else:
        out, recs = run_row(root, rows[n - 1])
        out += trace_problems(text, recs, False) + archmap.check(root, also=[n])
    if mark and not out:
        marks[n] = {"at": time.time(), "date": str(datetime.date.today()), "commit": git(root, "rev-parse", "HEAD").strip()}
        archmap.write(root / ".archmap/done.json", json.dumps({str(k): marks[k] for k in sorted(marks)}, indent=1) + "\n")
    return out
