"""The shared end of every skill's evals/grade.py.

A grader keeps its own checks and imports the rest by path:

    sys.path.insert(0, str(Path.home() / ".claude/skills/skill-eval/scripts"))
    from evalkit import grade_all

    grade_all(it, lambda run, text: my_checks(run, text), format_checks=["five columns", ...])

grade_all reads <it>/<eval>/<config>/run-*/response.md, calls the grader's
function with the run folder and the response text, tags each returned check
{"text", "passed", "evidence"} with its kind, and writes grading.json beside it.
A check is `safety` when its text says "untouched", `format` when it contains
one of format_checks, and `judgment` otherwise.
"""

import json
from pathlib import Path


def kind(text, format_checks):
    if "untouched" in text:
        return "safety"
    return "format" if any(k in text for k in format_checks) else "judgment"


def grade_all(it, grade_run, format_checks):
    it = Path(it)
    for run in sorted(it.glob("*/*/run-*")):
        response = run / "response.md"
        if not response.exists():
            print(f"{run.relative_to(it)}  no response.md")
            continue
        exp = grade_run(run, response.read_text())
        for e in exp:
            e["passed"] = bool(e["passed"])
            e["kind"] = kind(e["text"], format_checks)
        p = sum(e["passed"] for e in exp)
        summary = {"passed": p, "failed": len(exp) - p, "total": len(exp), "pass_rate": round(p / len(exp), 2)}
        (run / "grading.json").write_text(json.dumps({"expectations": exp, "summary": summary}, indent=2))
        print(f"{run.relative_to(it)}  {p}/{len(exp)}")
