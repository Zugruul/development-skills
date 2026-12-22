#!/usr/bin/env bash
# section-servers.sh -- sourced by run-tests.sh; do not run standalone.
# servers.sh: the servers of the graph panel (SERVERS): the commands, who is the same server, a
# registration that is sent again, and what is refused.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SV_TMP="$(cd "$(mktemp -d)" && pwd -P)"
SV_STATE="$SV_TMP/state/herdr-graph"
mkdir -p "$SV_TMP/plain" "$SV_TMP/a" "$SV_TMP/b"
for r in a/shop b/blog; do
    git init -q -b main "$SV_TMP/$r" && git -C "$SV_TMP/$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
done
SV_SHOP="$SV_TMP/a/shop" SV_BLOG="$SV_TMP/b/blog"
git -C "$SV_SHOP" worktree add -q "$SV_TMP/wt-search" -b feat-search
# sv DIR ARGS...: servers.sh in the folder DIR, with no state check of its own (section-serverscheck.sh tests it)
sv() { local d="$1"; shift; (cd "$d" && env XDG_STATE_HOME="$SV_TMP/state" HERDR_GRAPH_SERVERS_CHECK=off NO_COLOR=1 bash "$PLUGIN/scripts/servers.sh" "$@" 2>&1); }
svj() { jq -c "$1" "$SV_STATE/servers.json"; }
sv_reset() { rm -f "${SV_STATE:?}/servers.json" "${SV_STATE:?}/servers-state.json" "${SV_STATE:?}/servers-allow"; }

echo "== servers: the simple case and each command =="
out="$(sv "$SV_TMP/plain" list)"
check "list: no server says how to add one" "servers.sh add --type" "$out"
out="$(sv "$SV_TMP/plain" add --type ephemeral --id pr-1234 --link https://pr-1234.example.test)"
check_rc "add: one command is enough" 0 $?
check "add: it names the server" "ADDED ephemeral - pr-1234" "$out"
check_eq "add: a link with no label is app" '[["app","https://pr-1234.example.test"]]' "$(svj '[.servers[0].links[] | [.label, .url]]')"
check_eq "add: outside a repository, no project" '["","","",""]' "$(svj '.servers[0] | [.project, .repo, .worktree, .lane]')"
sv "$SV_TMP/plain" add --type ephemeral --id pr-1234 --version v1 --lane feat-x --until 2099-01-01T00:00:00Z \
    --link "pull request=https://git.example.test/shop/pull/12?tab=files" --check app >/dev/null
