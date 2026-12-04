#!/usr/bin/env bash
# Claude Code status line — mirrors ~/.config/starship.toml
# Hostname over SSH only (dim green) + directory (repo-relative truncation,
# cyan) + git branch (yellow) +
# git status (compact symbols, red) + prompt cache only when cold, degraded, or
# missed + context used
# (dim, yellow at 50%, red at 80%) + rate limits from 50% used (yellow, red at
# 80%) + cost of this prompt and the session (dim) + model display name without
# its parenthetical

input=$(cat)
# `//` only falls through on null/false, and `jq -r` prints a missing key as the
# four-character string "null" -- which would render as a directory named null.
cwd=$(echo "$input" | jq -r '.workspace.current_dir // .cwd // empty')
[ -z "$cwd" ] && cwd="$PWD"
model=$(echo "$input" | jq -r '.model.display_name // empty')

trunc_len=3

# --- Directory: last N components, truncated to repo root when in a repo
repo_root=$(git -C "$cwd" --no-optional-locks rev-parse --show-toplevel 2>/dev/null)

if [ -n "$repo_root" ]; then
  repo_name=$(basename "$repo_root")
  rel=$(git -C "$cwd" --no-optional-locks rev-parse --show-prefix 2>/dev/null)
  rel=${rel%/}
  if [ -n "$rel" ]; then
    full_path="$repo_name/$rel"
  else
    full_path="$repo_name"
  fi
