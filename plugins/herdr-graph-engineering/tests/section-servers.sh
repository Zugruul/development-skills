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

echo "== servers: a repository that is not there (any more) still names its server =="
sv_reset
git init -q -b main "$SV_TMP/a/moved" && git -C "$SV_TMP/a/moved" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
sv "$SV_TMP/a/moved" add --type local --id web --lane feat --link http://127.0.0.1:3000 >/dev/null
sv "$SV_TMP/plain" apply <<<'{"servers":[{"type":"local","id":"far","repo":"/not/here/shop","lane":"feat"}]}' >/dev/null
mv "$SV_TMP/a/moved" "$SV_TMP/a/elsewhere"
for s in "web $SV_TMP/a/moved" "far /not/here/shop"; do
    G=(--type local --id "${s%% *}" --repo "${s#* }")
    sv "$SV_TMP/plain" item add "${G[@]}" --text one >/dev/null
    check_rc "${s%% *}: item add --repo" 0 $?
    sv "$SV_TMP/plain" item tick "${G[@]}" --item 1 --version "" >/dev/null
    check_rc "${s%% *}: item tick --repo" 0 $?
    sv "$SV_TMP/plain" link add "${G[@]}" --label logs --url http://127.0.0.1:3001 >/dev/null
    check_rc "${s%% *}: link add --repo" 0 $?
done
sv "$SV_TMP/plain" del --type local --id web --repo "$SV_TMP/a/moved" >/dev/null
check_rc "del --repo" 0 $?
sv "$SV_TMP/plain" lane-renamed --repo /not/here/shop --lane feat --to new >/dev/null
sv "$SV_TMP/plain" lane-closed --repo /not/here/shop --lane new >/dev/null
check_eq "lane-renamed and lane-closed find it too" "0" "$(svj '.servers | length')"
sv "$SV_TMP/plain" add --type local --id far --repo /not/here/shop >/dev/null
check_rc "add: a repository that is not there is refused" 2 $?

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

echo "== servers: the type is the name of the environment =="
sv_reset
for u in http://localhost:3000 http://127.0.0.1:3000 'http://[::1]:3000' http://0.0.0.0:3000 http://app.localhost:3000 http://10.1.2.3 http://172.16.0.9:80 http://172.31.0.9:80 http://192.168.1.5:3000 http://169.254.1.1 'http://[fd00::1]:3000' 'http://[fe80::1]:3000'; do
    out="$(sv "$SV_TMP/plain" add --type ephemeral --id here --link "$u")"; rc=$?
    check_rc "ephemeral on this computer or a private address is refused: $u" 2 "$rc"
    check "... and the message names the right type: $u" "--type local" "$out"
done
check "a private address: the message names the other types too" "production, preview, staging, development" "$(sv "$SV_TMP/plain" add --type ephemeral --id here --link http://10.1.2.3)"
check_eq "nothing is stored" "false" "$([ -e "$SV_STATE/servers.json" ] && echo true || echo false)"
for u in https://pr-1.example.test http://172.32.0.1 http://11.0.0.1 http://localhost.example.test http://10.example.test https://app.cluster.internal; do
    sv "$SV_TMP/plain" add --type ephemeral --id "far" --link "$u" >/dev/null
    check_rc "ephemeral on another host is taken: $u" 0 $?
done
sv "$SV_TMP/plain" add --type ephemeral --id mixed --link http://localhost:3000 --link logs=https://logs.example.test >/dev/null
check_rc "ephemeral with one link of another host is taken" 0 $?
sv "$SV_TMP/plain" add --type ephemeral --id empty >/dev/null
sv "$SV_TMP/plain" link add --type ephemeral --id empty --url http://localhost:3000 >/dev/null
check_rc "link add: the first link of an ephemeral server cannot be of this computer" 2 $?
before="$(svj .)"
sv "$SV_TMP/plain" apply <<<'{"servers":[{"type":"staging","id":"eu"},{"type":"ephemeral","id":"x","links":[{"label":"app","url":"http://localhost:1"}]}]}' >/dev/null
check_rc "apply refuses it too, and all of it" 2 $?
check_eq "... nothing changed" "$before" "$(svj .)"
for t in production preview staging development; do
    out="$(sv "$SV_TMP/plain" add --type "$t" --id shop --link "https://$t.example.test")"
    check_eq "the type $t" "ADDED $t - shop" "$out"
done
out="$(sv "$SV_TMP/plain" add --type local --id web --link https://staging.example.test)"; rc=$?
check_rc "local with only links of another host is stored" 0 "$rc"
check "... with a warning" "WARNING local - web" "$out"
check "apply gives the warning too" "WARNING local - web2" "$(sv "$SV_TMP/plain" apply <<<'{"servers":[{"type":"local","id":"web2","links":[{"label":"app","url":"https://staging.example.test"}]}]}')"
check_absent "local with one link of this computer: no warning" "WARNING" "$(sv "$SV_TMP/plain" add --type local --id web --link dev=http://localhost:3000)"
check_absent "local with no link: no warning" "WARNING" "$(sv "$SV_TMP/plain" add --type local --id bare)"

