#!/usr/bin/env bash
# shellcheck disable=SC2015  # ok() always returns 0, so `cond && ok || bad` is if-then-else here
# shellcheck disable=SC2016  # the cost cases expect literal dollar amounts like '$0.50'
# Fixture tests for statusline-command.sh's git-status symbols.
#
# The script's header says it mirrors ~/.config/starship.toml, so the expectations
# below are starship's, measured from real repositories rather than read off its
# docs. Each case builds a throwaway repo in one state and asserts the symbol group
# the status line renders.
#
# When starship is on PATH the suite also runs it as an oracle, so a future starship
# change that moves a glyph is caught here rather than by eye. Without starship the
# recorded expectations still run -- that is why they are written out rather than
# derived.
#
# Usage: tests/statusline.sh

set -uo pipefail

SL="$(cd "$(dirname "$0")/.." && pwd)/statusline-command.sh"
# Field positions below assume no hostname, which the script adds only over SSH.
unset SSH_CONNECTION
PASS=0
FAIL=0

WORK="$(mktemp -d)"
cleanup() { cd /; rm -rf "$WORK"; }
trap cleanup EXIT

ok()  { PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s\n         %s\n' "$1" "$2"; }

# Symbol group as the status line renders it: strip ANSI, drop dir and branch.
symbols() { # $1 = repo dir
  printf '{"workspace":{"current_dir":"%s"},"model":{"display_name":""}}' "$1" \
    | bash "$SL" \
    | sed 's/\x1b\[[0-9;]*m//g' \
    | awk '{print $3}'
}

oracle() { # $1 = repo dir -> starship's own answer, or empty if unavailable
  command -v starship >/dev/null 2>&1 || return 0
  ( cd "$1" && starship module git_status 2>/dev/null \
      | sed 's/\x1b\[[0-9;]*m//g' | tr -d ' \n' )
}

repo() { # $1 = case name -> prints the repo path
  local d; d="$(mktemp -d "$WORK/fx.XXXXXX")"
  git -C "$d" init -q .
  git -C "$d" config user.email t@example.com
  git -C "$d" config user.name Test
  printf 'a\n' > "$d/f.txt"
  printf 'a\n' > "$d/g.txt"
  git -C "$d" add -A
  git -C "$d" commit -qm base
  printf '%s' "$d"
}

check() { # name  repo-dir  expected-symbols  [starship's answer, if it differs]
  local name="$1" d="$2" want="$3" orc_want="${4:-$3}" got orc
  got="$(symbols "$d")"
  if [ "$got" = "$want" ]; then ok "$name renders '$want'"
  else bad "$name renders '$want'" "got '$got'"; fi
  command -v starship >/dev/null 2>&1 || return 0
  orc="$(oracle "$d")"
  if [ "$orc" = "$orc_want" ]; then ok "$name matches starship"
  else bad "$name matches starship" "starship says '$orc', expected '$orc_want'"; fi
}

conflict() { # $1 = "modify" | "add" -> repo dir with an unmerged path
  local d; d="$(repo)"
  git -C "$d" branch other
  if [ "$1" = "modify" ]; then
    printf 'X\n' > "$d/f.txt"; git -C "$d" commit -qam x
    git -C "$d" checkout -q other
    printf 'Y\n' > "$d/f.txt"; git -C "$d" commit -qam y
  else
    printf 'X\n' > "$d/new.txt"; git -C "$d" add -A; git -C "$d" commit -qm x
    git -C "$d" checkout -q other
    printf 'Y\n' > "$d/new.txt"; git -C "$d" add -A; git -C "$d" commit -qm y
  fi
  git -C "$d" checkout -q -
  git -C "$d" merge --no-ff other >/dev/null 2>&1
  printf '%s' "$d"
}

echo "statusline: payload guards"

# A payload carrying neither workspace.current_dir nor cwd must not render the
# literal string jq prints for a missing key.
OUT="$(echo '{}' | bash "$SL" | sed 's/\x1b\[[0-9;]*m//g')"
case "$OUT" in
  null*) bad "empty payload does not render 'null'" "rendered: $OUT" ;;
  *)     ok  "empty payload does not render 'null'" ;;
esac

echo
echo "statusline: branch and hostname"

D="$(repo)"
got="$(printf '{"workspace":{"current_dir":"%s"},"model":{"display_name":""}}' "$D" \
  | bash "$SL" | sed 's/\x1b\[[0-9;]*m//g' | awk '{print $2}')"
