---
name: repro
description: Reproduce a bug, find its cause, fix it, and prove the fix. Use when the user reports a bug, pastes an error, or says something is broken, before changing any code.
---

# Repro

Never fix a bug you have not reproduced. A guessed fix is worse than no fix: it hides the bug and adds a change nobody can justify.

1. State the bug as a claim you can check: "with input or state A, it does B, but it should do C". If A, B, or C is unclear, ask before going on.
2. Reproduce it as close to real use as is cheap, in this order:
   - a script that calls the real code, kept in the session scratchpad
   - a failing test
   - the running app, through the `run` skill, with any long-running process in a named Rex tab rather than a background Bash command

   Paste the output that shows the failure.

3. If it does not reproduce, add logging once to narrow it down. If it still does not reproduce, remove the logging, report what you tried, and stop. Do not fix it.
4. Find the cause, not the symptom. Name the `file:line` where the behavior goes wrong. The cause must explain the whole reproduction; if it explains only part, keep looking. Label anything you could not observe as a guess.
5. If the repo has tests near the affected code, turn the reproduction into a failing test in that framework, following the `tdd` skill's rules for a good test. Run it and confirm it fails for the bug, not for a setup error. With no tests nearby, keep the script in the scratchpad and do not add a test setup.
6. Fix it with the smallest change. Never weaken, skip, or edit an existing test to make it pass.
7. Verify: the new test passes, the original reproduction now gives C, and the repo's `task` gate passes.
8. Report:
   - the claim
   - the reproduction output, before and after
   - the cause, with `file:line`
   - the fix
   - each check that ran and its result

## Do not use when

- The cause is already known and the work is the regression test and fix — use `tdd`
- Sorting a backlog of reported issues — use `triage`
- The "bug" is a design question with no wrong behavior to observe — use `prototype` or `grilling`