echo "== servers: an entry that exists keeps its type =="
printf '%s\n' '{"v":1,"servers":[{"type":"ephemeral","id":"old","project":"","repo":"","worktree":"","lane":"","version":"v1","until":"","next_item":1,"links":[{"label":"app","url":"http://localhost:3000"}],"items":[]}]}' >"$SV_STATE/servers.json"
sv "$SV_TMP/plain" add --type ephemeral --id old --version v2 --link http://localhost:3000 >/dev/null
check_rc "a new version of it is taken" 0 $?
check_eq "... and its type stays" '["ephemeral","v2",1]' "$(svj '[.servers[0].type, .servers[0].version, (.servers | length)]')"

echo "== servers: list prints the ports of a local server =="
sv_reset
sv "$SV_TMP/plain" add --type local --id web --link http://localhost:4300 --link api=http://127.0.0.1:4301/x --link docs=http://localhost:4300/docs --link plain=http://localhost/ --link pr=https://git.example.test:8443/1 >/dev/null
sv "$SV_TMP/plain" add --type staging --id eu --link https://eu.example.test:9443 >/dev/null
out="$(sv "$SV_TMP/plain" list)"
check "each port one time, none of another host" "local - web  :4300 :4301 :80  unknown" "$out"
check "a server that is not local shows no port" "staging - eu  unknown" "$out"

echo "== servers: the view contract =="
sv_valid() { jq -r --slurpfile s "$PLUGIN/references/view.schema.json" --arg def "$1" -f "$PLUGIN/tests/view-schema.jq" "$SV_STATE/$2" 2>&1; }
sv "$SV_SHOP" item tick --type ephemeral --id pr-2 --item 1 >/dev/null
check_eq "servers.json validates against \$defs/serversFile" "" "$(sv_valid serversFile servers.json)"
echo '{"v":1,"servers":[{"type":"local"}]}' >"$SV_STATE/bad.json"
check "a server with no id does not" "id" "$(sv_valid serversFile bad.json)"

echo "== servers: the texts for the agents =="
for r in implementer fast-implementer hotfix-implementer atomic-implementer ui-options-designer; do
    id="{lane}"; [ "$r" != ui-options-designer ] || id="{lane}-<screen>"
    check "role $r: registers its servers, with the repository and an id of its lane" "servers.sh add --type local --id $id --repo {repo}" "$(cat "$PLUGIN/roles/$r.md")"
    check "role $r: run comes first, and it is the way to start a server" "Start every server on this computer (a dev server, a preview, \`http.server\`) through \`servers.sh run\`" "$(cat "$PLUGIN/roles/$r.md")"
    check "role $r: add of a local server names its process and its lane" "always with \`--pid\` and \`--lane\`" "$(cat "$PLUGIN/roles/$r.md")"
    check "role $r: a local id is unique in its repository" "A local id is unique in its repository" "$(cat "$PLUGIN/roles/$r.md")"
    for t in production preview staging development ephemeral; do check "role $r: an example of the type $t" "\`$t\` (\`https://" "$(cat "$PLUGIN/roles/$r.md")"; done
    check "role $r: ephemeral is never for this computer" "never a server on this computer" "$(cat "$PLUGIN/roles/$r.md")"
    check "role $r: never permits a host itself" "Never run \`servers.sh allow\` on your own" "$(cat "$PLUGIN/roles/$r.md")"
done
for r in implementer fast-implementer hotfix-implementer atomic-implementer; do
    check "role $r: run registers a server" "servers.sh run" "$(cat "$PLUGIN/roles/$r.md")"
    check "role $r: a server that is not a web page is registered too" "not a web page: \`--port 7777/udp\` in place of \`--link\`" "$(cat "$PLUGIN/roles/$r.md")"
done
check "the chat rules: run is the way to start a server" 'with `servers.sh run --id' "$(cat "$PLUGIN/references/chat-rules.md")"
check "the orchestrate skill names servers.sh" 'servers.sh run' "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check "the orchestrate skill: the chat registers the servers that it starts" "register your servers" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check "the servers skill: a local id is unique in its repository" "A local id is unique in its repository" "$(cat "$PLUGIN/skills/servers/SKILL.md")"
check "the servers skill: a server that is not a web page is registered too" "not a web page: \`--port 7777/udp\` in place of \`--link\`" "$(cat "$PLUGIN/skills/servers/SKILL.md")"
# shellcheck disable=SC2016  # the backticks are Markdown
for f in skills/servers/SKILL.md README.md; do
    for t in local production preview staging development ephemeral; do check "$f: an example of the type $t" "\`$t\` | \`http" "$(grep -E '^\| `[a-z]+` \|' "$PLUGIN/$f" | sed 's/ | [^|]* | `http/ | `http/')"; done
done
check_eq "the servers skill: no angle bracket in its description" "" "$(sed -n 's/^description://p' "$PLUGIN/skills/servers/SKILL.md" | grep '[<>]')"

echo "== servers: a server that is not a web page =="
sv_reset
sv "$SV_TMP/plain" add --type local --id game-udp-7777 --repo "$SV_SHOP" >/dev/null 2>&1
check_eq "add with no link stores it" '["game-udp-7777",0]' "$(svj '.servers[0] | [.id, (.links | length)]')"
sv "$SV_TMP/plain" del --type local --id game-udp-7777 --repo "$SV_SHOP" >/dev/null 2>&1
check_eq "del removes it" 0 "$(svj '.servers | length')"

rm -rf "${SV_TMP:?}"