else
  # shellcheck disable=SC2088  # a literal ~ for display, not a path to expand
  case "$cwd" in
    "$HOME") full_path="~" ;;
    "$HOME"/*) full_path="~/${cwd#"$HOME"/}" ;;
    *) full_path="$cwd" ;;
  esac
fi

dir=$(printf '%s' "$full_path" | awk -F/ -v n="$trunc_len" '{
  count = NF
  start = (count > n) ? count - n + 1 : 1
  out = ""
  for (i = start; i <= count; i++) out = out (out == "" ? "" : "/") $i
  print out
}')

line=$(printf '\033[1;36m%s\033[0m' "$dir")

# --- Hostname: SSH sessions only, like starship's default -----------------
if [ -n "$SSH_CONNECTION" ]; then
  line="$(printf '\033[2;32m%s\033[0m' "$(hostname -s)") $line"
fi

# --- Git branch (yellow) --------------------------------------------------
if [ -n "$repo_root" ]; then
  branch=$(git -C "$cwd" --no-optional-locks symbolic-ref --short HEAD 2>/dev/null)
  [ -z "$branch" ] && branch=$(git -C "$cwd" --no-optional-locks rev-parse --short HEAD 2>/dev/null)

  if [ -n "$branch" ]; then
    line="$line $(printf '\033[33m%s\033[0m' "$branch")"
  fi

  # --- Git status: compact symbols (starship defaults), bold red ---------
  porcelain=$(git -C "$cwd" --no-optional-locks status --porcelain 2>/dev/null)
  # An unmerged path is its own category: starship counts it as conflicted and as
  # nothing else. Filter those lines out once and share the predicate, rather than
  # trying to encode the exclusion in each bracket -- `MD` and `AD` are a staged
  # change whose file was then deleted, so excluding on column 2 would be wrong.
  unmerged='^(DD|AU|UD|UA|DU|AA|UU)'
  conflicted=$(printf '%s\n' "$porcelain" | grep -Ec "$unmerged")
  # `D` and `R` are deliberately absent from the staged bracket: starship gives an
  # index deletion the deleted glyph and a rename the renamed glyph, neither of them
  # staged. A `D` in either column is a deletion.
  staged=$(printf '%s\n' "$porcelain" | grep -Ev "$unmerged" | grep -c '^[MAC]')
  deleted=$(printf '%s\n' "$porcelain" | grep -Ev "$unmerged" | grep -Ec '^(D.|.D)')
  renamed=$(printf '%s\n' "$porcelain" | grep -Ev "$unmerged" | grep -c '^R')
  modified=$(printf '%s\n' "$porcelain" | grep -c '^.[MT]')
  untracked=$(printf '%s\n' "$porcelain" | grep -c '^??')
  stashed=$(git -C "$cwd" --no-optional-locks stash list 2>/dev/null | wc -l | tr -d ' ')

  ahead=0
  behind=0
  upstream=$(git -C "$cwd" --no-optional-locks rev-parse --abbrev-ref '@{upstream}' 2>/dev/null)
  if [ -n "$upstream" ]; then
    counts=$(git -C "$cwd" --no-optional-locks rev-list --left-right --count 'HEAD...@{upstream}' 2>/dev/null)
    read -r ahead behind <<EOF
${counts:-0 0}
EOF
  fi

  # Braces are load-bearing on every one of these. In a multibyte locale bash reads
  # `"$symbols⇡"` as the variable `symbols<0xe2>` -- the glyph's first byte is taken
  # as part of the name -- which expands to nothing and discards every symbol
  # accumulated so far, leaving two stray bytes. `${symbols}` ends the name
  # explicitly. Starship's order: conflicted, stashed, deleted, renamed, modified, staged,
  # untracked, ahead, behind.
  symbols=""
  [ "$conflicted" -gt 0 ] && symbols="${symbols}="
  [ "$stashed" -gt 0 ] && symbols="${symbols}\$"
  [ "$deleted" -gt 0 ] && symbols="${symbols}✘"
  [ "$renamed" -gt 0 ] && symbols="${symbols}»"
  [ "$modified" -gt 0 ] && symbols="${symbols}!"
  [ "$staged" -gt 0 ] && symbols="${symbols}+"
  [ "$untracked" -gt 0 ] && symbols="${symbols}?"
  [ "$ahead" -gt 0 ] && symbols="${symbols}⇡${ahead}"
  [ "$behind" -gt 0 ] && symbols="${symbols}⇣${behind}"

  if [ -n "$symbols" ]; then
    line="$line $(printf '\033[1;31m%s\033[0m' "$symbols")"
  fi
fi

# The jq blocks below emit one tab-separated row each.
tab=$(printf '\t')

# Token counts for display: 224367 -> 224k, 1000000 -> 1M, 1500000 -> 1.5M.
human() {
  awk -v n="$1" 'BEGIN {
    if (n >= 1000000) { s = sprintf("%.1f", n / 1000000); sub(/\.0$/, "", s); printf "%sM", s }
    else if (n >= 1000) printf "%dk", int(n / 1000 + 0.5)
    else if (n > 0) printf "%d", n
  }'
}

# --- Prompt cache: silent while healthy ------------------------------------
# A warm cache near 99% is the normal state and says nothing, so it renders
# nothing. Shown instead: a cold cache, with the tokens the next message must
# rebuild (❄ 224k); a warm cache whose hit ratio has dropped below 90%; and
# any misses with the last cause.
cache=$(printf '%s' "$input" | jq -r '
  .prompt_cache // empty
  | select(.caching_observed == true and .hit_ratio != null)
  | [ (.hit_ratio * 100 | round),
      (if .warm then "warm" else "cold" end),
      (.misses // 0),
      (.recache_tokens_if_cold // 0),
      ((.last_miss_cause.causes // [])
        | map(sub("^likely_"; "") | gsub("_"; " ")) | join("/"))
    ] | @tsv')
# The cause is last because it may be empty: tab is IFS whitespace, so an empty
# field anywhere else would collapse and shift the ones after it.

if [ -n "$cache" ]; then
  IFS="$tab" read -r pct warm misses rebuild cause <<EOF
$cache
EOF
  rebuild=$(human "$rebuild")

  if [ "$warm" = "cold" ]; then
    label="❄"
    [ -n "$rebuild" ] && label="$label $rebuild"
    line="$line $(printf '\033[34m%s\033[0m' "$label")"
  elif [ "$pct" -lt 90 ]; then
    line="$line $(printf '\033[2m⚡%s%%\033[0m' "$pct")"
  fi

  if [ "$misses" -gt 0 ]; then
    if [ -n "$cause" ]; then
      miss="✗$misses $cause"
    else
      miss="✗$misses"
    fi
    line="$line $(printf '\033[35m%s\033[0m' "$miss")"
  fi
fi

# --- Context window: share used and window size, colored as it fills -------
# Computed against the full window: since v2.1.336 used_percentage counts
# against the smaller auto-compact window, which "of <size>" would misstate.
# total_input_tokens is 0 before the first response, so that shows nothing.
ctx=$(printf '%s' "$input" | jq -r '
  .context_window // empty
  | select((.total_input_tokens // 0) > 0 and (.context_window_size // 0) > 0)
  | [ (.total_input_tokens * 100 / .context_window_size | floor), .context_window_size ] | @tsv')

if [ -n "$ctx" ]; then
  IFS="$tab" read -r used size <<EOF
$ctx
EOF
  size=$(human "$size")
  if [ "$used" -ge 80 ]; then
    color='31'
  elif [ "$used" -ge 50 ]; then
    color='33'
  else
    color='2'
  fi
  label="${used}%"
  [ -n "$size" ] && label="${label} of ${size}"
  line="$line $(printf '\033[%sm%s\033[0m' "$color" "$label")"
fi

# --- Rate limits: only from 50% used, with the local reset time ------------
# Below 50% a limit is not worth the space. The 5-hour reset shows a time; the
# 7-day reset adds the weekday.
limits=$(printf '%s' "$input" | jq -r '
  .rate_limits // empty
  | ([ "5h", .five_hour, "%H:%M" ], [ "7d", .seven_day, "%a %H:%M" ])
  | . as [$name, $l, $fmt]
  | select($l.used_percentage != null and $l.used_percentage >= 50)
  | [ $name, ($l.used_percentage | floor),
      (if $l.resets_at then ($l.resets_at | strflocaltime($fmt)) else "" end) ] | @tsv')

if [ -n "$limits" ]; then
  while IFS="$tab" read -r name used reset; do
    if [ "$used" -ge 80 ]; then color='31'; else color='33'; fi
    label="$name ${used}%"
    [ -n "$reset" ] && label="$label until $reset"
    line="$line $(printf '\033[%sm%s\033[0m' "$color" "$label")"
  done <<EOF
$limits
EOF
fi

# --- Cost: this prompt, then the session (dim) ------------------------------
# Every cost field is session-wide, so the prompt's share is derived. Each run
# saves the total it saw; when prompt_id changes, the last total from the prompt
# before becomes this prompt's baseline. The session total resets on /clear,
# which starts a new session_id and so a new state file.
cost=$(printf '%s' "$input" | jq -r '
  select(.cost.total_cost_usd != null)
  | [ .cost.total_cost_usd, (.session_id // ""), (.prompt_id // "") ] | @tsv')

if [ -n "$cost" ]; then
  IFS="$tab" read -r total sid pid <<EOF
$cost
EOF
  label=$(awk -v t="$total" 'BEGIN { printf "$%.2f", t }')
  if [ -n "$sid" ] && [ -n "$pid" ]; then
    state_dir="$HOME/.claude/cache/statusline-cost"
    mkdir -p "$state_dir"
    state="$state_dir/$sid"
    # The file holds one row: prompt_id, baseline, last total seen.
    seen_pid="" base="" last=""
    [ -f "$state" ] && IFS="$tab" read -r seen_pid base last <"$state"
    if [ "$pid" != "$seen_pid" ]; then
      seen_pid=$pid
      base=${last:-0}
    fi
    printf '%s\t%s\t%s\n' "$seen_pid" "$base" "$total" >"$state"
    label=$(awk -v t="$total" -v b="$base" 'BEGIN {
      p = t - b; if (p < 0) p = 0
      printf "$%.2f/$%.2f", p, t
    }')
    # One file per session; drop sessions untouched for a week.
    find "$state_dir" -type f -mtime +7 -delete 2>/dev/null
  fi
  line="$line $(printf '\033[2m%s\033[0m' "$label")"
fi

# The window size now sits in the context segment, so drop the model's
# parenthetical: "Opus 5.5 (1M context)" -> "Opus 5.5".
model=${model% (*)}

printf '%s  %s' "$line" "$model"
