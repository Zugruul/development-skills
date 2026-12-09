#!/usr/bin/env bash
# section-browsercheck.sh -- sourced by run-tests.sh; do not run standalone.
# The browser-check node: its role resolves through the lookup, the documented lane graph with a
# browser-check node passes check-pattern.sh, and the router and the orchestrate references name it.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== browser-check: role, lane graph, docs =="

BC_TMP="$(mktemp -d)"
BC_REPO="$BC_TMP/repo"
git init -q -b main "$BC_REPO" && git -C "$BC_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
bc() { (cd "$BC_TMP" && XDG_CONFIG_HOME="$BC_TMP/config" bash "$PLUGIN/scripts/$1.sh" "${@:2}"); }

# the role resolves through the same lookup as every other role
role="$(XDG_CONFIG_HOME="$BC_TMP/config" bash -c '. "$1/scripts/src/common.sh"; resolve roles browser-checker "$2"' _ "$PLUGIN" "$BC_REPO" 2>&1)"
check "browser-checker: the role resolves from the plugin" "roles/browser-checker.md	plugin" "$role"
r="$(cat "$PLUGIN/roles/browser-checker.md" 2>/dev/null)"
check "browser-checker: a read role" "access: read" "$r"
check "browser-checker: the RESULT line contract" 'NODE {node} RESULT: <pass|fail|question> {output_path}' "$r"
for s in "real server template" "fixture data" "real client script" "Stub only the network layer" "127.0.0.1" "file://" "Playwright" \
    "window marker" "exact request body" "computed colour" "Nothing else changed" "timed effect" "Stop the server" \
    "end-to-end test" "controller test" "screenshot"; do
    check "browser-checker: the brief covers '$s'" "$s" "$r"
done
# a fake agent CLI on PATH (as section-graph.sh does): the suite never needs a real one installed
mkdir -p "$BC_TMP/kbin"; printf '#!/bin/sh\n' >"$BC_TMP/kbin/claude"; chmod +x "$BC_TMP/kbin/claude"
check "browser-checker: kind.sh reads the role as read-only" "GUARD brief" "$(PATH="$BC_TMP/kbin:$PATH" bc kind --role browser-checker 2>&1)"

# the lane graph in the reference is a valid pattern with a browser-check node
ref="$PLUGIN/references/browser-check.md"
awk '/^<!-- browser-check-graph -->$/ {f=1; next} f && /^```yaml$/ {g=1; next} g && /^```$/ {exit} g' "$ref" >"$BC_TMP/graph.yaml" 2>/dev/null
check "browser-check: the reference has a lane graph" "browser-check:" "$(cat "$BC_TMP/graph.yaml")"
check "browser-check: the node uses the browser-checker role" "agent: browser-checker" "$(cat "$BC_TMP/graph.yaml")"
check "browser-check: check-pattern.sh accepts the lane graph" "PATTERN OK" "$(bc check-pattern "$BC_TMP/graph.yaml" --repo "$BC_REPO" 2>&1)"
out="$(yq -o=json '.nodes["browser-check"]' "$BC_TMP/graph.yaml" 2>/dev/null)"
check "browser-check: the node is read-only" '"access": "read"' "$out"
check "browser-check: a fail sends the lane back to the implementer" '"on": "fail"' "$out"

# the docs say when to use it
check "router: names the browser-check node" "browser-check" "$(cat "$PLUGIN/references/router.md")"
check "router: points to the reference" "browser-check.md" "$(cat "$PLUGIN/references/router.md")"
check "orchestrate: its routing step reaches the browser-check node" "router.md" "$(cat "$PLUGIN/skills/orchestrate/SKILL.md")"
check "orchestrate references: say how to add the node to a lane graph" "--pattern-file" "$(cat "$PLUGIN/references/browser-check.md")"
check "readme: names the browser-checker role" "browser-checker" "$(plugin_docs)"

echo "== browser-check: video options =="
# three inputs, all off by default: record_video, video_post, video_host
check "video: the lane graph declares the three video inputs" '[idea, record_video, video_post, video_host]' "$(cat "$BC_TMP/graph.yaml")"
for s in "record_video={record_video}" "video_post={video_post}" "video_host={video_host}"; do
    check "video: the node brief carries '$s'" "$s" "$(yq '.nodes["browser-check"].brief' "$BC_TMP/graph.yaml" 2>/dev/null)"
