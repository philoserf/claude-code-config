# /// script
# requires-python = ">=3.11"
# ///
"""Measure how often a skill's description fires on a set of prompts.

Usage:
  uv run --script trigger.py --skill DIR --evals FILE [--neighbors DIR] [--context FILE]
                             [--description TEXT] [--runs 3] [--model ID] [--timeout 60] [--out FILE]

--evals is a JSON list of {"query": str, "should_trigger": bool}. Each prompt goes to a
fresh `claude -p` in a throwaway project holding the skill under test (its real folder,
description swapped in when --description is given) beside --neighbors, the skills it
competes with, and --context as the project CLAUDE.md. A run counts as fired when the
first tool call is Skill naming the skill; any other first call or a plain answer counts
as not fired. A run that fails or times out is reported separately and left out of the score. The session is killed as the first tool call finishes
streaming, before any tool runs.

Runs go one at a time with REX_* and CLAUDECODE removed from the environment: parallel
sessions see each other's copies, and a Rex terminal's SessionStart hook makes every
session's first call `rex session rename`, either of which reads as zero.
"""

import argparse
import json
import os
import re
import select
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def frontmatter(text):
    m = re.match(r"---\n(.*?)\n---\n", text, re.DOTALL)
    if not m:
        sys.exit("trigger: SKILL.md has no frontmatter")
    return m


def build_project(args):
    root = Path(tempfile.mkdtemp(prefix="skill-trigger-"))
    skills = root / ".claude" / "skills"
    skills.mkdir(parents=True)
    src = Path(args.skill).resolve()
    text = (src / "SKILL.md").read_text()
    fm = frontmatter(text)
    name = re.search(r"^name:\s*(.+)$", fm.group(1), re.MULTILINE).group(1).strip()
    desc = (
        re.search(r"^description:\s*(.+)$", fm.group(1), re.MULTILINE).group(1).strip()
    )
    if args.neighbors:
        for d in sorted(Path(args.neighbors).iterdir()):
            if d.is_dir() and d.name != name and (d / "SKILL.md").exists():
                shutil.copytree(d, skills / d.name, symlinks=False)
    shutil.copytree(src, skills / name, symlinks=False)
    if args.description:
        desc = args.description
        lines = [
            ln for ln in fm.group(1).splitlines() if not ln.startswith("description:")
        ]
        lines.append("description: |-\n  " + desc.replace("\n", "\n  "))
        body = text[fm.end() :]
        (skills / name / "SKILL.md").write_text(
            "---\n" + "\n".join(lines) + "\n---\n" + body
        )
    if args.context:
        shutil.copy(Path(args.context).resolve(), root / "CLAUDE.md")
    return root, name, desc


def fired(query, name, root, model, timeout):
    """True if the first tool call is Skill naming the skill, False if the run
    answered or called another tool, None if the run failed or timed out."""
    env = {
        k: v
        for k, v in os.environ.items()
        if k != "CLAUDECODE" and not k.startswith("REX_")
    }
    cmd = [
        "claude",
        "-p",
        query,
        "--output-format",
        "stream-json",
        "--verbose",
        "--include-partial-messages",
    ]
    if model:
        cmd += ["--model", model]
    proc = subprocess.Popen(
        cmd, cwd=root, env=env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL
    )
    tool, buf, partial, start = None, "", "", time.time()
    try:
        while time.time() - start < timeout:
            if not select.select([proc.stdout], [], [], 1.0)[0]:
                if proc.poll() is not None:
                    return None  # exited before a result event
                continue
            chunk = os.read(proc.stdout.fileno(), 65536)
            if not chunk:
                return None  # stream ended before a result event
            buf += chunk.decode("utf-8", "replace")
            while "\n" in buf:
                line, buf = buf.split("\n", 1)
                try:
                    ev = json.loads(line)
                except json.JSONDecodeError:
                    continue
                if ev.get("type") == "result":
                    return None if ev.get("is_error") else False
                if ev.get("type") != "stream_event":
                    continue
                se = ev.get("event", {})
                kind = se.get("type")
                if (
                    kind == "content_block_start"
                    and se.get("content_block", {}).get("type") == "tool_use"
                ):
                    tool = se["content_block"].get("name")
                    if tool != "Skill":
                        return False
                elif kind == "content_block_delta" and tool:
                    partial += se.get("delta", {}).get("partial_json", "")
                elif kind == "content_block_stop" and tool:
                    try:
                        called = json.loads(partial).get("skill", "")
                    except json.JSONDecodeError:
                        called = partial
                    return called == name or called.endswith(":" + name)
                elif kind == "message_stop" and not tool:
                    return False
        return None  # timed out
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--skill", required=True)
    ap.add_argument("--evals", required=True)
    ap.add_argument("--neighbors")
    ap.add_argument("--context")
    ap.add_argument("--description")
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--model")
    ap.add_argument("--timeout", type=int, default=60)
    ap.add_argument("--out")
    args = ap.parse_args()
    evals = json.loads(Path(args.evals).read_text())
    root, name, desc = build_project(args)
    results = []
    failed_total = 0
    try:
        for e in evals:
            outcomes = [
                fired(e["query"], name, root, args.model, args.timeout)
                for _ in range(args.runs)
            ]
            failed = outcomes.count(None)
            failed_total += failed
            valid = args.runs - failed
            hits = outcomes.count(True)
            ok = valid > 0 and (hits / valid >= 0.5) == e["should_trigger"]
            results.append(
                {**e, "triggers": hits, "runs": valid, "failed": failed, "pass": ok}
            )
            mark = "ERR " if valid == 0 else ("ok  " if ok else "MISS")
            print(
                f"{mark} {hits}/{valid}{f' ({failed} failed)' if failed else ''} {'should ' if e['should_trigger'] else 'shouldn’t'}  {e['query'][:80]}",
                flush=True,
            )
    finally:
        shutil.rmtree(root, ignore_errors=True)
    passed = sum(r["pass"] for r in results)
    print(f"{passed}/{len(results)} passed")
    if failed_total:
        print(
            f"{failed_total} runs failed or timed out (claude -p exited early, reported an error, "
            f"or passed --timeout {args.timeout}s); they are left out of the score. "
            "Check `claude -p` by hand before trusting this result.",
            file=sys.stderr,
        )
    report = {
        "skill": name,
        "description": desc,
        "model": args.model,
        "passed": passed,
        "total": len(results),
        "results": results,
    }
    if args.out:
        Path(args.out).write_text(json.dumps(report, indent=2) + "\n")
    if failed_total:
        sys.exit(1)


if __name__ == "__main__":
    main()