want="$(git -C "$D" symbolic-ref --short HEAD)"
[ "$got" = "$want" ] && ok "branch renders bare, like starship" || bad "branch renders bare, like starship" "got '$got'"

got="$(printf '{"workspace":{"current_dir":"%s"},"model":{"display_name":""}}' "$D" \
  | SSH_CONNECTION='10.0.0.1 1 10.0.0.2 22' bash "$SL" | sed 's/\x1b\[[0-9;]*m//g' | awk '{print $1}')"
want="$(hostname -s)"
[ "$got" = "$want" ] && ok "SSH session leads with the hostname" || bad "SSH session leads with the hostname" "got '$got'"

echo
echo "statusline: git status symbols"

D="$(repo)";                                          check "clean tree"      "$D" ""
D="$(repo)"; printf 'b\n' > "$D/f.txt";               check "worktree modify" "$D" "!"
D="$(repo)"; printf 'b\n' > "$D/f.txt"; git -C "$D" add f.txt
                                                      check "staged modify"   "$D" "+"
D="$(repo)"; printf 'b\n' > "$D/f.txt"; git -C "$D" add f.txt; printf 'c\n' > "$D/f.txt"
                                                      check "staged + worktree modify" "$D" "!+"
D="$(repo)"; printf 'n\n' > "$D/new.txt";             check "untracked"       "$D" "?"

# A rename is starship's own glyph, not a staged change.
D="$(repo)"; git -C "$D" mv f.txt r.txt;              check "renamed"         "$D" "»"
D="$(repo)"; git -C "$D" mv f.txt r.txt; printf 'b\n' > "$D/r.txt"
                                                      check "renamed then modified" "$D" "»!"
D="$(repo)"; git -C "$D" mv f.txt r.txt; rm "$D/r.txt"
                                                      check "renamed then deleted"  "$D" "✘»"

# The two cases the symbols missed entirely: a deletion in either column.
D="$(repo)"; rm "$D/f.txt";                           check "worktree delete" "$D" "✘"
D="$(repo)"; git -C "$D" rm -q f.txt;                 check "index delete"    "$D" "✘"
D="$(repo)"; printf 'b\n' > "$D/f.txt"; git -C "$D" add f.txt; rm "$D/f.txt"
                                                      check "staged then deleted"  "$D" "✘+"
D="$(repo)"; printf 'n\n' > "$D/new.txt"; git -C "$D" add new.txt; rm "$D/new.txt"
                                                      check "added then deleted"   "$D" "✘+"

# Unmerged paths are conflicted and nothing else -- AA used to count as staged too.
D="$(conflict modify)";                               check "both modified"   "$D" "="
D="$(conflict add)";                                  check "both added"      "$D" "="

echo
echo "statusline: ahead/behind, and the symbols before them"

# These two are the regression test for the brace bug: unbraced, `"$symbols\u21e1"`
# names the variable `symbols<0xe2>`, so the arrow does not merely render wrong --
# it discards every symbol accumulated before it.
tracked() { # -> repo dir with an upstream it is 1 commit ahead of
  local d up
  d="$(repo)"
  up="$(mktemp -d "$WORK/up.XXXXXX")"
  git -C "$up" init -q --bare
  git -C "$d" remote add origin "$up"
  git -C "$d" push -q -u origin HEAD >/dev/null 2>&1
  printf 'next\n' >> "$d/g.txt"
  git -C "$d" commit -qam ahead
  printf '%s' "$d"
}

# The script appends the commit count after the arrow; starship's default `ahead`
# symbol is the bare glyph. That divergence is deliberate, so it is recorded as the
# oracle's separate expectation rather than asserted away.
D="$(tracked)";                            check "ahead of upstream" "$D" "⇡1" "⇡"
D="$(tracked)"; printf 'b\n' > "$D/f.txt"; check "modified and ahead" "$D" "!⇡1" "!⇡"
D="$(tracked)"; printf 'n\n' > "$D/new.txt"; rm "$D/f.txt"
                                           check "deleted, untracked and ahead" "$D" "✘?⇡1" "✘?⇡"

echo
echo "statusline: context window and model name"