check_eq "add: known fields change, the links stay" '["v1","feat-x","2099-01-01T00:00:00Z",2]' "$(svj '.servers[0] | [.version, .lane, .until, (.links | length)]')"
check_eq "add: a label may hold a space, and the URL an =" '"https://git.example.test/shop/pull/12?tab=files"' "$(svj '.servers[0].links[1].url')"
check_eq "add --check: that link gives the state" '["app"]' "$(svj '[.servers[0].links[] | select(.check == true) | .label]')"
T=(--type ephemeral --id pr-1234)
sv "$SV_TMP/plain" link add "${T[@]}" --label logs --url https://logs.example.test/x --check >/dev/null
check_eq "link add --check: at most one link has it" '["logs"]' "$(svj '[.servers[0].links[] | select(.check == true) | .label]')"
sv "$SV_TMP/plain" link del "${T[@]}" --label logs >/dev/null
check_eq "link del: the others stay" '["app","pull request"]' "$(svj '[.servers[0].links[].label]')"
sv "$SV_TMP/plain" link del "${T[@]}" --label logs >/dev/null
check_rc "link del: no such label exits 6" 6 $?
out="$(sv "$SV_TMP/plain" item add "${T[@]}" --text "Search finds a product")"
check "item add: it prints the id" "ITEM 1" "$out"
sv "$SV_TMP/plain" item add "${T[@]}" --text Payment --cannot "no test card here" >/dev/null
sv "$SV_TMP/plain" item add "${T[@]}" --text "Sort by newest" >/dev/null
sv "$SV_TMP/plain" item tick "${T[@]}" --item 1 >/dev/null
check_eq "item tick: the version is kept with it" '"v1"' "$(svj '.servers[0].items[0].tick.version')"
out="$(sv "$SV_TMP/plain" item tick "${T[@]}" --item 2)"; rc=$?
check_rc "item tick: an item that cannot be tested is refused" 6 "$rc"
check "item tick: it says why" "no test card here" "$out"
sv "$SV_TMP/plain" item tick "${T[@]}" --item 9 >/dev/null
check_rc "item tick: no such item exits 6" 6 $?
sv "$SV_TMP/plain" item tick "${T[@]}" --item 3 --version v0 >/dev/null
check_rc "item tick: a tick for another version is refused" 6 $?
check_eq "item tick: the refused one is not ticked" "null" "$(svj '.servers[0].items[2].tick')"
out="$(sv "$SV_TMP/plain" list)"
check "list: the server, its state and its count" "ephemeral - pr-1234  unknown  1/2" "$out"
check "list: a link" "https://pr-1234.example.test" "$out"
check "list: a ticked item" "[x] 1 Search finds a product" "$out"
check "list: an item that cannot be tested" "Payment (cannot be tested here: no test card here)" "$out"
sv "$SV_TMP/plain" item set "${T[@]}" --item 2 --can >/dev/null
check_eq "item set --can: the reason is gone" "null" "$(svj '.servers[0].items[1].cannot')"
sv "$SV_TMP/plain" item set "${T[@]}" --item 1 --text "Search finds two products" >/dev/null
check_eq "item set --text: the tick is gone" "null" "$(svj '.servers[0].items[0].tick')"
sv "$SV_TMP/plain" item tick "${T[@]}" --item 1 >/dev/null
sv "$SV_TMP/plain" item untick "${T[@]}" --item 1 >/dev/null
check_eq "item untick" "null" "$(svj '.servers[0].items[0].tick')"
sv "$SV_TMP/plain" item del "${T[@]}" --item 3 >/dev/null
sv "$SV_TMP/plain" item add "${T[@]}" --text "Sort by price" >/dev/null
check_eq "item del: its id is never used again" '[1,2,4]' "$(svj '[.servers[0].items[].id]')"
sv "$SV_TMP/plain" del "${T[@]}" >/dev/null
check_eq "del: the server is gone" "0" "$(svj '.servers | length')"
sv "$SV_TMP/plain" del "${T[@]}" >/dev/null
check_rc "del: no such server exits 6" 6 $?
sv "$SV_TMP/plain" add --type ephemeral --id e --until +2h >/dev/null
check_eq "add --until +2h: a time from now" "true" "$(svj '(.servers[0].until | fromdateiso8601) - now | . > 7100 and . < 7300')"

echo "== servers: hosts to check =="
sv "$SV_TMP/plain" allow PR.example.test >/dev/null
sv "$SV_TMP/plain" allow pr.example.test >/dev/null
check_eq "allow: one line for each host, in lower case" "pr.example.test" "$(sv "$SV_TMP/plain" allow --list)"
for h in '*.example.test' 'https://x.example.test' 'x.example.test:80' 'a b' '-x'; do
    sv "$SV_TMP/plain" allow "$h" >/dev/null
    check_rc "allow: refused: $h" 2 $?
done
sv "$SV_TMP/plain" allow --del pr.example.test >/dev/null
check_eq "allow --del" "" "$(sv "$SV_TMP/plain" allow --list)"

