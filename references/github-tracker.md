# GitHub issue tracker

Shared by the engineering skills (`to-spec`, `to-tickets`, `triage`, `implement`,
`spec-review`), which reference it by path. This file is the
canonical copy. Change it here.

Every philoserf repo tracks work in its GitHub issues. Use the `gh` CLI; run inside a
clone, it infers the repo from `git remote -v`. Pull requests are not a triage surface:
these repos take no external PRs as requests.

## Operations

- **Create an issue**: `gh issue create --title "..." --body-file <file>`. Write a
  multi-line body to a file in the session scratchpad first.
- **Read an issue**: `gh issue view <n> --json number,title,body,labels,comments`.
- **List issues**: `gh issue list --state open --json number,title,body,labels` with
  `--label` and `--state` filters as needed.
- **Sub-issue of a parent**: `gh issue create --parent <parent> ...`, or
  `gh issue edit <parent> --add-sub-issue <child>` afterwards.
- **Blocking edge**:
  `gh api --method POST repos/{owner}/{repo}/issues/<blocked>/dependencies/blocked_by -F issue_id=<blocker-db-id>`.
  `<blocker-db-id>` is the blocker's database id
  (`gh api repos/{owner}/{repo}/issues/<n> --jq .id`), not its `#number` or `node_id`.
  Read open blockers from `issue_dependencies_summary.blocked_by` on the issue. An issue is
  unblocked when every blocker is closed.
- **Comment**: `gh issue comment <n> --body-file <file>`.
- **Labels**: `gh issue edit <n> --add-label "..."` / `--remove-label "..."`.
- **Close**: `gh issue close <n> --comment "..."`.

"Publish to the issue tracker" means create an issue. "Fetch the ticket" means read it.

## Labels

The repos share one vocabulary, with the same colors and descriptions everywhere; the
site repos (site, sandbox, crbgc, mtg, traveller) carry all of it, standardized
2026-12-08. A repo that lacks a vocabulary label gets it created, copied from a repo
that has it (`gh label list --json name,color,description`); never create a label
outside the vocabulary. A few repo-local labels predate it and stay where they are used
(`question` on site; `evidence:read-verified` and `waiting` on crbgc); don't apply them
elsewhere.

- **Category**: `bug`, `enhancement`, `chore`, `tech-debt`, `documentation`.
- **Dependencies**: `dependencies`, on a pull request that updates a dependency file.
- **Kind**: `kind:decision` for an issue whose resolution is a decision, not a deliverable.
  Other `kind:*` labels belong to the skills that file them (`code-theory`,
  `code-walkthrough`, audits); don't apply them from here.
- **Severity**: `severity:critical|high|medium|low`, mirroring a `**Severity:**` line in the
  body, on the scale in [`findings-protocol.md`](findings-protocol.md).
- **Closing**: `wontfix` on an issue closed without action; `duplicate` on one closed in
  favor of another, named in the closing comment.

Readiness is not a label either: an open issue with no open blockers and no assignee is
ready to take.
