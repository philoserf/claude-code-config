---
effort: xhigh
argument-hint: "[scope or focus]"
allowed-tools:
  - Read
  - Bash
  - Glob
  - Write
  - Edit
description: Reads source code and produces a linear walkthrough document. Use when explaining how code works, creating walkthroughs, onboarding to a project, or giving a code tour. Writes `WALKTHROUGH.md`, and files any stale or inexplicable code it hits as GitHub issues.
---

Read the source and produce a linear walkthrough that explains how the code works in detail. Write it to `WALKTHROUGH.md`, placed as [findings-protocol.md](../../references/findings-protocol.md#standing-documents) says.

## Workflow

1. **Scope** — If a scope/focus argument is given, limit source reading and coverage to that area.
2. **Write** — If `WALKTHROUGH.md` already exists, ask the user before replacing it wholesale, because hand-written prose is lost in the rewrite. Don't ask when the user's request, a release pass, or an unversioned site (the list in `~/source/philoserf/CLAUDE.md`) already calls for regenerating it, or when a release pass only extends it. Then alternate commentary and snippets, starting from the entry points and following the call chain.
3. **File what you found** — see [Findings](#findings). Do not close the document with an index of findings: the walkthrough ends with its last section, and the findings live in the issues. Where the prose cites one, use its number — `WALKTHROUGH.md` is a standing document and cites only durable references. When reporting, point the user at the file and list the issues you filed by number.

## Findings

Tracing code end to end surfaces things a reader of the finished walkthrough should not have to rediscover. File them as GitHub issues following [findings-protocol.md](../../references/findings-protocol.md) — the canonical copy shared with `code-theory` — with `**Source:** code-walkthrough`. What qualifies:

- **Prose in an existing `WALKTHROUGH.md` that the code no longer supports.** Nothing checks this document — a rename or a deletion leaves the narrative describing something that is gone, and it stays that way until a reader trips over it. You are reading the source and the prose side by side, which almost nobody else does, so this is the finding this skill is best placed to catch. Verify each claim against the code and cite both sides.
- **Code that resists linear explanation.** Where the narrative had to jump, backtrack, or ask the reader to hold two things in mind at once, the call chain is telling you something about the structure. Say where the order broke down.
- **Paths reachable from no entry point**, and branches you could not construct an input for.

Uncertainty is not a finding — if you could not follow something, say so in the walkthrough itself. File only what you can name and locate.

## Walkthrough structure

1. **Overview** — What the project does, key technologies, entry points
2. **Architecture** — Directory layout, module boundaries, data flow
3. **Core walkthrough** — Step through the code linearly, starting from entry points and following the call chain through modules

## Snippet selection

Show the most important 5–20 lines per concept. Prefer function signatures, key logic, and configuration over boilerplate. Every snippet should earn its place — if it doesn't clarify the narrative, cut it.

**Quote structure, not content that rotates.** A curated list (featured posts, a changelog's newest entry, a list of examples) changes whenever an editor changes it, and a verbatim snippet of it breaks the release gate's snippet check with no code having moved. Quote the code that consumes the list, or the key that holds it with every entry elided as `...`, and describe the list in prose.

Read the source, then quote the lines you want into a language-tagged fence. **Label every block with its file and the symbol it came from**, so a reader can find it and a later pass can check it:

````markdown
`src/config.py` — `load_config`

```python
def load_config(path: str = "config.yaml") -> Config:
    ...
    for field in REQUIRED_FIELDS:
        if field not in raw:
            raise ConfigError(f"missing required field: {field}")
```
````

**Name a file and a symbol, never a line range.** `src/config.py` — `load_config` still points at the function after an unrelated edit above it; `src/config.py:120-135` points wherever those lines drifted to, and nothing in this repo will tell you it drifted. An elided middle is fine — mark it with a line holding only `...`, since the snippet check reads an inline `...` as quoted text — but never paste lines you have not read, and never adjust a quote to read better than the source does.

Where actually running something illuminates the code better than quoting it — driving a state machine through its phases, printing a scoring truth table, showing what a parser does with a hostile input — run it while authoring and paste the result as a clearly labelled transcript. Say it is a transcript of a command you ran, not a live block; nothing re-runs it.

Markdown in most repos is auto-formatted (`bun fmt`, or prettier where a repo still uses it), and the formatter may rewrite fenced blocks. Check every snippet against its source after the formatter has run, not before — each must still be a verbatim substring. The check ignores whitespace, so only a change to the text itself matters. Where the formatter makes one, don't hand-edit the snippet back, since the next format run changes it again: quote different lines, or elide the part it rewrites.

The check is the release gate's own: `~/.claude/skills/release-gate/scripts/check-snippets.sh <path-to-WALKTHROUGH.md>` lists each snippet not found and exits 0 when every labelled snippet matches. The walkthrough is done when it exits 0.

## Do not use when

- The user just wants an explanation in conversation — a walkthrough produces a `WALKTHROUGH.md` file in the repo; don't create an artifact for a chat-only "explain this" request
- Reviewing code for bugs or design issues — use `/code-review`
- Explaining why the system is shaped as it is, rather than how it runs — use `code-theory`
- The ask is how the system should be restructured — use `codebase-design`
- Auditing harness customizations, or trimming CLAUDE.md — use `/doctor`
