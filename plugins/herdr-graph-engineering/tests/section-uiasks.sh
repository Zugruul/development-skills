#!/usr/bin/env bash
# shellcheck disable=SC2016  # the checks match literal shell text
# section-uiasks.sh -- sourced by run-tests.sh; do not run standalone.
# The ui-design hub decisions a lane waits on (src/uiasks.sh, the "ui_asks" of view.json): each lane
# gets its own item with its own hub's port, read from the hub's port file; it clears when the card
# leaves the hub's inbox (answered or withdrawn), and a hub with no open card, or not running, shows
# nothing. One ask-ui event per card and ask (src/events.sh), and the user's [x] (ui-asks.sh dismiss).
# No hub server and no browser: the hub folders are plain files, the pid is this test's own shell.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== uiasks: ui-design hub decisions under NEEDS YOU =="

UA_TMP="$(mktemp -d)"
UA_TMP="$(cd -P "$UA_TMP" && pwd -P)"
# two repositories, each with one lane in its own worktree, and each with its own hub
ua_repo() { # name port
    mkdir -p "$UA_TMP/$1/.claude/ui-hub/inbox" "$UA_TMP/wt-$1" "$UA_TMP/lanes"
    printf '%s\n' "$2" >"$UA_TMP/$1/.claude/ui-hub/port"
    printf '%s\n' "$$" >"$UA_TMP/$1/.claude/ui-hub/pid"
    printf 'lane: lane-%s\nowned:\n  - n: 1\n    kind: worktree\n    status: owned\n    path: %s\n' "$1" "$UA_TMP/wt-$1" >"$UA_TMP/lanes/lane-$1.yaml"
}
ua_card() { # repo id title created [worktree]
    jq -n --arg id "$2" --arg t "$3" --argjson c "$4" --arg wt "${5-$UA_TMP/wt-$1}" \
        '{id: $id, title: $t, blocking: false, created: $c} + (if $wt != "" then {worktree: $wt} else {} end)' >"$UA_TMP/$1/.claude/ui-hub/inbox/$2.json"
}
ua_repo alpha 4747
ua_repo beta 4748
UA_VIEW="$(jq -cn --arg t "$UA_TMP" '[
    {lane: "lane-alpha", root: "\($t)/alpha", section: "working", base_section: "working", nodes: [], questions: [], lane_file: "\($t)/lanes/lane-alpha.yaml"},
    {lane: "lane-beta", root: "\($t)/beta", section: "reviewing", base_section: "reviewing", nodes: [], questions: [], lane_file: "\($t)/lanes/lane-beta.yaml"},
    {lane: "lane-gone", root: "\($t)/alpha", section: "closed", base_section: "closed", nodes: [], questions: [], lane_file: ""}]')"
# shellcheck disable=SC2030  # the state folder is for this subshell only
ua() { ( export XDG_STATE_HOME="$UA_TMP/state"
    # shellcheck source=/dev/null
    . "$PLUGIN/scripts/src/common.sh" 2>/dev/null
    # shellcheck source=/dev/null
    . "$PLUGIN/scripts/src/uiasks.sh"
    case "$1" in
        collect) ui_asks_collect "$UA_VIEW" ;;
        view) jq -c --slurpfile uf <(ui_asks_collect "$UA_VIEW") "$UI_ASKS_JQ" <<<"$UA_VIEW" ;;
    esac ); }

check_eq "a hub with no open decision shows nothing" "[]" "$(ua collect)"

ua_card alpha envvars-placement "Where do env vars go?" 1796000000
out="$(ua collect)"
check_eq "one item, for the lane whose worktree asked" "1" "$(jq length <<<"$out")"
check_eq "it names the lane, the card and the title" "lane-alpha envvars-placement Where do env vars go?" "$(jq -r '.[0] | "\(.lane) \(.id) \(.title)"' <<<"$out")"
check_eq "its URL is the port of that lane's hub (its port file)" "http://127.0.0.1:4747" "$(jq -r '.[0].url' <<<"$out")"

