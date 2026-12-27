#!/usr/bin/env bash
# section-images.sh -- sourced by run-tests.sh; do not run standalone.
# The images of a note, from the request to the agent: the hub checks and saves them, the answer
# names each file under its note, and answers, --consume, the index and a restore keep them.
# The handlers are driven with raw HTTP on stdin; stubs stand in for each server: no port is bound.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/ui-design/tests/run-tests.sh" >&2; exit 2; }
echo "== images (the images of a note, on the hub and in the index) =="

HUB="$PLUGIN/scripts/ui-hub.sh"
HANDLER="$PLUGIN/scripts/src/hub-handler.sh"
_imtmp="$(mktemp -d)"
_im_saved=()
for _v in UI_HUB_STATE UI_INDEX_STATE UI_INDEX_OFF UI_INDEX_SEND UI_INDEX_PORT UI_HUB_PORT UI_HUB_PROBE STUB_SOCAT_DIR STUB_SERVER_DIR PATH; do
    _im_saved+=("$_v=${!_v-__unset__}")
done
export UI_HUB_STATE="$_imtmp/hub" UI_INDEX_OFF=1
mkdir -p "$UI_HUB_STATE"

# the smallest files with the right first bytes (the hub looks at no more), and wrong ones
im_file() { printf '%b' "$2" >"$_imtmp/$1"; }
im_file a.png '\0211PNG\r\n\032\npixels of a'
im_file b.jpg '\0377\0330\0377\0340 a photo'
im_file c.webp 'RIFF\001\001\001\001WEBPVP8 more'
im_file d.gif 'GIF89a moving'
im_file e.svg '<svg xmlns="http://www.w3.org/2000/svg"><text>drawing</text></svg>'
im_file f.html '<!doctype html><p>hello'
im_file g.wav 'RIFF\001\001\001\001WAVEfmt '
b64() { base64 <"$1" | tr -d '\n'; }
# im_body <id> <selection> [<note number> <file>]... -- the JSON that the page sends
im_body() {
    local id="$1" sel="$2" list="$_imtmp/list"
    shift 2; : >"$list"
    while [[ $# -ge 2 ]]; do b64 "$_imtmp/$2" | jq -Rc --argjson n "$1" '{note: $n, data: .}' >>"$list"; shift 2; done
    jq -cn --arg id "$id" --arg s "$sel" --slurpfile i "$list" '{id: $id, selection: $s} + (if $i == [] then {} else {images: $i} end)'
}
im_raw() { # <body file> -- the whole request
    printf 'POST /api/answer HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\nContent-Length: %s\r\n\r\n' "$(wc -c <"$1" | tr -d ' ')"
    cat "$1"
}
im_post() { # <body> -- one answer through the handler
    printf '%s' "$1" >"$_imtmp/body"
    im_raw "$_imtmp/body" | UI_HUB_STATE_DIR="$UI_HUB_STATE" bash "$HANDLER"
}
im_get() { printf 'GET %s HTTP/1.0\r\n\r\n' "$1" | UI_HUB_STATE_DIR="$UI_HUB_STATE" bash "$HANDLER"; }
im_json() { awk 'body { print } /^\r?$/ { body = 1 }'; }
im_card() { echo "<body>$1</body>" >"$_imtmp/p.html"; bash "$HUB" ask "$1" "Card $1" "$_imtmp/p.html" >/dev/null 2>&1; }
im_count() { find "$UI_HUB_STATE/images" -type f 2>/dev/null | wc -l | tr -d ' '; }
im_left() { find "$UI_HUB_STATE" -maxdepth 1 -name '.in.*' | wc -l | tr -d ' '; }
SEL=$'### UI selection — shop\n- Favorite: (none picked)\n- Element notes:\n  - Option A [div > button.buy] "Buy": bigger\n    - State: Cards = 4\n    - Element: test id a-buy\n  - Option A [div > p] "Total": bolder\n- Notes: calm\nand quiet'

# --- no image: the answer is as before, byte for byte -------------------------
im_card none
out="$(im_post "$(im_body none "$SEL")")"
check "an answer with no image is accepted" '{"ok": true}' "$out"
_t="$(jq .answered "$UI_HUB_STATE/outbox/none.json")"
printf '%s' "$(jq --indent 1 --arg s "$SEL" --argjson t "$_t" '. + {selection: $s, answered: $t}' "$UI_HUB_STATE/archive/asked/none.json")" >"$_imtmp/want"
cmp -s "$_imtmp/want" "$UI_HUB_STATE/outbox/none.json"; check_rc "and its file is as it was, byte for byte" 0 $?
r=NONE; [[ -e "$UI_HUB_STATE/images" ]] && r=MADE
check "and makes no folder for images" NONE "$r"
im_card empty
im_post "$(im_body empty "$SEL" | jq -c '.images = []')" >/dev/null
check "an empty list of images is no image" "false" "$(jq 'has("images")' "$UI_HUB_STATE/outbox/empty.json")"
check "nothing of a request stays behind" 0 "$(im_left)"

# a page of an older template opens and sends on this hub
bash "$HUB" ask old "Card old" "$FIX/legacy-page.html" >/dev/null 2>&1
_len="$(wc -c <"$FIX/legacy-page.html" | tr -d ' ')"
check "an old page opens" "Content-Length: $_len" "$(im_get /decision/old)"
check "and sends" '{"ok": true}' "$(im_post "$(jq -cn --arg s "$SEL" '{id: "old", selection: $s, keep: false}')")"
check "its text arrives as it is" "$(tr '\n' '|' <<<"$SEL")" "$(jq -r .selection "$UI_HUB_STATE/outbox/old.json" | tr '\n' '|')"

# --- one image, several images ------------------------------------------------
im_card one
out="$(im_post "$(im_body one "$SEL" 1 a.png)")"
check "an answer with one image is accepted" '"ok": true' "$out"
_sel="$(jq -r .selection "$UI_HUB_STATE/outbox/one.json")"
_p="$(sed -n 's/^    - Image: //p' <<<"$_sel")"
check "its file is in the state folder of the hub, under the card" "/hub/images/one/" "$_p"
check "the path is absolute" "/" "${_p:0:1}"
cmp -s "$_imtmp/a.png" "$_p"; check_rc "and the file holds the same bytes" 0 $?
check "the line stands under its note, after the state and the element" "- Element: test id a-buy|    - Image: /" "$(tr '\n' '|' <<<"$_sel")"
check "the rest of the text stays" "$(tr '\n' '|' <<<"$SEL")" "$(grep -v '^    - Image: ' <<<"$_sel" | tr '\n' '|')"
check "the JSON names the file too" "1 $_p image/png $(wc -c <"$_imtmp/a.png" | tr -d ' ')" "$(jq -r '.images[] | "\(.note) \(.path) \(.type) \(.bytes)"' "$UI_HUB_STATE/outbox/one.json")"
im_card many
out="$(im_post "$(im_body many "$SEL" 2 b.jpg 1 a.png 2 c.webp 2 d.gif)")"
_sel="$(jq -r .selection "$UI_HUB_STATE/outbox/many.json")"
check "several images: all are saved" 4 "$(find "$UI_HUB_STATE/images/many" -type f | wc -l | tr -d ' ')"
check "each one under its own note" "buy .png total .jpg .webp .gif " "$(awk '/"Buy"/ { printf "buy " } /"Total"/ { printf "total " } /- Image: / { sub(/.*\./, "."); printf "%s ", $0 }' <<<"$_sel")"
r=ALL; while IFS= read -r _p; do [[ -f "$_p" ]] || r="MISSING $_p"; done < <(jq -r '.images[].path' "$UI_HUB_STATE/outbox/many.json")
check "and each path is a file" ALL "$r"
check "the free text after the notes is not touched" "- Notes: calm|and quiet" "$(tr '\n' '|' <<<"$_sel")"

# --- plain words ----------------------------------------------------------------
out="$(im_get /decision/many)"
check "the answered page: a note says that it has one image" 'Your note on “Buy”: bigger (1 image)' "$out"
check "or three" 'Your note on “Total”: bolder (3 images)' "$out"
check "the page gets the number too" 'data-images="3"' "$out"
check_absent "a path is no line of its own" '<li>Image' "$out"
check_absent "a note without images says nothing of images" 'data-images' "$(im_get /decision/none)"
check "the state says that this hub takes images, and how large" 'number number number' "$(im_get /api/state | im_json | jq -r '.images | "\(.one | type) \(.all | type) \(.count | type)"')"

# --- what the hub refuses: nothing is saved, the card still waits -----------------
im_card bad
_n="$(im_count)"
im_no() { # <name> <code> <words> <body>
    local out
    out="$(im_post "$4")"
    check "$1: refused" "HTTP/1.0 $2" "$out"
    check "$1: in words" "$3" "$out"
    check "$1: nothing is saved" "$_n" "$(im_count)"
    check "$1: the card still waits" WAITS "$( [[ -f "$UI_HUB_STATE/inbox/bad.json" && ! -f "$UI_HUB_STATE/outbox/bad.json" ]] && echo WAITS || echo GONE)"
}
_type="not a PNG, JPEG, WebP or GIF"
im_no "an SVG" 415 "$_type" "$(im_body bad "$SEL" 1 e.svg)"
im_no "an HTML page" 415 "$_type" "$(im_body bad "$SEL" 1 f.html)"
im_no "a sound with the first bytes of WebP" 415 "$_type" "$(im_body bad "$SEL" 1 g.wav)"
im_no "a good image with a bad one" 415 "$_type" "$(im_body bad "$SEL" 1 a.png 2 e.svg)"
im_no "a type that lies" 415 "$_type" "$(im_body bad "$SEL" 1 e.svg | jq -c '.images[0] += {type: "image/png", name: "x.png"}')"
im_no "an image that is no base64" 400 "cannot be read" "$(im_body bad "$SEL" 1 a.png | jq -c '.images[0].data = "%%%"')"
im_no "an image without data" 400 "cannot be read" "$(im_body bad "$SEL" 1 a.png | jq -c 'del(.images[0].data)')"
im_no "a list that is no list" 400 "cannot be read" "$(im_body bad "$SEL" 1 a.png | jq -c '.images = "x"')"
im_no "a note that is not there" 400 "no such note" "$(im_body bad "$SEL" 3 a.png)"
im_no "too many images" 413 "too many images" "$(im_body bad "$SEL" 1 a.png | jq -c '.images[0] as $i | .images = [range(21) | $i]')"
im_large() { jq -Rcn --arg s "$SEL" --slurpfile d "$1" --argjson n "$2" '{id: "bad", selection: $s, images: [range($n) | {note: 1, data: $d[0]}]}'; }
im_zeros() { { cat "$_imtmp/a.png"; head -c "$1" /dev/zero; } >"$2"; }
im_zeros 5242880 "$_imtmp/large.png"; b64 "$_imtmp/large.png" | jq -R . >"$_imtmp/large"
im_no "an image that is too large" 413 "too large" "$(im_large "$_imtmp/large" 1)"
im_zeros 5000000 "$_imtmp/big.png"; b64 "$_imtmp/big.png" | jq -R . >"$_imtmp/big"
im_no "images that are too large together" 413 "too large" "$(im_large "$_imtmp/big" 5)"
out="$(printf 'POST /api/answer HTTP/1.1\r\nContent-Length: 99999999999999999999\r\n\r\n{}' | UI_HUB_STATE_DIR="$UI_HUB_STATE" bash "$HANDLER")"
check "a body with a senseless size is refused" "HTTP/1.0 413" "$out"
check "nothing of a refused request stays behind" 0 "$(im_left)"
# a name from the page is no path
out="$(im_post "$(im_body ../../evil "$SEL" 1 a.png)")"
check "a card id with a path in it takes no image" "HTTP/1.0 400" "$out"
check "and nothing is written outside" 0 "$(find "$_imtmp" -name '*evil*' | wc -l | tr -d ' ')"
im_card named
im_post "$(im_body named "$SEL" 1 a.png | jq -c '.images[0] += {name: "../../../evil.sh", path: "/tmp/evil"}')" >/dev/null
check "the hub makes the file name itself" OK "$(jq -r '.images[0].path' "$UI_HUB_STATE/outbox/named.json" | grep -Eq '/images/named/[0-9]+-[0-9]+-[0-9]+\.png$' && echo OK)"
check_absent "and does not take the name of the page" evil "$(cat "$UI_HUB_STATE/outbox/named.json")"
# some MB go through as they are
im_card mb
im_large "$_imtmp/big" 2 | jq -c '.id = "mb"' >"$_imtmp/mb"
out="$(im_raw "$_imtmp/mb" | UI_HUB_STATE_DIR="$UI_HUB_STATE" bash "$HANDLER")"
check "a body of 13 MB is accepted" '"ok": true' "$out"
cmp -s "$_imtmp/big.png" "$(jq -r '.images[1].path' "$UI_HUB_STATE/outbox/mb.json")"; check_rc "with each byte" 0 $?

# --- answers, consume, a kept answer ----------------------------------------------
_p="$(jq -r '.images[0].path' "$UI_HUB_STATE/outbox/one.json")"
check "answers names the file" "$_p" "$(bash "$HUB" answers --id one | jq -r '.images[0].path')"
check "answers --consume too" "$_p" "$(bash "$HUB" answers --consume --id one | jq -r '.images[0].path')"
check "the file stays after the final answer and after consume" STAYS "$( [[ -f "$_p" ]] && echo STAYS)"
check "and the archive names it" "$_p" "$(jq -r '.images[0].path' "$UI_HUB_STATE/archive/answers/one.json")"
im_card keep
im_post "$(im_body keep "$SEL" 1 a.png | jq -c '.keep = true')" >/dev/null
check "a kept answer has its images too" "/images/keep/" "$(bash "$HUB" answers --id keep | jq -r '.images[0].path')"

# --- each server gives the same answer ----------------------------------------------
im_body srv "$SEL" 1 a.png 2 b.jpg >"$_imtmp/srv"; im_raw "$_imtmp/srv" >"$_imtmp/srv.req"
export UI_HUB_PROBE="$FIX/stub-probe/probe" STUB_SOCAT_DIR="$_imtmp/socat" STUB_SERVER_DIR="$_imtmp/server"
mkdir -p "$STUB_SOCAT_DIR" "$STUB_SERVER_DIR"
for _s in socat node python3; do
    rm -f "$_imtmp/hub/outbox/srv.json" "$_imtmp/socat/response" "$_imtmp/server/response"; im_card srv
    _so="$FIX/stub-socat/socat" _no="$FIX/stub-server/server" _res="$_imtmp/server/response"
    if [[ $_s == socat ]]; then _res="$_imtmp/socat/response"; else _so=/nonexistent/socat; fi
    [[ $_s == python3 ]] && _no=/nonexistent/node
    out="$(UI_HUB_SOCAT="$_so" UI_HUB_NODE="$_no" UI_HUB_PYTHON="$FIX/stub-server/server" STUB_SOCAT_REQUEST="$_imtmp/srv.req" STUB_SERVER_REQUEST="$_imtmp/srv.req" \
        bash "$HUB" start --port $((20000 + RANDOM % 20000)))"
    check "$_s: it runs" "SERVER $_s" "$out"
    for _ in $(seq 1 50); do [[ -s "$_res" ]] && break; sleep 0.1; done
    check "$_s: the answer is accepted" '"ok": true' "$(cat "$_res" 2>/dev/null)"
    r=SAME; for _k in 0:a.png 1:b.jpg; do cmp -s "$_imtmp/${_k#*:}" "$(jq -r ".images[${_k%%:*}].path" "$_imtmp/hub/outbox/srv.json")" || r="OTHER $_k"; done
    check "$_s: both files have the same bytes" SAME "$r"
    bash "$HUB" stop >/dev/null
done

# --- the index keeps them, and a restore gives them back -----------------------------
export UI_INDEX_STATE="$_imtmp/index" UI_INDEX_OFF=0 UI_INDEX_SEND="$FIX/stub-index/send"
export UI_INDEX_PORT=$((20000 + RANDOM % 10000)) UI_HUB_PORT=$((30000 + RANDOM % 10000))
export UI_HUB_STATE="$_imtmp/hub-i" PATH="$FIX/stub-socat:$PATH"
bash "$HUB" start --port auto >/dev/null
im_card saved
im_post "$(im_body saved "$SEL" 1 a.png 2 b.jpg)" >/dev/null
_p="$(jq -r '.images[1].path' "$UI_HUB_STATE/outbox/saved.json")"
check "the index keeps a copy of each image" 2 "$(find "$UI_INDEX_STATE/saved/saved/images" -type f 2>/dev/null | wc -l | tr -d ' ')"
check "the list says how many images a note has" "bigger (1 image)" "$(printf 'GET /api/index HTTP/1.0\r\n\r\n' | UI_INDEX_STATE_DIR="$UI_INDEX_STATE" bash "$PLUGIN/scripts/src/index-handler.sh" | im_json | jq -r '.entries[0].answer.lines[].text')"
UI_INDEX_SEND=false UI_INDEX_TTL=0 bash "$HUB" keepalive --once >/dev/null
bash "$HUB" stop >/dev/null
check "a teardown deletes no image" STAYS "$( [[ -f "$_p" ]] && echo STAYS)"
# the hub's own copy is lost
mkdir -p "$_imtmp/lost"; mv "$_imtmp/hub-i/images" "$_imtmp/hub-i/outbox/saved.json" "$_imtmp/lost/"
out="$(bash "$PLUGIN/scripts/ui-index.sh" restore --id saved)"
check "restore gives the answer back" "answers restored 1" "$out"
cmp -s "$_imtmp/b.jpg" "$_p"; check_rc "and each image, at the path that the answer names" 0 $?
bash "$HUB" stop >/dev/null

for _kv in "${_im_saved[@]}"; do
    if [[ "${_kv#*=}" == __unset__ ]]; then unset "${_kv%%=*}"; else export "${_kv%%=*}=${_kv#*=}"; fi
done
unset -f im_file im_body im_raw im_post im_get im_json im_card im_count im_left im_no im_large im_zeros b64
rm -rf "${_imtmp:?}"