# Everything after the directory, ANSI stripped, for a payload outside any repo.
tail_of() { # $1 = JSON payload
  printf '%s' "$1" | bash "$SL" | sed 's/\x1b\[[0-9;]*m//g' | cut -d' ' -f2-
}
# The SGR code wrapping the context label, to check the fill color.
color_of() { # $1 = JSON payload
  printf '%s' "$1" | bash "$SL" | grep -o '\[[0-9;]*m[0-9.]*% of' | sed 's/\[\([0-9;]*\)m.*/\1/'
}
# used_percentage is fixed at 99 (the auto-compact window's share) to show that
# the label ignores it and computes the full-window share from the tokens.
ctx() { # $1 = total_input_tokens, $2 = context_window_size
  printf '{"workspace":{"current_dir":"%s"},"model":{"display_name":"Opus 5.5 (1M context)"},"context_window":{"total_input_tokens":%s,"used_percentage":99,"context_window_size":%s}}' "$WORK" "$1" "$2"
}

want="22% of 1M  Opus 5.5"; got="$(tail_of "$(ctx 220000 1000000)")"
[ "$got" = "$want" ] && ok "renders '$want'" || bad "renders '$want'" "got '$got'"
want="7% of 200k  Opus 5.5"; got="$(tail_of "$(ctx 14000 200000)")"
[ "$got" = "$want" ] && ok "renders '$want'" || bad "renders '$want'" "got '$got'"
want="41% of 1M  Opus 5.5"; got="$(tail_of "$(ctx 418000 1000000)")"
[ "$got" = "$want" ] && ok "floors a fractional percentage" || bad "floors a fractional percentage" "got '$got'"
want="Opus 5.5"; got="$(tail_of "$(ctx 0 1000000)" | sed 's/^ *//')"
[ "$got" = "$want" ] && ok "zero tokens renders no segment" || bad "zero tokens renders no segment" "got '$got'"

for c in "49 2" "50 33" "79 33" "80 31"; do
  # shellcheck disable=SC2086  # splitting "49 2" into two arguments is the point
  set -- $c
  got="$(color_of "$(ctx "$(( $1 * 10000 ))" 1000000)")"
  [ "$got" = "$2" ] && ok "$1% is color $2" || bad "$1% is color $2" "got '$got'"
done

# No context_window (an older client, or before the first response): no segment.
want="Opus 5.5"
got="$(tail_of "$(printf '{"workspace":{"current_dir":"%s"},"model":{"display_name":"Opus 5.5 (1M context)"}}' "$WORK")" | sed 's/^ *//')"
[ "$got" = "$want" ] && ok "no context_window renders no segment" || bad "no context_window renders no segment" "got '$got'"

# A name with no parenthetical is left alone.
got="$(printf '{"workspace":{"current_dir":"%s"},"model":{"display_name":"Haiku 4.5"}}' "$WORK" | bash "$SL" | sed 's/\x1b\[[0-9;]*m//g')"
case "$got" in *"  Haiku 4.5") ok "plain model name unchanged" ;; *) bad "plain model name unchanged" "got '$got'" ;; esac

echo
echo "statusline: rate limits"

# Everything after the model-less directory, in UTC so reset times are fixed.
limits_of() { # $1 = five_hour %, $2 = seven_day %
  printf '{"workspace":{"current_dir":"%s"},"model":{"display_name":""},"rate_limits":{"five_hour":{"used_percentage":%s,"resets_at":1790367000},"seven_day":{"used_percentage":%s,"resets_at":1790848800}}}' "$WORK" "$1" "$2" \
    | TZ=UTC bash "$SL" | sed 's/\x1b\[[0-9;]*m//g' | cut -d' ' -f2- | sed 's/ *$//'
}

for c in "6|3|" "49.9|3|" "72.4|3|5h 72% until 20:10" "6|85|7d 85% until Thu 10:00" \
         "90|60|5h 90% until 20:10 7d 60% until Thu 10:00"; do
  f="${c%%|*}"; rest="${c#*|}"; s="${rest%%|*}"; want="${rest#*|}"
  got="$(limits_of "$f" "$s")"
  [ "$got" = "$want" ] && ok "5h $f% / 7d $s% renders '$want'" || bad "5h $f% / 7d $s% renders '$want'" "got '$got'"
done

got="$(printf '{"workspace":{"current_dir":"%s"},"model":{"display_name":""},"rate_limits":{"five_hour":{"used_percentage":90,"resets_at":1790367000}}}' "$WORK" \
  | bash "$SL" | grep -o '\[[0-9;]*m5h' | sed 's/\[\([0-9;]*\)m.*/\1/')"
[ "$got" = "31" ] && ok "90% is red" || bad "90% is red" "got '$got'"
got="$(printf '{"workspace":{"current_dir":"%s"},"model":{"display_name":""},"rate_limits":{"five_hour":{"used_percentage":55}}}' "$WORK" \
  | bash "$SL" | sed 's/\x1b\[[0-9;]*m//g' | cut -d' ' -f2- | sed 's/ *$//')"