ua_card beta header-layout "Header layout" 1796000100
out="$(ua collect)"
check_eq "two lanes on two hubs: two items" "2" "$(jq length <<<"$out")"
check_eq "each with its own hub's port" "lane-alpha=http://127.0.0.1:4747 lane-beta=http://127.0.0.1:4748" "$(jq -r '[.[] | "\(.lane)=\(.url)"] | sort | join(" ")' <<<"$out")"

out="$(ua view)"
check_eq "the lane moves under NEEDS YOU with its ui_asks" "needs working 1" "$(jq -r '.[] | select(.lane == "lane-alpha") | "\(.section) \(.base_section) \(.ui_asks | length)"' <<<"$out")"
check_eq "a closed lane gets none" "closed null" "$(jq -r '.[] | select(.lane == "lane-gone") | "\(.section) \(.ui_asks)"' <<<"$out")"

# the event: one ask-ui per card and ask, its message names the card
# shellcheck source=/dev/null
uconds() { ( . "$PLUGIN/scripts/src/common.sh" 2>/dev/null; . "$PLUGIN/scripts/src/events.sh" 2>/dev/null
    jq -c --argjson ask false --argjson afk false "$CONDITIONS_JQ" <<<"$1" ); }
out="$(uconds "$(ua view)")"
check_eq "one ask-ui event per open decision, delivered to the orchestrator" "lane-alpha ui:envvars-placement:1796000000 true,lane-beta ui:header-layout:1796000100 true" \
    "$(jq -r '[.[] | select(.reason == "ask-ui") | "\(.lane) \(.ref) \(.deliver)"] | sort | join(",")' <<<"$out")"
# shellcheck source=/dev/null
out="$( . "$PLUGIN/scripts/src/common.sh" 2>/dev/null; . "$PLUGIN/scripts/src/events.sh" 2>/dev/null
    message '[{"lane":"lane-alpha","node":"","reason":"ask-ui","ref":"ui:envvars-placement:1796000000"}]')"
check "the event line names the card" "lane-alpha/- ask-ui envvars-placement" "$out"

# an older card without a worktree belongs to the lane its id starts with
ua_card beta lane-beta-footer "Footer" 1796000200 ""
check_eq "a card without a worktree goes to the lane its id starts with" "header-layout lane-beta-footer" \
    "$(ua collect | jq -r '[.[] | select(.lane == "lane-beta") | .id] | sort | join(" ")')"
rm -f "$UA_TMP/beta/.claude/ui-hub/inbox/lane-beta-footer.json"
# a card asked from another folder (the main checkout) belongs to no lane
ua_card alpha other "Other" 1796000300 "$UA_TMP/alpha"
check_eq "a card from another worktree is no lane's" "envvars-placement" "$(ua collect | jq -r '[.[] | select(.lane == "lane-alpha") | .id] | join(" ")')"
rm -f "$UA_TMP/alpha/.claude/ui-hub/inbox/other.json"

# answered: the hub moves the card out of its inbox (hub-handler.sh answer)
mkdir -p "$UA_TMP/beta/.claude/ui-hub/archive/asked"
mv "$UA_TMP/beta/.claude/ui-hub/inbox/header-layout.json" "$UA_TMP/beta/.claude/ui-hub/archive/asked/"
check_eq "answering clears that lane's item, the other stays" "lane-alpha" "$(ua collect | jq -r '[.[].lane] | join(" ")')"

# a hub that is not running shows nothing, also with a card
printf '%s\n' 999999 >"$UA_TMP/alpha/.claude/ui-hub/pid"
check_eq "a hub whose server is gone shows nothing" "[]" "$(ua collect)"
printf '%s\n' "$$" >"$UA_TMP/alpha/.claude/ui-hub/pid"

