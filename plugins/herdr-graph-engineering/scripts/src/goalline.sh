#!/usr/bin/env bash
# src/goalline.sh -- sourced by status.sh and resume.sh; not run by itself.
# The panel's goal line of a lane, from status.sh's "goal" summary:
#   ◎ impl: <text> (retry 1/3) · 12m +1 more        the current goal
#   ◎ last tests: <text> · fail                     none is open: an old one, all grey
# At most two rows (one on a folded lane). The text is cut first, so the end stays; when fewer
# than 6 columns are left for it, the line drops the retry count, then the age. "+N more" stays.
# jq programs are single-quoted on purpose: $names in them are jq variables.
# shellcheck disable=SC2016,SC2034

# retry_text(retries; max): "retry n/max" with a max, "retry n" without one, "" before a retry.
# Every reader shows a retry count through it (plan G.7: no default limit).
RETRY_TEXT_JQ='
    def retry_text($r; $m): if ($r // 0) > 0 then "retry \($r)" + (if ($m // 0) > 0 then "/\($m)" else "" end) else "" end;'

# Goes into a jq program that defines $c and wrap($n).
GOAL_LINE_JQ="$RETRY_TEXT_JQ"'
    def goalage: (now - (fromdateiso8601) | floor) | if . < 0 then 0 else . end
        | if . < 60 then "\(.)s" elif . < 3600 then "\(. / 60 | floor)m" else "\(. / 3600 | floor)h" end;
    # input: a lane with a goal -> its styled rows, at most $rows of $n columns
    def goalline($rows; $n):
        .goal as $g
        | ($g.state == "last") as $old
        | "◎ \(if $old then "last " else "" end)\($g.node): " as $head
        | def tail($retry; $age):
              (if $retry and $g.retry > 0 then " (\(retry_text($g.retry; $g.max)))" else "" end)
              + (if $old then " · \($g.result)"
                 elif $g.answered then " · answered, not yet recorded"
                 elif $age and $g.started != null then " · \($g.started | goalage)" else "" end)
              + (if $g.more > 0 then " +\($g.more) more" else "" end);
          def cut($k): if $k >= ($g.text | length) then $g.text else ($g.text[:$k] | sub(" +$"; "")) + "…" end;
          # the longest cut of the text that fits, or null
          def fit($retry; $age): tail($retry; $age) as $t
              | first(range($g.text | length; -1; -1) as $k
                      | {k: $k, text: cut($k), tail: $t} | select(("\($head)\(.text)\($t)" | wrap($n) | length) <= $rows)) // null;
          ([6, ($g.text | length)] | min) as $least
        | ([fit(true; true), fit(false; true), fit(false; false)]) as $tries
        | (first($tries[] | select(. != null and .k >= $least)) // $tries[2] // {k: 0, text: "…", tail: tail(false; false)}) as $f
        | "\($head)\($f.text)\($f.tail)" as $plain
        # colour by position: the node and the end are grey, a current goal keeps the normal colour
        | ($head | length) as $from | ($from + ($f.text | length)) as $to
        | reduce ($plain | wrap($n))[:$rows][] as $line ({at: 0, out: []};
              .at as $at | (($plain[$at:] | index($line)) // 0) as $skip | ($at + $skip) as $s | ($line | length) as $len
              | ([0, ([$len, $from - $s] | min)] | max) as $a | ([0, ([$len, $to - $s] | min)] | max) as $b
              | .out += [if $old then "\($c.grey)\($line)\($c.fg)"
                         # the mark that starts a current goal is yellow
                         else (if $s == 0 and $a > 0 then "\($c.yellow)\($line[:1])\($c.fg)\($c.grey)\($line[1:$a])" else "\($c.grey)\($line[:$a])" end)
                              + "\($c.fg)\($line[$a:$b])\($c.grey)\($line[$b:])\($c.fg)" end]
              | .at = $s + $len)
        | .out;'
