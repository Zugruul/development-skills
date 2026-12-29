#!/usr/bin/env bash
# src/askwords.sh -- sourced by common.sh and result.sh; not run by itself.
# ask_words: what an agent asks, in words (references/orchestrator-needs.md, "A question stands in words"), from
# its claim or drift {ask, ref}: "" when it gave only a path or a commit. number_asks: several asks as one text
# shellcheck disable=SC2016,SC2034
ASK_WORDS_JQ='def only_path: test("^\\s*((NEED|ASK|QUESTION)( [A-Z]+)*:\\s*)?([Ss]ee:?\\s+)?((~|\\.{1,2})?/|[A-Za-z]:[\\\\/]|file://)\\S*\\s*$");
def ask_words: (.ask // "") as $a | (.ref // "") as $r
    | if ($a | test("\\S")) and ($a | only_path | not) then $a
      elif ($r | test("\\S\\s+\\S|\\?$")) and ($r | only_path | not) then $r else "" end;
def number_asks: map(select(test("\\S"))) | if length < 2 then .[0] // ""
    else map(sub("^\\s*\\(?[0-9]{1,2}[.)]\\s+"; "")) | to_entries | map("(\(.key + 1)) \(.value)") | join(" ") end;'
# what the orchestrator reads for an agent that gave none
# shellcheck disable=SC2034
NO_WORDS="write the question of this agent in words"
