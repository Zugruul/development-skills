#!/usr/bin/env bash
# section-serversinput.sh -- sourced by run-tests.sh; do not run standalone.
# servers.sh: many servers at once (apply), what is refused (credentials, bad addresses), how texts are
# cut, and the file itself (a broken one, writers at once).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

SV_TMP="$(cd "$(mktemp -d)" && pwd -P)"
SV_STATE="$SV_TMP/state/herdr-graph"
mkdir -p "$SV_TMP/plain"
# sv DIR ARGS...: servers.sh in the folder DIR, with no state check of its own (section-serverscheck.sh tests it)
sv() { local d="$1"; shift; (cd "$d" && env XDG_STATE_HOME="$SV_TMP/state" HERDR_GRAPH_SERVERS_CHECK=off NO_COLOR=1 bash "$PLUGIN/scripts/servers.sh" "$@" 2>&1); }
svj() { jq -c "$1" "$SV_STATE/servers.json"; }
sv_reset() { rm -f "${SV_STATE:?}/servers.json" "${SV_STATE:?}/servers-state.json" "${SV_STATE:?}/servers-allow"; }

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

echo "== servers: apply, the worktree =="
sv_reset
mkdir -p "$SV_TMP/plain/wt"
sv "$SV_TMP/plain" apply <<<'{"servers":[{"type":"local","id":"rel","worktree":"wt"}]}' >/dev/null
check_eq "a relative worktree is stored as an absolute path" "\"$SV_TMP/plain/wt\"" "$(svj '.servers[0].worktree')"
sv "$SV_TMP" check >/dev/null
check_eq "a check from another folder keeps the server" "1" "$(svj '.servers | length')"
before="$(svj .)"
out="$(sv "$SV_TMP/plain" apply <<<'{"servers":[{"type":"x","id":"new"},{"type":"local","id":"lost","worktree":"/not/here"}]}')"; rc=$?
check_rc "a worktree that is no folder refuses all" 2 "$rc"
check "it names the server" "local - lost" "$out"
check_eq "nothing is stored" "$before" "$(svj .)"

echo "== servers: a large input =="
sv_reset
jq -cn '{servers: [range(100) | {type: "t", id: "s\(.)", items: [range(10) as $i | {text: "\($i) \("x" * 190)"}]}]}' >"$SV_TMP/large.json"
check_eq "the input is larger than one argument can be" "true" "$([ "$(wc -c <"$SV_TMP/large.json")" -gt 200000 ] && echo true)"
sv "$SV_TMP/plain" apply <"$SV_TMP/large.json" >/dev/null
check_rc "apply takes it" 0 $?
check_eq "each server is there" "100" "$(svj '.servers | length')"
sv_reset
# 400000 characters, 1200000 bytes: more than the panel reads
jq -cn '{servers: [range(200) | {type: "t", id: "s\(.)", items: [range(10) as $i | {text: "\($i) \("商" * 197)"}]}]}' >"$SV_TMP/wide.json"
sv "$SV_TMP/plain" apply <"$SV_TMP/wide.json" >/dev/null
check_rc "apply: the limit of the input counts bytes" 2 $?
check_eq "... and nothing is stored" "false" "$([ -e "$SV_STATE/servers.json" ] && echo true || echo false)"
jq -c '.servers |= .[:120]' "$SV_TMP/wide.json" | sv "$SV_TMP/plain" apply >/dev/null
check_rc "a part of it fits" 0 $?
before="$(cksum <"$SV_STATE/servers.json")"
jq -c '.servers |= .[120:]' "$SV_TMP/wide.json" | sv "$SV_TMP/plain" apply >/dev/null
check_rc "the limit of the file counts bytes" 6 $?
check_eq "... and the file is as it was" "$before" "$(cksum <"$SV_STATE/servers.json")"

echo "== servers: what is refused =="
sv_reset
sv "$SV_TMP/plain" add --type ephemeral --id s --link https://a.example.test >/dev/null
sv "$SV_TMP/plain" item add --type ephemeral --id s --text one >/dev/null
before="$(<"$SV_STATE/servers.json")"
S="hunter2hunter2"
sv_no() { # name, args...: refused with 2, nothing stored, the value never printed
    local n="$1" o rc; shift
    o="$(sv "$SV_TMP/plain" "$@")"; rc=$?
    check_rc "refused: $n" 2 "$rc"
    check_absent "refused: $n: the value is not printed" "$S" "$o"
    check_eq "refused: $n: nothing is stored" "$before" "$(<"$SV_STATE/servers.json")"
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
for u in $'https://a.example.test\n' $'https://a.example.test/x\ny' $'\nhttps://a.example.test' 'ftp://a.example.test' 'javascript:alert(1)' 'file:///etc/passwd' 'https://' 'https://a b' 'https://a.example.test/"x' 'https://a.example.test\@b.example.test'; do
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
check_eq "apply: nothing is stored" "$before" "$(<"$SV_STATE/servers.json")"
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