done
out="$(bc lane new --repo "$BC_REPO" --lane bcv0 --pattern-file "$BC_TMP/graph.yaml" --idea x --gate true --workspace w 2>&1)"; rc=$?
check_rc "video: a lane without the video inputs does not start" 2 "$rc"
check "video: it names the missing inputs" "MISSING INPUT: record_video, video_post, video_host" "$out"
bc lane new --repo "$BC_REPO" --lane bcv1 --pattern-file "$BC_TMP/graph.yaml" --idea x --gate true --workspace w \
    --input record_video=off --input video_post=none --input video_host=release >/dev/null 2>&1
check "video: the defaults reach the node brief" "record_video=off, video_post=none, video_host=release" \
    "$(yq '.graph["browser-check"].brief' "$BC_REPO/.git/herdr-graph/bcv1.yaml" 2>/dev/null)"
ref_text="$(cat "$ref")"
check "video: the reference starts a lane with every option off" "--input record_video=off --input video_post=none --input video_host=release" "$ref_text"
for s in "branch" "release" "local" "The default host is \`release\`"; do
    check "video: the reference names the host value '$s'" "$s" "$ref_text"
done
for s in "recordVideo" "record_video" "video_post" "video_host" "exactly \`on\`" "description" "comment" "both" \
    "herdr-graph-media" "commit-tree" "gh release upload" "--draft" "no local path" "\`none\` or empty: \`release\`" "not posted: unknown video host" \
    "not posted: no pull request" "gh pr edit" "gh pr comment" "Never post"; do
    check "video: the role covers '$s'" "$s" "$r"
done
check "video: the router names the video options" "record_video" "$(cat "$PLUGIN/references/router.md")"
check "video: the router names the default host" "default \`release\`" "$(cat "$PLUGIN/references/router.md")"
check "video: the readme names the video options" "record_video" "$(plugin_docs)"

echo "== browser-check: video preflight (Playwright's bundled ffmpeg) =="
# a stub playwright: `install ffmpeg` writes the bundled binary where Playwright keeps it, or fails
VP_BIN="$BC_TMP/vpbin" VP_CACHE="$BC_TMP/ms-playwright"
mkdir -p "$VP_BIN"
cat >"$VP_BIN/playwright" <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"$VP_LOG"
[ "$1 $2" = "install ffmpeg" ] || exit 9
case "${VP_MODE:-ok}" in
    ok) mkdir -p "$PLAYWRIGHT_BROWSERS_PATH/ffmpeg-1011"; printf '#!/bin/sh\n' >"$PLAYWRIGHT_BROWSERS_PATH/ffmpeg-1011/ffmpeg-linux"
        chmod +x "$PLAYWRIGHT_BROWSERS_PATH/ffmpeg-1011/ffmpeg-linux"; echo "FFmpeg playwright build v1011 downloaded to $PLAYWRIGHT_BROWSERS_PATH/ffmpeg-1011" ;;
    fail) echo "Error: download failed: getaddrinfo ENOTFOUND" >&2; exit 1 ;;
    nobinary) echo "nothing installed" ;;
esac
EOF
chmod +x "$VP_BIN/playwright"
# a PATH with the basic tools only, so no real playwright or npx of the machine is reachable
VP_TOOLS="$BC_TMP/vptools"; mkdir -p "$VP_TOOLS"
for t in bash env sh mkdir chmod printf cat grep sed tail uname timeout; do
    p="$(command -v "$t" 2>/dev/null)" && [ -n "$p" ] && [ "${p#/}" != "$p" ] && ln -sf "$p" "$VP_TOOLS/$t"
