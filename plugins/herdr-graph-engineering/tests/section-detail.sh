#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: jq text and literal file content
# section-detail.sh -- sourced by run-tests.sh; do not run standalone.
# The panel's in-panel detail view: input rules, [detail] and [close], the graph, report and
# info tabs, sizes, pan and zoom, clickable files and links, "since last look" and the timer.
# Everything goes through the real input loop (--feed) against the stub herdr and the stub
# termaid. No live terminal, no network.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

D_TMP="$(mktemp -d)"
D_REPO="$D_TMP/repo"
git init -q -b main "$D_REPO" && git -C "$D_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
mkdir -p "$D_TMP/stub"
printf '{}' >"$D_TMP/state.json"
dg() { local s="$1"; shift; (cd "$D_REPO" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID -u HERDR_PLUGIN_ID -u VISUAL -u EDITOR PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$D_TMP" HERDR_ENV=1 NO_COLOR=1 HOME="$D_TMP/home" XDG_CONFIG_HOME="$D_TMP/config" XDG_STATE_HOME="$D_TMP/xdg" GRAPH_BROWSER="$D_TMP/browser" GRAPH_OPENER="$D_TMP/opener" TERMAID_STUB_DIR="$D_TMP/stub" bash "$PLUGIN/scripts/$s.sh" "$@"); }
# shellcheck disable=SC2016  # $1 belongs to the written script
for p in browser opener; do printf '#!/bin/sh\nprintf "%%s\\n" "$1" >>"%s/%s.log"\n' "$D_TMP" "$p" >"$D_TMP/$p" && chmod +x "$D_TMP/$p"; done
dclick() { printf '\033[<0;%s;%sM\033[<0;%s;%sm' "$1" "$2" "$1" "$2"; }

dg lane new --repo "$D_REPO" --lane aaa --pattern investigate --idea one >/dev/null 2>&1

echo "== detail: input rules =="
# Every case ends with a marker click on the interval button: it must still act.
D_ROWS="$(dg panel --frame --width 48 --height 20 | wc -l | tr -d ' ')"
D_IV="$(dg panel --buttons --width 48 --interval 5 --rows "$D_ROWS" | sed 's/^IV \([0-9]*\)-.*/\1/')"
dmark() { { printf '%b' "$1"; dclick "$D_IV" 20; } | dg panel --frame --width 48 --height 20 --interval 5 --feed; }
for seq in '\033\033' '\033+' '\033\033[B' '\033[1;5A' '\033[F' '\033OF' '\033x'; do
    check "after $seq the next click acts" "every 10s" "$(dmark "$seq")"
done
# ESC then a click: the click's own ESC is a kept byte, so the click still acts in the list
out="$({ printf '\033'; dclick "$D_IV" 20; } | dg panel --frame --width 48 --height 20 --interval 5 --feed)"
check "ESC then a click: both arrive, the list keeps the click" "every 10s" "$out"
