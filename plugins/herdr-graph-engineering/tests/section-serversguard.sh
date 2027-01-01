#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: text of commands
# section-serversguard.sh -- sourced by run-tests.sh; do not run standalone.
# The hook that refuses a server started without servers.sh run, in the pane of a lane agent and of the
# orchestrator, and names the command to use. No command of these tables runs: the hook reads text.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
# shellcheck source=plugins/herdr-graph-engineering/tests/_chatrules.sh
. "$HERE/_chatrules.sh"
cs session chat-rules given --fresh >/dev/null

echo "== server hook: a server with no registration is refused =="
# COMMAND|PORT of the link in the fix
while IFS='|' read -r c p; do
    out="$(chook w1:p2 send "$(cbash "$c")")"; rc=$?
    check_rc "refused: $c" 2 "$rc"
    check "... its link" "--link app=http://localhost:$p " "$out"
done <<'EOF'
next dev|3000
next start -p 4100|4100
npx next dev --port=4200|4200
cd web && vite|5173
vite --host 0.0.0.0 --port 4300|4300
vite preview|4173
npm run dev|<port>
npm --prefix web run dev > log 2>&1 &|<port>
PORT=4400 pnpm dev|4400
pnpm --filter web dev|<port>
yarn dev|<port>
bun run dev|<port>
python3 -m http.server|8000
python3 -u -m http.server 4500 --bind 127.0.0.1|4500
uvicorn app:app --reload|8000
python -m uvicorn app:app --port 4600|4600
uv run uvicorn app:app|8000
flask --app x run|5000
python manage.py runserver 4700|4700
bundle exec rails server|3000
bin/rails s -p 4800|4800
nohup next dev &|3000
bash -c "cd web && next dev"|3000
EOF
out="$(chook w1:p2 send "$(cbash 'cd web && PORT=4400 next dev --title "a b"')")"
check "the fix is one whole command, with the lane" "servers.sh run --id c --repo $C_REPO --lane c --link app=http://localhost:4400 -- env PORT=4400 next dev --title 'a b'" "$out"
out="$(chook w1:p2 send "$(cbash "next dev --title \"it's\" \"\$A b\"")")"
check "... each word quoted as the shell needs it" "-- next dev --title 'it'\\''s' \"\$A b\"" "$out"
out="$(chook w1:p1 send "$(cbash 'next dev')")"; rc=$?
check_rc "the orchestrator's chat is refused too" 2 "$rc"
check "... with the same way" "servers.sh run --id <name> --link app=http://localhost:3000 -- next dev" "$out"
chook w1:p1 send "$(jq -c '.tool_input.run_in_background = true' <<<"$(cbash 'next dev')")" >/dev/null
check_rc "also in the background of the client" 2 $?
chook w1:p2 send '{"tool_name":"shell","tool_input":{"command":["bash","-lc","vite"]}}' >/dev/null
check_rc "Codex's list form is read too" 2 $?

echo "== server hook: what it lets through, with no output =="
while IFS= read -r c; do cfree w1:p2 "$(cbash "$c")" "free: $c"; done <<'EOF'
bash /p/scripts/servers.sh run --id c --link app=http://localhost:3000 -- next dev
/p/scripts/servers.sh run --id c --port 4000/udp -- npm run dev
next dev & bash /p/scripts/servers.sh add --type local --id c --lane c --pid $!
bash /p/scripts/trial.sh "$T" vite
bash /p/scripts/terminal.sh side --title Dev --cmd "npm run dev"
next build
next lint
vite build
vite --mode staging build --watch
vite --version
next dev --help
npx vitest run
vitest
npx playwright test
jest dev
pytest -k http.server
python3 -m pytest tests/serve
python3 -m json.tool next.json
python3 script.py dev
npm run build
npm test
npm install vite next
npm run dev:types
flask db upgrade
rails db:migrate
git commit -m "fix: next dev"
grep -rn "vite" src
echo next dev
ssh host next dev
EOF
cfree w1:p2 "$(cbash $'cat <<\'EOF\' >README\nnpm run dev\nEOF')" "a here-document"
cfree w9:p9 "$(cbash 'next dev')" "a pane of neither"
HERDR_GRAPH_SERVER_GUARD=off cfree w1:p2 "$(cbash 'next dev')" "HERDR_GRAPH_SERVER_GUARD=off"

echo "== server hook: a harmless call of a lane agent starts no process =="
mkdir -p "$C_TMP/spy"
for t in awk jq yq git cat date sed bash sh grep tr; do printf '#!/bin/sh\necho %s >>"%s/spy.log"\n' "$t" "$C_TMP" >"$C_TMP/spy/$t"; chmod +x "$C_TMP/spy/$t"; done
: >"$C_TMP/spy.log"
HERDR_PANE_ID=w1:p2 PATH="$C_TMP/spy" /bin/bash "$PLUGIN/scripts/hook.sh" send <<<"$(cbash 'git status --short 2>/dev/null')"
check_eq "no program run" "" "$(cat "$C_TMP/spy.log")"

echo "== server hook: OpenCode's adapter =="
if ! command -v node >/dev/null 2>&1; then
    check "node is on PATH, to test the OpenCode adapter" "yes" "no"
else
    out="$(cd "$C_TMP" && PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$C_TMP" HERDR_ENV=1 HERDR_GRAPH_NO_SIGNAL=1 HERDR_PANE_ID=w1:p2 \
        node "$FIX/opencode-driver.mjs" "$PLUGIN/opencode/herdr-graph.js" '{"sessions":{"ses_main":{}},"steps":[{"tool":{"name":"bash","session":"ses_main","args":{"command":"uvicorn a:b"}}}]}' 2>&1)"
    check "a lane agent's server is refused" "TOOL bash denied: " "$out"
    check "with the fix" "servers.sh run --id c" "$out"
fi

chat_done