done
vp() { (cd "$BC_TMP" && PATH="$VP_BIN:$VP_TOOLS" VP_LOG="$BC_TMP/vp.log" PLAYWRIGHT_BROWSERS_PATH="$VP_CACHE" bash "$PLUGIN/scripts/video-preflight.sh" "$@"); }
: >"$BC_TMP/vp.log"
out="$(VP_MODE=ok vp 2>&1)"; rc=$?
check_rc "preflight: ffmpeg installed - exit 0" 0 "$rc"
check "preflight: it runs 'playwright install ffmpeg'" "install ffmpeg" "$(cat "$BC_TMP/vp.log")"
check "preflight: it names the bundled binary" "VIDEO READY $VP_CACHE/ffmpeg-1011/ffmpeg-linux" "$out"
out="$(VP_MODE=nobinary vp 2>&1)"; rc=$?
check_rc "preflight: an installed binary from an earlier run still counts" 0 "$rc"
check "preflight: it finds the binary in the Playwright cache" "VIDEO READY $VP_CACHE/ffmpeg-1011/ffmpeg-linux" "$out"
rm -rf "${VP_CACHE:?}"
out="$(VP_MODE=nobinary vp 2>&1)"; rc=$?
check_rc "preflight: install ran but no binary - exit 3" 3 "$rc"
check "preflight: says the binary is missing" "VIDEO UNAVAILABLE: ffmpeg binary not found after 'playwright install ffmpeg'" "$out"
out="$(VP_MODE=fail vp 2>&1)"; rc=$?
check_rc "preflight: the install fails - exit 3" 3 "$rc"
check "preflight: gives the install error as the reason" "VIDEO UNAVAILABLE: 'playwright install ffmpeg' failed: Error: download failed: getaddrinfo ENOTFOUND" "$out"
check_rc "preflight: one line only, so the node reports it once" 1 "$(grep -c . <<<"$out")"
mv "$VP_BIN/playwright" "$BC_TMP/playwright.stub"
out="$(vp 2>&1)"; rc=$?
check_rc "preflight: no Playwright CLI - exit 3" 3 "$rc"
check "preflight: says no Playwright CLI was found" "VIDEO UNAVAILABLE: no Playwright CLI" "$out"
# shellcheck disable=SC2016  # literal stub script text
printf '#!/usr/bin/env bash\necho "npx $*" >>"$VP_LOG"\n[ "$1 $2" = "--no-install playwright" ] || exit 9\nshift 2; exec "%s" "$@"\n' "$BC_TMP/playwright.stub" >"$VP_BIN/npx"
chmod +x "$VP_BIN/npx"; : >"$BC_TMP/vp.log"
out="$(VP_MODE=ok vp 2>&1)"; rc=$?
check_rc "preflight: falls back to npx" 0 "$rc"
check "preflight: npx runs only the installed Playwright, never a download" "npx --no-install playwright install ffmpeg" "$(cat "$BC_TMP/vp.log")"
rm -f "$VP_BIN/npx"; rm -rf "${VP_CACHE:?}"
# the CLI of the installed version wins: node_modules/.bin/playwright in the harness folder, then --cli
mkdir -p "$BC_TMP/node_modules/.bin" && cp "$BC_TMP/playwright.stub" "$BC_TMP/node_modules/.bin/playwright"
: >"$BC_TMP/vp.log"
out="$(VP_MODE=ok vp 2>&1)"; rc=$?
check_rc "preflight: uses the local node_modules/.bin/playwright" 0 "$rc"
check "preflight: the local CLI ran the install" "install ffmpeg" "$(cat "$BC_TMP/vp.log")"
rm -rf "${BC_TMP:?}/node_modules" "${VP_CACHE:?}"
out="$(VP_MODE=ok vp --cli "$BC_TMP/playwright.stub" 2>&1)"; rc=$?
check_rc "preflight: --cli names the CLI to use" 0 "$rc"
check "preflight: --cli output" "VIDEO READY" "$out"
out="$(vp --bogus 2>&1)"; rc=$?
check_rc "preflight: an unknown option is a usage error" 2 "$rc"

# the role runs the preflight, never loops screenshots, and reports an unavailable video once
# shellcheck disable=SC2016  # literal engine text
check "engine: a role brief gets the plugin's scripts folder for {scripts}" 'scr="$(newest_scripts)"' "$(cat "$PLUGIN/scripts/engine.sh")"
# shellcheck disable=SC2016  # literal engine text
check "engine: and puts it in for {scripts}" '{scripts}|$scr|g' "$(cat "$PLUGIN/scripts/engine.sh")"
for s in 'bash {scripts}/video-preflight.sh' "VIDEO READY" "recordVideo" "video unavailable: <reason>" "Never fall back to a screenshot loop" \
    "screenshots only at the checkpoints"; do
    check "video: the role covers '$s'" "$s" "$r"
done
for s in "video-preflight.sh" "playwright install ffmpeg" "never a system ffmpeg" "video unavailable: <reason>" "screenshot loop"; do
    check "video: the reference covers '$s'" "$s" "$ref_text"
done

rm -rf "$BC_TMP"
