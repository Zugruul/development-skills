#!/usr/bin/env bash
# section-serverslife.sh -- sourced by run-tests.sh; do not run standalone.
# When a server leaves the graph panel: its lane closes, its worktree is gone, its end time passed. And
# a lane that gets another name keeps its servers.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SL_TMP="$(cd "$(mktemp -d)" && pwd -P)"
SL_STATE="$SL_TMP/state/herdr-graph"
mkdir -p "$SL_TMP/plain" "$SL_TMP/wt" "$SL_TMP/a" "$SL_TMP/b"
printf '{}' >"$SL_TMP/state.json"
for r in a/shop b/blog; do git init -q -b main "$SL_TMP/$r" && git -C "$SL_TMP/$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init; done
SL_SHOP="$SL_TMP/a/shop" SL_BLOG="$SL_TMP/b/blog"
sl() { local s="$1"; shift; (cd "$SL_TMP/plain" && env -u HERDR_GRAPH_EVENT -u HERDR_GRAPH_IN_TICK PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$SL_TMP" XDG_STATE_HOME="$SL_TMP/state" \
    HERDR_GRAPH_NO_SIGNAL=1 HERDR_GRAPH_SERVERS_CHECK=off GRAPH_GH=/nonexistent bash "$PLUGIN/scripts/$s.sh" "$@" </dev/null 2>&1); }
sl_ids() { jq -r '[.servers[] | "\(.project):\(.id):\(.lane)"] | sort | join(" ")' "$SL_STATE/servers.json"; }

echo "== servers life: a lane that closes or gets another name =="
for r in "$SL_SHOP" "$SL_BLOG"; do
    mkdir -p "$r/.git/herdr-graph"
    # small lane files: lane.sh new takes many processes, and this section needs only the names
    for l in feat other; do printf 'lane: %s\nrepo: %s\nstate: working\npattern: solo\nhistory: []\n' "$l" "$r" >"$r/.git/herdr-graph/$l.yaml"; done
    sl servers add --type local --id web --repo "$r" --lane feat >/dev/null
    sl servers add --type local --id api --repo "$r" --lane other >/dev/null
done
sl servers add --type ephemeral --id pr-1 --repo "$SL_SHOP" --lane feat >/dev/null
sl lane rename --repo "$SL_SHOP" --lane other --to renamed >/dev/null
check_eq "rename: the servers of that lane follow it, only in its repository" "blog:api:other blog:web:feat shop:api:renamed shop:pr-1:feat shop:web:feat" "$(sl_ids)"
lane_close_fixture sl "$SL_SHOP" feat >/dev/null
check_eq "close: the local server of the lane goes, in that repository only; the ephemeral one stays" "blog:api:other blog:web:feat shop:api:renamed shop:pr-1:feat" "$(sl_ids)"
out="$(sl engine close --repo "$SL_SHOP" --lane renamed --abandon --yes --text "not needed")"
check "engine.sh close --abandon closes the lane" "CLOSED renamed" "$out"
check_eq "close --abandon: its local server goes too" "blog:api:other blog:web:feat shop:pr-1:feat" "$(sl_ids)"
out="$(sl engine close --repo "$SL_BLOG" --lane other)"
check "a refused close" "NOT CLOSED" "$out"
check_eq "a refused close removes nothing" "blog:api:other blog:web:feat shop:pr-1:feat" "$(sl_ids)"

echo "== servers life: the end time and the worktree, with no engine loop =="
rm -f "${SL_STATE:?}/servers.json"
now="$(date +%s)"
sl servers add --type ephemeral --id short --until +1h --link https://no.example.test >/dev/null
sl servers add --type ephemeral --id open >/dev/null
sl servers add --type local --id tree --worktree "$SL_TMP/wt" >/dev/null
sl servers add --type local --id free >/dev/null
state() { HERDR_GRAPH_CLOCK=$1 sl servers list --json | jq -r '.servers[] | select(.id == "short") | .state'; }
check_eq "before its end: not ended" "unknown" "$(state "$now")"
check_eq "after its end: ended, with no check in between" "ended" "$(state $((now + 3700)))"
HERDR_GRAPH_CLOCK=$((now + 3700)) sl servers check >/dev/null
check_eq "an ended server stays for a day" "4" "$(jq '.servers | length' "$SL_STATE/servers.json")"
HERDR_GRAPH_CLOCK=$((now + 3700)) sl servers add --type ephemeral --id short --until +1h >/dev/null
check_eq "a new end time brings it back" "unknown" "$(state $((now + 3700)))"
HERDR_GRAPH_CLOCK=$((now + 7300 + 86400 + 60)) sl servers check >/dev/null
check_eq "a day after its end it goes; one with no end time stays" ":free: :open: :tree:" "$(sl_ids)"
rmdir "$SL_TMP/wt"
out="$(sl servers check)"
check "a local server whose worktree is gone goes, and the command says it" "REMOVED local - tree" "$out"
check_eq "one with no worktree stays" ":free: :open:" "$(sl_ids)"

echo "== servers life: a report that names a local server which is not in the list =="
rm -f "${SL_STATE:?}/servers.json"
perl -MIO::Socket::INET -e '@s = map { IO::Socket::INET->new(Listen => 20, LocalAddr => "127.0.0.1") or die } 1..2; $c = IO::Socket::INET->new(Listen => 1, LocalAddr => "127.0.0.1") or die; $p = $c->sockport; close $c;
    open F, ">", "$ARGV[0].tmp"; print F join(" ", (map { $_->sockport } @s), $p), "\n"; close F; rename "$ARGV[0].tmp", $ARGV[0]; alarm 300; sleep 1 while 1' "$SL_TMP/ports" &
SL_PERL=$!
for _ in $(seq 100); do [ ! -s "$SL_TMP/ports" ] || break; sleep 0.1; done
read -r SL_ONE SL_TWO SL_SHUT <"$SL_TMP/ports"
sl_lane() { # lane state: a lane whose node impl runs, with its report file
    printf 'lane: %s\nrepo: %s\nstate: %s\npattern: solo\nhistory: []\ngraph: {impl: {agent: implementer}}\nnodes: {impl: {status: running, run: r1, output: %s}}\n' \
        "$1" "$SL_SHOP" "$2" "$SL_TMP/$1.md" >"$SL_SHOP/.git/herdr-graph/$1.yaml"
}
sl_report() { local l="$1"; shift; sl report --repo "$SL_SHOP" --lane "$l" --node impl --run r1 "$@"; }
sl_urls() { jq -r '[.servers[] | "\(.type):\(.id):\(.lane):\(.links | map(.url) | join(","))"] | sort | join(" ")' "$SL_STATE/servers.json" 2>/dev/null; }
sl_lane rep working
printf 'Try http://localhost:%s/cart?token=abc or http://127.0.0.1:%s, not http://localhost:%s, https://a.example.test:%s or http://localhost.example.test:%s.\n' "$SL_ONE" "$SL_ONE" "$SL_SHUT" "$SL_TWO" "$SL_TWO" >"$SL_TMP/rep.md"
out="$(sl_report rep --result pass --ref abc1234)"
check "it is registered, and one line says it" "SERVER ADDED local - rep  http://localhost:$SL_ONE" "$out"
check "the report itself is recorded" "REPORTED rep impl pass" "$out"
check_eq "once, with its lane, and only the address (no path, no key)" "local:rep:rep:http://localhost:$SL_ONE" "$(sl_urls)"
sl_lane rep2 working
printf 'http://0.0.0.0:%s and http://localhost:%s\n' "$SL_TWO" "$SL_ONE" >"$SL_TMP/rep2.md"
sl servers add --type local --id rep2 --repo "$SL_SHOP" --lane rep2 --link "http://localhost:$SL_SHUT" >/dev/null
out="$(sl_report rep2 --result question --ref "$SL_TMP/rep2.md" --ask "NEED DECISION: is it right?")"
check "a second server of a lane has its port in its id; one that is in the list is not added" "SERVER ADDED local - rep2-$SL_TWO  http://127.0.0.1:$SL_TWO" "$out"
check_eq "... three servers" "3" "$(jq '.servers | length' "$SL_STATE/servers.json")"
rm -f "${SL_STATE:?}/servers.json"
sl_lane rep3 working
: >"$SL_TMP/rep3.md"
out="$(sl_report rep3 --result question --ref "$SL_TMP/rep3.md" --ask "NEED DECISION: look at http://localhost:$SL_ONE")"
check "the ask of a question counts too" "SERVER ADDED local - rep3" "$out"
rm -f "${SL_STATE:?}/servers.json"
sl_lane rep4 closed
cp "$SL_TMP/rep.md" "$SL_TMP/rep4.md"
sl_report rep4 --result pass --ref abc1234 >/dev/null
check_eq "a closed lane gets no server" "" "$(sl_urls)"
rm -f "${SL_STATE:?}/servers.json"
mkdir -p "$SL_SHOP/.claude/ui-hub"
printf '%s\n' "$SL_ONE" >"$SL_SHOP/.claude/ui-hub/port"
sl_lane rep5 working
printf 'answer on http://localhost:%s/ and test http://localhost:%s/\n' "$SL_ONE" "$SL_TWO" >"$SL_TMP/rep5.md"
sl_report rep5 --result question --ref "$SL_TMP/rep5.md" --ask "NEED DECISION: http://localhost:$SL_ONE" >/dev/null
check_eq "the page of the ui-design hub is no server to test" "local:rep5:rep5:http://localhost:$SL_TWO" "$(sl_urls)"
rm -rf "${SL_SHOP:?}/.claude" "${SL_STATE:?}/servers.json"
sl_lane rep6 working
sed -i.bak 's/status: running/status: done/' "$SL_SHOP/.git/herdr-graph/rep6.yaml"
cp "$SL_TMP/rep5.md" "$SL_TMP/rep6.md"
out="$(sl_report rep6 --result pass --ref def5678)"
check "a late report" "LATE rep6 impl pass" "$out"
check "... adds its servers too" "SERVER ADDED local - rep6 " "$out"
kill "$SL_PERL" 2>/dev/null; wait "$SL_PERL" 2>/dev/null

rm -rf "${SL_TMP:?}"
