---
name: assisted-log
description: "Writes a concise summary of the period's assisted work, from this session and the day's git logs, into today's daily journal under ### Assisted. Use only when the user asks to log the session, summarize it for the daily note, or invokes /assisted-log. Never offer it."
argument-hint: "[morning | afternoon | evening] - which part of the day; defaults to the current time"
allowed-tools: ["Bash", "Read", "Edit"]
---

# Assisted log

Summarize what was done with Claude in this period—this session and any other—into today's daily journal, as one paragraph under `### Assisted`. The user writes their own log under `## Notes`. This section is the record of the assisted work beside it, in the same terse register.

Run only when asked. Never offer it at a stopping point ([[feedback-colog-work-to-daily-note]]).

## Steps

1. **Check the date and time.** Run `date '+%F %H'`. The note is `journals/YYYY-MM-DD.md`. The period is the argument if given; otherwise it is when most of the session's work happened, not when the log runs—before 12 is `morning`, 12–17 is `afternoon`, and after that is `evening`. A morning session logged at 12:05 is still `morning`. The journal day runs until Mark sleeps and wakes, not until midnight: work after midnight before he has slept goes in the previous day's note as `evening`. If it is the small hours and you can't tell, ask.

2. **Get the note.** Run `obsidian vault=notes periodic-notes:create date=YYYY-MM-DD` and use the path it prints. Never create a journal any other way. If the command prints `error:` or Obsidian is not running, stop and report it.

3. **Draft the paragraph** from the period's actual record: this session's tool results, plus the commits since the period began in every repo touched today (`git -C <repo> log --since`; `dot log` for dotfiles), PRs, and files written. Other sessions' work counts. If this session did nothing, the logs are the record; never decline for that reason. One paragraph starting with `<period>: `, **25–60 words however long the session**. Write one short clause per outcome, joined by semicolons:
   - Name what shipped or changed, with its identifier: release, issue or PR number, short SHA, note title (plain, no wikilinks or paths).
   - Add a count only when it is the point ("moved 48").
   - When one outcome came out of another, join them in one clause that names the source ("Essay Architecture overview noted, and its patterns adapted into the editor skill"); listed apart, they read as unrelated.

   Leave out how it was done, how it was checked, causes, and anything the identifier already says. If an outcome needs a sentence to explain, it is too much detail; drop to its name. Record only what was done, never what is left or next. No headings, bullets, checkboxes, or commentary on the work. American spelling, unspaced em dashes; label a guess as one.

   ```text
   morning: dusk v5.3.0 released—JSON night on every band (#136), Meeus claim corrected (#138); Sky skill simplified (`a752675`); Reminders reachable via `osascript`; Writing ideas (48) and Reading list (23) moved to Reminders.
   ```

4. **Place it.** Read the note.
   - `### Assisted` goes at the end of `## Notes`, after the user's own lines, before the next `## ` heading. Create it there if it is missing. The note holds one `### Assisted`: if it has two, merge them into one first.
   - The section holds one paragraph per period, whichever session wrote it. If one exists for this period, yours or another session's, rewrite it to cover the earlier and new work together within the same 25–60 words. Otherwise add the new paragraph after the existing ones, separated by a blank line.
   - Never touch the user's lines, `## Sky`, `## Review`, or `## Index`.

   Edit the note in place. Never rewrite the whole file.

5. **Report** the paragraph as written and the note's path. Say nothing else.

## Do not use when

- The summary is for a pull request — use `pr`