echo "== servers: which server is meant =="
sv_reset
sv "$SV_TMP/wt-search" add --type local --id web --lane feat --link http://127.0.0.1:3000 >/dev/null
check_eq "local: project, primary checkout and worktree of the current folder" "[\"shop\",\"$SV_SHOP\",\"$SV_TMP/wt-search\"]" "$(svj '.servers[0] | [.project, .repo, .worktree]')"
sv "$SV_BLOG" add --type local --id web --lane feat --link http://127.0.0.1:4000 >/dev/null
check_eq "local: the same id and lane in two repositories are two servers" '["blog","shop"]' "$(svj '[.servers[].project] | sort')"
sv "$SV_BLOG" item add --type local --id web --text one >/dev/null
check_eq "a command takes the server of the current repository" '[["blog",1],["shop",0]]' "$(svj '[.servers[] | [.project, (.items | length)]] | sort')"
out="$(sv "$SV_TMP/plain" item add --type local --id web --text two)"; rc=$?
check_rc "a command that matches two servers is refused" 6 "$rc"
check "it lists the first match" "$SV_SHOP" "$out"
check "it lists the second match" "$SV_BLOG" "$out"
check "it asks for the repository or the project" "--repo or --project" "$out"
sv "$SV_TMP/plain" item add --type local --id web --text two --repo "$SV_SHOP" >/dev/null
check_rc "--repo names one of them" 0 $?
sv "$SV_TMP/plain" add --type local --id web --version v2 >/dev/null
check_rc "add with no repository and two matches is refused" 6 $?
sv "$SV_SHOP" add --type local --id plain-main >/dev/null
check_eq "local in the primary checkout: no worktree" '""' "$(svj '.servers[] | select(.id == "plain-main") | .worktree')"
sv "$SV_TMP/plain" add --type ephemeral --id pr-1234 --project shop >/dev/null
sv "$SV_TMP/plain" add --type ephemeral --id pr-1234 --project blog >/dev/null
check_eq "ephemeral: one id in two projects is two servers" "2" "$(svj '[.servers[] | select(.id == "pr-1234")] | length')"
sv "$SV_TMP/plain" item add --type ephemeral --id pr-1234 --project blog --text x >/dev/null
check_eq "--project names one of them" '[["blog",1],["shop",0]]' "$(svj '[.servers[] | select(.id == "pr-1234") | [.project, (.items | length)]] | sort')"

echo "== servers: an entry with no project or repository gets it later (both orders) =="
sv_reset
sv "$SV_TMP/plain" add --type ephemeral --id pr-1 --link https://a.example.test >/dev/null
sv "$SV_TMP/plain" item add --type ephemeral --id pr-1 --text t >/dev/null
sv "$SV_TMP/plain" item tick --type ephemeral --id pr-1 --item 1 >/dev/null
sv "$SV_SHOP" add --type ephemeral --id pr-1 --link https://a.example.test >/dev/null
check_eq "ephemeral, home first: still one, now of shop, its tick kept" '[1,"shop",true]' "$(svj '[(.servers | length), .servers[0].project, (.servers[0].items[0].tick != null)]')"
sv "$SV_TMP/plain" add --type ephemeral --id pr-1 >/dev/null
check_eq "ephemeral, then home again: still one, still of shop" '[1,"shop"]' "$(svj '[(.servers | length), .servers[0].project]')"
sv "$SV_BLOG" add --type ephemeral --id pr-1 >/dev/null
check_eq "ephemeral: a project that is set is never taken over" '["blog","shop"]' "$(svj '[.servers[].project] | sort')"
sv_reset
sv "$SV_TMP/plain" add --type local --id web >/dev/null
sv "$SV_SHOP" add --type local --id web >/dev/null
check_eq "local, home first: still one, now of that repository" "[1,\"$SV_SHOP\"]" "$(svj '[(.servers | length), .servers[0].repo]')"
sv "$SV_TMP/plain" add --type local --id web >/dev/null
check_eq "local, then home again: still one" "[1,\"$SV_SHOP\"]" "$(svj '[(.servers | length), .servers[0].repo]')"

