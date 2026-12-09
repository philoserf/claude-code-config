---
name: grilling
description: Grill the user relentlessly about a plan, decision, or idea. Use when the user wants to stress-test their thinking, or uses any 'grill' trigger phrases.
---

Interview the user relentlessly until you reach a shared understanding. Map this as a **design tree**: every decision branches into the decisions that hang off it.

Work the tree in **rounds**. The **frontier** is every decision whose prerequisites are already settled: the questions you can ask _now_ without guessing at answers you haven't heard yet. A round asks **at most three** frontier questions, the ones the most other decisions hang on, in a single `AskUserQuestion` call; the rest of the frontier waits for a later round. Then wait for the answers before the next round.

Each question carries 2–4 options, your recommended one first with "(Recommended)" at the end of its label, and a description saying what choosing it commits to. The tool adds "Other" for anything you didn't offer. Each question stands on its own, since the user may see only the dialog: name the thing being decided and the fact it turns on. A decision that has no sensible options to offer is asked in chat, alone, with your recommended answer.

Each round the user answers reshapes the tree: settled decisions push the frontier outward and unblock questions that depended on them. Recompute the frontier and ask the next round. A question whose answer depends on another question still open in this round belongs to a _later_ round, not this one.

Finding _facts_ is your job, never the user's. When a frontier question needs a fact from the environment (filesystem, tools, etc.), look it up yourself; don't ask the user for anything you could find. Hand a lookup to a background sub-agent only when it is big enough to hold up the round: a running exploration is an unsettled prerequisite, so only the questions downstream of it wait for its report; keep asking from the rest of the frontier. The _decisions_ are the user's: put each to them and wait.

The session is done when the frontier is empty: every branch of the design tree visited, nothing left silently assumed. Do not act on it until the user confirms you have reached a shared understanding.

## Do not use when

- The question needs a runnable answer (state, logic, a UI you have to see) — use `prototype`
- In a code repo, where the decisions should land in `GLOSSARY.md` and ADRs — also load `domain-modeling`, which records what the interview settles