[ "$got" = "5h 55%" ] && ok "missing resets_at renders no time" || bad "missing resets_at renders no time" "got '$got'"

echo
echo "statusline: prompt cache"

cache_of() { # $1 = prompt_cache JSON object
  printf '{"workspace":{"current_dir":"%s"},"model":{"display_name":""},"prompt_cache":%s}' "$WORK" "$1" \
    | bash "$SL" | sed 's/\x1b\[[0-9;]*m//g' | cut -d' ' -f2- | sed 's/ *$//'
}
cache_case() { # name  prompt_cache-json  expected
  local got; got="$(cache_of "$2")"
  [ "$got" = "$3" ] && ok "$1 renders '$3'" || bad "$1 renders '$3'" "got '$got'"
}

cache_case "warm and healthy" \
  '{"caching_observed":true,"hit_ratio":0.993,"warm":true,"misses":0,"recache_tokens_if_cold":224367}' ""
cache_case "warm at exactly 90%" \
  '{"caching_observed":true,"hit_ratio":0.9,"warm":true,"misses":0}' ""
cache_case "warm but degraded" \
  '{"caching_observed":true,"hit_ratio":0.62,"warm":true,"misses":0}' "⚡62%"
cache_case "cold" \
  '{"caching_observed":true,"hit_ratio":0.99,"warm":false,"misses":0,"recache_tokens_if_cold":224367}' "❄ 224k"
cache_case "cold, large rebuild" \
  '{"caching_observed":true,"hit_ratio":0.99,"warm":false,"misses":0,"recache_tokens_if_cold":1500000}' "❄ 1.5M"
cache_case "cold, no rebuild size" \
  '{"caching_observed":true,"hit_ratio":0.99,"warm":false,"misses":0}' "❄"
cache_case "cold with a miss" \
  '{"caching_observed":true,"hit_ratio":0.97,"warm":false,"misses":1,"recache_tokens_if_cold":224367,"last_miss_cause":{"causes":["likely_ttl_expired"]}}' \
  "❄ 224k ✗1 ttl expired"
cache_case "warm with a miss" \
  '{"caching_observed":true,"hit_ratio":0.97,"warm":true,"misses":2,"last_miss_cause":{"causes":["likely_model_switch"]}}' \
  "✗2 model switch"
cache_case "caching not yet observed" \
  '{"caching_observed":false,"hit_ratio":null,"warm":false,"misses":0}' ""

echo
echo "statusline: cost"

# The cost segment keeps per-session state under $HOME, so point HOME at the
# throwaway directory. Cases run in order: each prompt's baseline is the total
# the run before it saw.
cost_of() { # $1 = prompt_id or empty, $2 = total_cost_usd
  local ids='"session_id":"test-session",'
  [ -n "$1" ] && ids="$ids\"prompt_id\":\"$1\","
  printf '{"workspace":{"current_dir":"%s"},"model":{"display_name":""},%s"cost":{"total_cost_usd":%s}}' "$WORK" "$ids" "$2" \
    | HOME="$WORK" bash "$SL" | sed 's/\x1b\[[0-9;]*m//g' | cut -d' ' -f2- | sed 's/ *$//'
}
cost_case() { # name  prompt_id  total  expected
  local got; got="$(cost_of "$2" "$3")"
  [ "$got" = "$4" ] && ok "$1 renders '$4'" || bad "$1 renders '$4'" "got '$got'"
}

cost_case "first prompt counts from zero" p1 0.5 '$0.50/$0.50'
cost_case "same prompt keeps its baseline" p1 1.25 '$1.25/$1.25'
cost_case "next prompt starts from the last total" p2 1.4 '$0.15/$1.40'
cost_case "next prompt accumulates" p2 2 '$0.75/$2.00'
cost_case "new prompt before any spend" p3 2 '$0.00/$2.00'
cost_case "no prompt_id shows the session only" "" 3.1 '$3.10'
got="$(printf '{"workspace":{"current_dir":"%s"},"model":{"display_name":""}}' "$WORK" \
  | HOME="$WORK" bash "$SL" | sed 's/\x1b\[[0-9;]*m//g' | cut -d' ' -f2- | sed 's/ *$//')"
[ -z "$got" ] && ok "no cost renders nothing" || bad "no cost renders nothing" "got '$got'"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
