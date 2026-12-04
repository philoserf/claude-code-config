# /// script
# requires-python = ">=3.11"
# ///
"""Summarize one iteration of graded skill-eval runs.

Usage: uv run --script summarize.py <iteration-dir>

Reads <iteration-dir>/<eval>/<config>/run-*/grading.json (written by the skill's
evals/grade.py, each check tagged judgment, format, or safety) and timing.json
where present. Prints, per eval and config, the mean pass rate of each kind
across runs, the spread of the judgment score, and mean tokens and seconds; then
the same per config across all evals. Writes the table to <iteration-dir>/summary.md.
"""

import json
import statistics as st
import sys
from collections import defaultdict
from pathlib import Path

it = Path(sys.argv[1])
KINDS = ("judgment", "format", "safety")
cells = defaultdict(lambda: {k: [] for k in (*KINDS, "tokens", "seconds")})

for g in sorted(it.glob("*/*/run-*/grading.json")):
    run = g.parent
    ev, cfg = run.parent.parent.name, run.parent.name
    exp = json.loads(g.read_text())["expectations"]
    for key in ((ev, cfg), ("ALL", cfg)):
        c = cells[key]
        for k in KINDS:
            mine = [e["passed"] for e in exp if e.get("kind", "judgment") == k]
            if mine:
                c[k].append(sum(mine) / len(mine))
        t = run / "timing.json"
        if t.exists():
            tj = json.loads(t.read_text())
            c["tokens"].append(tj.get("total_tokens", 0))
            c["seconds"].append(tj.get("duration_ms", 0) / 1000)


def pct(xs):
    return f"{st.mean(xs):.0%}" if xs else "—"


def spread(xs):
    return f"±{st.stdev(xs):.0%}" if len(xs) > 1 else ""


def mean(xs, fmt):
    return fmt.format(st.mean(xs)) if xs else "—"


rows = ["| eval | config | runs | judgment | format | safety | tokens | seconds |", "|---|---|---|---|---|---|---|---|"]
for (ev, cfg), c in sorted(cells.items(), key=lambda kv: (kv[0][0] == "ALL", kv[0])):
    runs = max(len(c[k]) for k in KINDS)
    rows.append(
        f"| {ev} | {cfg} | {runs} | {pct(c['judgment'])} {spread(c['judgment'])} | {pct(c['format'])} | {pct(c['safety'])} "
        f"| {mean(c['tokens'], '{:,.0f}')} | {mean(c['seconds'], '{:.0f}')} |"
    )
table = "\n".join(rows)
print(table)
(it / "summary.md").write_text(table + "\n")
