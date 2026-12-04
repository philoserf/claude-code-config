# /// script
# requires-python = ">=3.11"
# ///
"""Match each run of an iteration to its subagent transcript; write timing and check the fence.

Usage: uv run --script collect.py <iteration-dir> [--tasks DIR ...]

Each run's brief names its save path, <iteration>/<eval>/<config>/run-K/response.md,
so the transcript whose first message contains that path is the run's. Transcripts
are the sessions' tasks/*.output files, found under /private/tmp/claude-<uid>/ unless
--tasks names the folders. For every run found, writes timing.json (total_tokens from
the last reply's usage, duration_ms from first to last timestamp). For every
without_skill run, fails the fence when any tool call named a skills/ folder or
reached into a .claude folder (where skills live), or used the Skill tool. Exits 1 on a breached fence or a run with no transcript.
"""

import argparse
import json
import os
import sys
from datetime import datetime
from pathlib import Path


def records(path):
    for line in path.read_text(errors="replace").splitlines():
        try:
            r = json.loads(line)
        except json.JSONDecodeError:
            continue
        if isinstance(r, dict):
            yield r


def first_text(path):
    for r in records(path):
        if r.get("type") == "user":
            c = r.get("message", {}).get("content")
            return c if isinstance(c, str) else json.dumps(c)
    return ""


def stamp(s):
    return datetime.fromisoformat(s)


def measure(path):
    stamps, usage, breaches = [], None, []
    for r in records(path):
        if r.get("timestamp"):
            stamps.append(stamp(r["timestamp"]))
        if r.get("type") != "assistant":
            continue
        msg = r.get("message", {})
        usage = msg.get("usage") or usage
        for c in msg.get("content") or []:
            if c.get("type") != "tool_use":
                continue
            arg = json.dumps(c.get("input", {}))
            if c.get("name") == "Skill" or "/skills" in arg or ".claude" in arg:
                breaches.append(f"{c.get('name')} {arg[:100]}")
    tokens = (
        sum(
            usage.get(k, 0)
            for k in (
                "input_tokens",
                "cache_creation_input_tokens",
                "cache_read_input_tokens",
                "output_tokens",
            )
        )
        if usage
        else 0
    )
    ms = int((max(stamps) - min(stamps)).total_seconds() * 1000) if stamps else 0
    return tokens, ms, breaches


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("iteration")
    ap.add_argument("--tasks", nargs="*")
    args = ap.parse_args()
    it = Path(args.iteration).resolve()
    dirs = (
        [Path(d) for d in args.tasks]
        if args.tasks
        else list(Path(f"/private/tmp/claude-{os.getuid()}").glob("*/*/tasks"))
    )
    briefs = {p: first_text(p) for d in dirs for p in d.glob("*.output")}
    bad = 0
    for run in sorted(it.glob("*/*/run-*")):
        key = str(run / "response.md")
        found = [p for p, brief in briefs.items() if key in brief]
        rel = run.relative_to(it)
        if not found:
            print(f"{rel}  no transcript")
            bad += 1
            continue
        tokens, ms, breaches = measure(max(found, key=lambda p: p.stat().st_mtime))
        (run / "timing.json").write_text(
            json.dumps({"total_tokens": tokens, "duration_ms": ms}) + "\n"
        )
        fence = ""
        if run.parent.name == "without_skill":
            fence = "fence ok" if not breaches else f"FENCE BREACHED: {breaches[0]}"
            bad += bool(breaches)
        print(f"{rel}  {tokens:,} tokens  {ms / 1000:.0f}s  {fence}")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