echo "== servers: the same registration again =="
sv_reset
sv_reg() { sv "$SV_SHOP" add --type ephemeral --id pr-2 --version "$1" --link https://a.example.test --link logs=https://b.example.test; sv "$SV_SHOP" item add --type ephemeral --id pr-2 --text one; sv "$SV_SHOP" item add --type ephemeral --id pr-2 --text two --cannot "no card"; }
sv_reg v1 >/dev/null
sv "$SV_SHOP" item tick --type ephemeral --id pr-2 --item 1 >/dev/null
before="$(svj .)"
out="$(sv_reg v1)"
check "again: it says that nothing changed" "UNCHANGED" "$out"
check_eq "again: the file is the same" "$before" "$(svj .)"
sv_reg v2 >/dev/null
check_eq "a new version keeps the tick with its old version, and the items" '["v2","v1",2]' "$(svj '.servers[0] | [.version, .items[0].tick.version, (.items | length)]')"
check "list: the old tick is visible, not counted" "0/1" "$(sv "$SV_SHOP" list)"
check "list: and it says so" "[~] 1 one (tested on the version before)" "$(sv "$SV_SHOP" list)"
sv "$SV_SHOP" item add --type ephemeral --id pr-2 --text two --cannot "no test card" >/dev/null
check_eq "item add: a known text gets the new reason, no second item" '[2,"no test card"]' "$(svj '.servers[0] | [(.items | length), .items[1].cannot]')"
sv "$SV_SHOP" add --type ephemeral --id pr-2 --link https://c.example.test >/dev/null
check_eq "a known label gets the new URL" '["https://c.example.test","https://b.example.test"]' "$(svj '[.servers[0].links[].url]')"
sv "$SV_SHOP" add --type ephemeral --id pr-3 --link https://c.example.test --link https://d.example.test >/dev/null
check_rc "two links with one label in one command are refused" 2 $?

echo "== servers: apply =="
sv_reset
sv "$SV_TMP/plain" add --type staging --id keep --project other >/dev/null
SV_IN='{"servers":[{"type":"ephemeral","id":"pr-7","project":"shop","version":"v1","links":[{"label":"app","url":"https://a.example.test"},{"label":"logs","url":"https://b.example.test","check":true}],"items":[{"id":9,"text":"one","tick":{"version":"v1"}},{"text":"two","cannot":"no card"}],"next_item":50}]}'
out="$(sv "$SV_TMP/plain" apply <<<"$SV_IN")"
check "apply: it adds" "ADDED ephemeral - pr-7" "$out"
check "apply: it says what it ignores" "IGNORED" "$out"
check_eq "apply: no tick, its own item ids" '[null,1,3]' "$(svj '.servers[] | select(.id == "pr-7") | [.items[0].tick, .items[0].id, .next_item]')"
sv "$SV_TMP/plain" item tick --type ephemeral --id pr-7 --item 1 >/dev/null
sv "$SV_TMP/plain" item add --type ephemeral --id pr-7 --text three >/dev/null
sv "$SV_TMP/plain" apply <<<"${SV_IN/\"v1\",\"links/\"v2\",\"links}" >/dev/null
check_eq "apply again: ticks, items and servers it does not name stay" '[2,"v2","v1",3]' "$(svj '[(.servers | length)] + (.servers[] | select(.id == "pr-7") | [.version, .items[0].tick.version, (.items | length)])')"
before="$(svj .)"
sv "$SV_TMP/plain" apply <<<'{"servers":[{"type":"x","id":"new"},{"type":"x","id":"bad","links":[{"label":"app","url":"ftp://a"}]}]}' >/dev/null
check_rc "apply: one bad entry refuses all" 2 $?
check_eq "apply: nothing changed" "$before" "$(svj .)"
for bad in 'nope' '[]x' '{"servers":3}' '{"servers":[{"id":"x"}]}' '{"servers":[{"type":"a","id":"x","version":3}]}' '{"servers":[{"type":"a","id":"x","links":[{"label":"a","url":"http://a.test","check":true},{"label":"b","url":"http://b.test","check":true}]}]}'; do
    sv "$SV_TMP/plain" apply <<<"$bad" >/dev/null
    check_rc "apply: bad input is refused: $bad" 2 $?
done
sv "$SV_TMP/plain" list --json >"$SV_TMP/all.json"
sv "$SV_TMP/plain" apply <"$SV_TMP/all.json" >/dev/null
check_eq "apply: what list --json prints changes nothing" "$before" "$(svj .)"

echo "== servers: what is refused =="
sv_reset
sv "$SV_TMP/plain" add --type ephemeral --id s --link https://a.example.test >/dev/null
sv "$SV_TMP/plain" item add --type ephemeral --id s --text one >/dev/null
before="$(svj .)"
S="hunter2hunter2"
sv_no() { # name, args...: refused with 2, nothing stored, the value never printed
    local n="$1" o rc; shift
    o="$(sv "$SV_TMP/plain" "$@")"; rc=$?
    check_rc "refused: $n" 2 "$rc"
    check_absent "refused: $n: the value is not printed" "$S" "$o"
    check_eq "refused: $n: nothing is stored" "$before" "$(svj .)"
}
E=(--type ephemeral --id s)
sv_no "a secret in the type" add --type "token=$S" --id s
sv_no "a secret in the id" add --type ephemeral --id "token=$S"
sv_no "a secret in the project" add "${E[@]}" --project "token=$S"
sv_no "a secret in the lane" add "${E[@]}" --lane "token=$S"
sv_no "a secret in the version" add "${E[@]}" --version "token=$S"
sv_no "a secret in a label" link add "${E[@]}" --label "token: $S" --url https://a.example.test
sv_no "a secret in an item" item add "${E[@]}" --text "log in with password: $S"
sv_no "a secret in a reason" item add "${E[@]}" --text x --cannot "secret=$S"
sv_no "a secret in a changed item" item set "${E[@]}" --item 1 --text "password=$S"
for k in code key sig signature auth jwt token secret password session X-Amz-Credential x-goog-signature access_token; do
    sv_no "a URL with the key $k" link add "${E[@]}" --label l --url "https://a.example.test/?a=1&$k=$S"
done
sv_no "a key in the fragment" link add "${E[@]}" --label l --url "https://a.example.test/#/in?jwt=$S"
sv_no "an encoded key" link add "${E[@]}" --label l --url "https://a.example.test/?%74oken=$S"
sv_no "a key in an encoded address" link add "${E[@]}" --label l --url "https://a.example.test/?to=https%3A%2F%2Fb.example.test%2F%3Fjwt%3D$S"
sv_no "user and password" link add "${E[@]}" --label l --url "https://me:$S@a.example.test"
sv_no "a user" link add "${E[@]}" --label l --url "https://$S@a.example.test"
for u in 'ftp://a.example.test' 'javascript:alert(1)' 'file:///etc/passwd' 'https://' 'https://a b' 'https://a.example.test/"x' 'https://a.example.test\@b.example.test'; do
    sv_no "the address $u" link add "${E[@]}" --label l --url "$u"
done
sv_no "a URL over 2000 characters" link add "${E[@]}" --label l --url "https://a.example.test/$(printf '%02001d' 0)"
out="$(sv "$SV_TMP/plain" item add "${E[@]}" --text "Reset password: the mail arrives")"
check "a normal text that looks like a secret: the message names the server" "ephemeral - s" "$out"
check "... and the field" "item" "$out"
check "... and the word" '"password"' "$out"
check "... and says how to write it" "without : or =" "$out"
check_absent "... and prints no value" "mail arrives" "$out"
out="$(sv "$SV_TMP/plain" apply <<<'{"servers":[{"type":"a","id":"ok"},{"type":"b","id":"two","items":[{"text":"fine"},{"text":"Reset password: the mail"}]}]}')"
check "apply: the message names the server of the text" "b - two" "$out"
check_eq "apply: nothing is stored" "$before" "$(svj .)"
sv_no "an empty id" add --type ephemeral --id " "
sv_no "an unknown option" add "${E[@]}" --nope x
sv_no "a bad end time" add "${E[@]}" --until tomorrow

echo "== servers: texts are cut and cleaned =="
sv_reset
sv "$SV_TMP/plain" add --type "$(printf 'abcdefghij%.0s' 1 2 3)" --id "$(printf 'a\033[31mb\nc')" >/dev/null
check_eq "a type has at most 20 characters" "20" "$(svj '.servers[0].type | length')"
check_eq "an id loses its control characters" '"a [31mb c"' "$(svj '.servers[0].id')"
sv "$SV_TMP/plain" item add --type "$(printf 'abcdefghij%.0s' 1 2 3)" --id "$(printf 'a\033[31mb\nc')" --text "$(printf '%0300d' 0)" >/dev/null
check_rc "the same long names find the server again" 0 $?
check_eq "an item has at most 200 characters" "200" "$(svj '.servers[0].items[0].text | length')"

echo "== servers: the file =="
# shellcheck disable=SC2012  # one known file name
check "servers.json: only the user reads it" "-rw-------" "$(ls -l "$SV_STATE/servers.json" | cut -c1-10)"
sv_reset
for i in 1 2 3 4 5 6 7 8; do sv "$SV_TMP/plain" add --type t --id "s$i" >/dev/null & done
wait
check_eq "eight writers at once: each server is there" "8" "$(svj '.servers | length')"
printf '{"v":1,"servers":[' >"$SV_STATE/servers.json"
out="$(sv "$SV_TMP/plain" add --type t --id x)"; rc=$?
check_rc "a broken file is never written over" 1 "$rc"
check "it names the file" "servers.json" "$out"
check_eq "the broken file is as it was" '{"v":1,"servers":[' "$(cat "$SV_STATE/servers.json")"
rm -rf "${SV_TMP:?}"