# the user's [x]: the item leaves NEEDS YOU; a new ask of the card shows again
out="$(XDG_STATE_HOME="$UA_TMP/state" bash "$PLUGIN/scripts/ui-asks.sh" dismiss --repo "$UA_TMP/alpha" --lane lane-alpha --id envvars-placement --created 1796000000)"
check "dismiss says so" "DISMISSED lane-alpha envvars-placement" "$out"
check_eq "a dismissed item is gone" "[]" "$(ua collect)"
ua_card alpha envvars-placement "Where do env vars go?" 1796000500
check_eq "a new round of the card shows again" "1796000500" "$(ua collect | jq -r '.[0].created')"
XDG_STATE_HOME="$UA_TMP/state" bash "$PLUGIN/scripts/ui-asks.sh" dismiss --repo "$UA_TMP/alpha" --lane lane-alpha --id x --created soon >/dev/null 2>&1
check_rc "dismiss refuses a created that is no number" 2 $?

# the [dismiss] of a lane's own card: the view gives its id back on that lane only, and nothing else changes
# shellcheck disable=SC2031  # each runner sets its own state folder in its own subshell
uac() { ( export XDG_STATE_HOME="$UA_TMP/state"
    # shellcheck source=/dev/null
    . "$PLUGIN/scripts/src/common.sh" 2>/dev/null
    # shellcheck source=/dev/null
    . "$PLUGIN/scripts/src/uiasks.sh"
    jq -c --slurpfile cf <(card_dismissed_json) "$CARDS_DISMISSED_JQ" <<<"$UA_VIEW" ); }
out="$(XDG_STATE_HOME="$UA_TMP/state" bash "$PLUGIN/scripts/ui-asks.sh" dismiss-card --repo "$UA_TMP/beta" --lane lane-beta --card "failed #963@abc:build,lint")"
check "dismiss-card says so" "DISMISSED lane-beta card" "$out"
check_eq "the view gives the dismissed card back on its lane only" '["failed #963@abc:build,lint"]' "$(uac | jq -c '[.[] | select(.dismissed_cards) | .dismissed_cards[]]')"
check_eq "the lane itself does not change" "$(jq -c . <<<"$UA_VIEW")" "$(uac | jq -c 'map(del(.dismissed_cards))')"
check_rc "dismiss-card needs --card" 2 "$(XDG_STATE_HOME="$UA_TMP/state" bash "$PLUGIN/scripts/ui-asks.sh" dismiss-card --repo "$UA_TMP/beta" --lane lane-beta >/dev/null 2>&1; echo $?)"

# ui_hub_release: a node's end or a lane's close runs release on the script the hub noted, with the
# hub's state folder; no noted script (an older hub) runs nothing. A stub stands in for ui-hub.sh.
printf '#!/usr/bin/env bash\necho "STOP server 1 state=$UI_HUB_STATE args=$*"\necho "KEEP hub 2"\n' >"$UA_TMP/stub-hub.sh"
# shellcheck disable=SC1091  # sourced at run time
uar() { ( . "$PLUGIN/scripts/src/uiasks.sh"; ui_hub_release "$@" ); }
check_eq "no noted script: nothing runs" "" "$(uar "$UA_TMP/alpha" --lane lane-alpha)"
printf '%s\n' "$UA_TMP/stub-hub.sh" >"$UA_TMP/alpha/.claude/ui-hub/script"
out="$(uar "$UA_TMP/alpha" --lane lane-alpha --node impl --keep-hub)"
check "release runs on the repository's hub" "state=$UA_TMP/alpha/.claude/ui-hub" "$out"
check "with the lane and node" "args=release --lane lane-alpha --node impl --keep-hub" "$out"
check_eq "and prints only its STOP, GONE and FAILED lines" 1 "$(grep -c . <<<"$out")"
grep -q 'ui_hub_release "$repo" --lane "$lane" --node "$node" --keep-hub' "$PLUGIN/scripts/report.sh"
check_rc "report.sh releases a finished node's servers" 0 $?
grep -q 'ui_hub_release "$r" --lane "$n"' "$PLUGIN/scripts/engine.sh"
check_rc "engine.sh close releases the lane's servers" 0 $?
grep -q 'ui_hub_release "$repo" --lane "$lane" >/dev/null' "$PLUGIN/scripts/close-done.sh"
check_rc "close-done.sh releases a done lane's servers" 0 $?

rm -rf "${UA_TMP:?}"
