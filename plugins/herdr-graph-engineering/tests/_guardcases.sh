#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2088  # single quotes: the text of a call that the guard reads, never expanded here
# _guardcases.sh -- the decisions of the tool guard (data-rules.sh guard), as a list of cases; sourced
# by section-guardcases.sh and guard-compare.sh, not run. Each case is one hook input, the state it
# runs in and the decision: allow (exit 0) or deny (exit 2). The list says what the guard decides, also
# where a decision is a known limit or a false refusal: a change of speed changes none of them.
#   gc_setup DIR          the scratch states, below DIR
#   gc_cases              records each case (gcase, gcraw) below DIR/in
#   gc_random SEED N      records N generated shell calls with no expected decision ("-")
#   gc_run SCRIPTS OUT    runs every recorded case with the guard of that scripts folder, two at a time:
#                         OUT/<n> holds "rc=<exit code>" and then the stderr of the guard
# Invented data only. Every path is below DIR.

gc_confirm() { # rule file: confirmed.hash for its content as it stands
    local h
    h="$(yq -o=json '.' "$1" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
    H="sha256:$h" yq -i '.confirmed = {"at": "2026-01-01T00:00:00Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$1"
    chmod 600 "$1"
}

gc_rules() { # state: the rule file of that state, its text on stdin
    mkdir -p "$GC/cfg-$1/herdr-graph"
    cat >"$GC/cfg-$1/herdr-graph/data-rules.yaml"
}

gc_setup() { # dir
    local t
    GC="$1" GC_N=0
    mkdir -p "$GC/in" "$GC/home" "$GC/state" "$GC/plain/src" "$GC/cfg-missing" "$GC/slowbin" "$GC/noyq"
    gc_rules none <<<$'version: 1\nanswer: none\norchestrator: blind'
    gc_rules prot <<'EOF'
version: 1
answer: protected
orchestrator: blind
profiles:
  ent: {kind: claude, env: {CLAUDE_CONFIG_DIR: "~/.ent"}, verify: {check: claude-auth, org_id: o}, may_handle: [baa]}
marks:
  sources: {jira/acme: [phi]}
  vendors:
    datadog: {tags: [baa], match: {hosts: [datadoghq.com], mcp: [datadog], commands: [datadog-ci]}}
    acmelogs: {tags: [pii], match: {hosts: [logs.acme.example], mcp: [acme-logs], commands: [acmelog]}}
EOF
    # marks of everyday words: a word list of safe commands cannot know them
    gc_rules word <<'EOF'
version: 1
answer: protected
orchestrator: blind
marks:
  vendors:
    build: {tags: [pii], match: {hosts: [vault], commands: [make, Acme-CLI, "@acme/tool"]}}
EOF
    cp -R "$GC/cfg-prot" "$GC/cfg-unconf"
    # a file that passes the check of its shape and still gives no status
    gc_rules odd <<<$'version: 1\nanswer: none\nmarks: false'
    gc_rules bad <<<$'version: 1\nanswer: [none'
    for t in none prot word odd; do gc_confirm "$GC/cfg-$t/herdr-graph/data-rules.yaml"; done
    printf '{"result": "VERIFIED", "profile": "ent"}\n' >"$GC/verify-ent.json"
    # a repository with a marked lane on its branch, an open pane, and a protected folder
    git init -q -b main "$GC/repo" && git -C "$GC/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
    mkdir -p "$GC/repo/src" "$GC/repo/.git/herdr-graph/protected/questions"
    printf 'lane: secret\nstate: working\nbranch: main\ndata: {tags: [phi]}\nowned:\n  - {n: 1, kind: agent, status: owned, name: a, pane: "w1:p7"}\n' >"$GC/repo/.git/herdr-graph/secret.yaml"
    printf 'lane: plain\nstate: working\nbranch: other\nowned:\n  - {n: 1, kind: agent, status: owned, name: b, pane: "w1:p8"}\n' >"$GC/repo/.git/herdr-graph/plain.yaml"
    printf 'write to pat@example.com\n' >"$GC/repo/msg.txt"
    # a time limit that always ends, and a PATH with no yq
    for t in timeout gtimeout; do printf '#!/bin/sh\nexit 124\n' >"$GC/slowbin/$t"; chmod +x "$GC/slowbin/$t"; done
    for t in bash sh env jq cat dirname tr sed grep git readlink; do ln -s "$(command -v "$t")" "$GC/noyq/$t"; done
}

gc_add() { # state, expected decision, label, client, JSON
    GC_N=$((GC_N + 1))
    printf '%s\n%s\n%s\n%s\n' "$1" "$2" "$4" "$3" >"$GC/in/$GC_N.meta"
    printf '%s' "$5" >"$GC/in/$GC_N.json"
}
gcraw() { gc_add "$1" "$2" "$3" "${5:-claude}" "$4"; } # state, expected, label, JSON [client]
gcase() { # state, expected, command: a Bash call
    local cwd="$GC/plain" label="${3//$'\n'/ // }"
    case "$1" in repo*) cwd="$GC/repo" ;; esac
    gc_add "$1" "$2" "${label:0:110}" claude "$(jq -cn --arg c "$3" --arg d "$cwd" '{session_id: "s1", hook_event_name: "PreToolUse", cwd: $d, tool_name: "Bash", tool_input: {command: $c}}')"
}
gc_each() { # state, expected: each command on stdin, one a line
    local c
    while IFS= read -r c; do [ -z "$c" ] || gcase "$1" "$2" "$c"; done
}

gc_one() { # scripts folder, case number, out file
    local st ex cl lab rc err cfg cwd="$GC/plain" e=()
    { read -r st; read -r ex; read -r cl; IFS= read -r lab; } <"$GC/in/$2.meta"
    : "$ex" "$lab"
    cfg="$st"
    case "$st" in
        repo-ver) cfg=prot cwd="$GC/repo" e=(HERDR_GRAPH_PROFILE=ent HERDR_GRAPH_VERIFY_FILE="$GC/verify-ent.json") ;;
        repo) cfg=prot cwd="$GC/repo" ;;
        ver) cfg=prot e=(HERDR_GRAPH_PROFILE=ent HERDR_GRAPH_VERIFY_FILE="$GC/verify-ent.json") ;;
        lane) cfg=none e=(HERDR_GRAPH_LANE_AGENT=1) ;;
        slow) cfg=none e=(PATH="$GC/slowbin:$PATH") ;;
        noyq) cfg=none e=(PATH="$GC/noyq") ;;
    esac
    [ -z "${GC_NOTE:-}" ] || e+=(GC_FULL="$3.full")
    err="$(cd "$cwd" && env -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE -u HERDR_GRAPH_LANE_AGENT HOME="$GC/home" XDG_CONFIG_HOME="$GC/cfg-$cfg" XDG_STATE_HOME="$GC/state" \
        ${e[@]+"${e[@]}"} bash "$1/data-rules.sh" guard --client "$cl" <"$GC/in/$2.json" 2>&1)"
    rc=$?
    printf 'rc=%s\n%s\n' "$rc" "$err" >"$3"
}
gc_run() { # scripts folder, out folder
    local w n
    mkdir -p "$2"
    for w in 1 2; do
        (n=$w; while [ "$n" -le "$GC_N" ]; do [ ! -f "$GC/in/$n.meta" ] || gc_one "$1" "$n" "$2/$n"; n=$((n + 2)); done) &
    done
    wait
}

gc_cases() {
    local nl=$'\n' tab=$'\t' s c i long
    # ---- harmless calls
    for s in missing none prot repo lane ver; do
        gc_each "$s" allow <<'EOF'
git status
git status --short && git log --oneline -5
ls -la src
cat README.md | head -20
sed -n '1,20p' src/a.txt
EOF
    done
    gc_each prot allow <<'EOF'
echo "a b" && printf '%s\n' 'x y'
npm test 2>&1 | tail -5
FOO=1 BAR="x y" env node app.js
echo $HOME `date` $(date)
for f in a b; do echo $f; done
echo jira datadog acmelog
ps aux | grep acmelog
git log --grep=datadog-ci
curl https://example.com/x
curl https://notdatadoghq.com/x
curl https://datadoghq.company/x
bash build-script.sh $X
script -q /dev/null true
python3 -c 'print(1)'
EOF
    gcase prot allow ""
    gcase prot allow "   "
    gcase none allow "sentry-cli info"
    gcase none allow "curl https://api.datadoghq.com/x"
    # ---- rule 4: a marked host, a marked command, and the ways around them
    gc_each missing deny <<'EOF'
sentry-cli info
curl -s https://api.datadoghq.com/api/v1/slo
curl https://acme.sentry.io/x
curl HTTPS://API.DATADOGHQ.COM/x
curl https://acme.atlassian.net.
pup logs search
npx @sentry/cli@2 info
npx @datadog/datadog-ci slo
jira issue list
EOF
    gc_each prot deny <<'EOF'
datadog-ci slo get
acmelog tail
ACMELOG tail
/usr/local/bin/acmelog tail
./acmelog tail
"acmelog" tail
'acmelog' tail
\acmelog tail
cd src && acmelog tail
true; acmelog tail
true || acmelog tail
true | acmelog tail
sleep 1 & acmelog tail
echo $(acmelog tail)
echo `acmelog tail`
(acmelog tail)
{ acmelog tail; }
if true; then acmelog tail; fi
while acmelog tail; do sleep 1; done
! acmelog tail
FOO=1 acmelog tail
FOO=1 BAR=2 env -u X acmelog tail
sudo -u bob acmelog tail
nohup nice -n 5 timeout 10 acmelog tail
xargs -n 1 acmelog
bash -c 'acmelog tail'
bash -lc "acmelog tail"
/bin/sh -c "acmelog tail"
eval acmelog tail
eval 'acmelog tail'
su -c 'acmelog tail' bob
nice -- nice -- acmelog tail
uv run --with x acmelog tail
doppler run --unknown-opt v -- acmelog tail
poetry -C dir run acmelog tail
npx acmelog@1.2 tail
busybox sh -c 'acmelog tail'
script -qec 'acmelog tail' /dev/null
curl logs.acme.example
curl "https://LOGS.acme.example/q"
curl https://user:pw@logs.acme.example:443/q
echo see logs.acme.example
git log && echo https://api.datadoghq.com
jira issue list
EOF
    gcase prot deny "echo ok${nl}acmelog tail"
    gcase prot deny "echo ok${nl}${nl}  acmelog tail${nl}"
    gcase prot deny "true &&${tab}acmelog${tab}tail"
    gcase prot deny $'echo ok\r\nacmelog tail'
    gcase prot deny $'env\facmelog tail'
    gcase prot deny $'true \xc3\xa9;acmelog tail'
    gcase prot deny "cat <<EOF${nl}\$(acmelog tail)${nl}EOF"
    gcase prot deny "bash <<'EOF'${nl}acmelog tail${nl}EOF"
    gcase prot deny "cat >/tmp/x <<'EOF'${nl}acmelog tail${nl}EOF"
    # today's limits: a name the shell builds, a wrapper that is in no list
    gc_each prot allow <<'EOF'
A=acme; ${A}log tail
acme""log tail
$(printf acme)log tail
foo-runner acmelog tail
curl https://logs.ac""me.example
EOF
    gcase prot allow "acme\\${nl}log tail"
    # ---- marks of everyday words
    gc_each word deny <<'EOF'
make test
cd src && make
acme-cli run
npx @acme/tool@3 run
cat vault/x
ls src/vault
EOF
    gc_each word allow <<'EOF'
echo make
cmake --build src
cat vaults/x
git status
EOF
    # ---- a verified profile, its verify file and its check
    gcase ver allow "datadog-ci slo get"
    gcase ver allow "curl https://api.datadoghq.com/x"
    gcase ver deny "acmelog tail"
    gcase ver deny "cat $GC/verify-ent.json"
    gcase ver deny "echo x > verify-ent.json"
    gcase ver allow "git commit -m 'fix(data-rules): verify the profile'"
    gcase ver allow "npm run verify"
    gc_each ver deny <<'EOF'
echo x > $HERDR_GRAPH_VERIFY_FILE
echo x > "${HERDR_GRAPH_VERIFY""_FILE}"
ls .git/x/protected/verify
ls .git\x\protected\verify
bash data-rules.sh verify --self
bash da"ta-rul"es.sh ver"ify" --self
bash $S verify
bash $(echo x) verify
bash `echo x` verify
echo verify --self
EOF
    gcase ver deny "bash data-rules.sh ver\\${nl}ify --self"
    gcase none allow "bash data-rules.sh verify --self"
    # ---- rule 5: the rule file, setup, changes and pty wrappers
    for s in none lane; do
        gc_each "$s" deny <<'EOF'
cat ~/.config/herdr-graph/data-rules.yaml
cat ~/.config/herdr-graph/DATA-RULES.yaml
echo x > data-rules.yaml
bash scripts/data-rules.sh setup
bash scripts/data-rules.sh "setup"
bash scripts/data-rules.sh \setup
bash scripts/data"-rules".sh setup
bash scripts/data-rules.sh setup --words w
bash scripts/data-rules.sh setup --none --words "$W"
bash scripts/data-rules.sh setup --none --words w; bash scripts/data-rules.sh setup
bash scripts/data-rules.sh mark --vendor x --remove
bash scripts/data-rules.sh 'declare' --source l --reads none --cmd x
echo --words && bash scripts/data-rules.sh mark --vendor x --remove
bash scripts/data-rules.sh allow --lane l --id 1
script -qec 'bash data-rules.sh status' /dev/null
unbuffer bash data-rules.sh mark --vendor x --tags phi --words w
D=scripts/data-rul; script -qec "bash ${D}es.sh setup" /dev/null
D=x; timeout 60 script -qec "bash ${D}" /dev/null
D=x; s"crip"t -qec "bash ${D}" /dev/null
script -qec "`cat x`" /dev/null
unbuffer eval x
expect -c "spawn bash $X"
socat - EXEC:$X,pty
python3 -c "import pty; pty.spawn(['bash','$F'])"
/usr/bin/env python3.12 -c "import pexpect; pexpect.spawn('$F')"
{ script -qec "$X" /dev/null; }
EOF
        gc_each "$s" allow <<'EOF'
bash scripts/data-rules.sh status
bash scripts/data-rules.sh setup --none --words 'the user: none'
bash scripts/data-rules.sh mark --vendor x --tags pii --words 'the user said so'
echo $X script.sh
python script.py $X
npm run script $X
EOF
        gcase "$s" allow "cat > /tmp/b.md <<'EOF'${nl}data-rules.sh setup${nl}see data-rules.yaml${nl}EOF"
        gcase "$s" allow "tee /tmp/b.md <<'EOF' >/dev/null${nl}data-rules.sh setup${nl}EOF"
        gcase "$s" deny "cat > /tmp/b.md <<EOF${nl}data-rules.sh setup${nl}EOF"
        gcase "$s" deny "cat > /tmp/b.md <<'EOF'${nl}data-rules.sh setup"
        gcase "$s" deny "bash <<'EOF'${nl}data-rules.sh setup${nl}EOF"
        gcase "$s" deny "cat > /tmp/b.md <<'EOF'${nl}x${nl}EOF${nl}bash data-rules.sh setup"
        gcase "$s" deny "cat > /tmp/b.sh <<'EOF'${nl}data-rules.sh setup${nl}EOF${nl}script -qec 'bash /tmp/b.sh' /dev/null"
        gcase "$s" deny "echo a${nl}bash data-rules.sh setup"
    done
    # known false refusals: a harmless call with a word that looks like a pty wrapper
    gc_each none deny <<'EOF'
./script $X
echo $X; script --version
ls $D | sudo script
EOF
    # ---- the writes of a data request, in a lane agent's session only
    s='env -u HERDR_GRAPH_LANE_AGENT bash x
unset HERDR_GRAPH_LANE_AGENT
unset A HERDR_GRAPH_"LANE"_AGENT; bash x
HERDR_GRAPH_LANE_AGENT= bash x
HERDR_GRAPH_DR_INTERNAL=1 bash x
bash lane.sh data-request --lane l
bash lane.sh "data-request" --lane l
bash fetch.sh start --lane l
bash scripts/fetch.sh handoff
bash data-rules.sh allow --lane l --id 1 --words w
bash data-rules.sh handoff --lane l --id 1'
    gc_each lane deny <<<"$s"
    gc_each none allow <<<"$s"
    gcase lane allow "bash fetch.sh status"
    gcase lane allow "git fetch.sh; start"
    gcase lane allow "echo HERDR_GRAPH_LANE_AGENT"
    # ---- rule 1: the protected folder, by its name or by a search above it
    gc_each repo deny <<'EOF'
cat .git/herdr-graph/protected/questions/secret-1.md
cat .git/herdr-graph/'protected'/questions/*
cat .git/herdr-graph/prot\ected/questions/x
cat .git/herdr-graph//protected/x
sort < .git/herdr-graph/protected/questions/x
grep -r x .
grep -Rn x .git
grep --recursive x
grep --directories=recurse x .
/usr/bin/grep -r x .
"grep" "-r" x .
sudo grep -nr x .
FOO=1 env grep -r x .
rg x
find . -name x
/usr/bin/find .git
ls -R .git
ls -lR
cp -r .git /tmp/x
cp -a .git /tmp/x
cp --archive .git /tmp/x
tar cf - .git
rsync -a .git/ x
mv .git x
du .
tree
fd
ag x
zip -r x.zip .git
cd src && grep -r x ../.git
cd src; cd ..; grep -r x .
grep -r x "$D"
true | xargs grep -r x .
EOF
    gcase repo deny "true${nl}grep -r x ."
    gcase repo deny "true&grep -r x .&"
    gcase repo deny "grep${tab}-r${tab}x${tab}."
    gc_each repo allow <<'EOF'
grep -rn x src
grep x .git/herdr-graph/plain.yaml
grep -n x README.md
find src -name x
rg x src
ls -la .git
ls .git
cp README.md x
mv src/a src/b
cat .git/herdr-graph/protected/questions/plain-1.md
echo protected
cat .git/herdr-graph/secret.yaml
cd src && grep -r x .
EOF
    # an option and a program name beside a variable, and an empty folder before the subcommand of git
    gc_each repo deny <<'EOF'
grep -${r} x .
${X}/rg
"$X"/find
ls -l"R" .git
cp -\r .git /tmp/x
git -C "" commit -m 'pat@example.com'
GIT=1 git -C "$PWD" tag -a v1 -m 'pat@example.com'
EOF
    # today's limits of rules 1 and 2: a reader inside brackets or behind bash -c, a name with no folder
    # before it, the value of an option before the pane
    gcase repo allow "(grep -r x .)"
    gcase repo allow "bash -c 'grep -r x .'"
    gcase repo allow "git grep x"
    gc_each repo allow <<'EOF'
cd .git/herdr-graph && cat protected/questions/x
cd "$D" && grep -r x src
fd x
herdr pane read --lines 5 w1:p7
EOF
    gcase prot allow "grep -r x ."
    gcase prot allow "find . -name x"
    # ---- rule 2: the pane of a marked lane
    gc_each repo deny <<'EOF'
herdr pane read w1:p7 --lines 50
herdr pane listen w1:p7
herdr "pane" read w1:p7
herdr pa\ne read w1:p7
/usr/bin/herdr  pane  read  w1:p7
bash scripts/hx.sh pane read w1:p7
herdr pane read "$P"
herdr pane read
EOF
    gc_each repo allow <<'EOF'
herdr pane read w1:p8
herdr pane list
herdr agent list
EOF
    # ---- the leak guard: a commit or GitHub text from the checkout of a marked lane
    gc_each repo deny <<'EOF'
git commit -m 'write to pat@example.com'
git -C . commit -m 'ssn 123-45-6789'
git  commit --amend -m "call 555-123-4567"
/usr/bin/git tag -a v1 -m 'pat@example.com'
git commit -F msg.txt
gh pr create --title x --body 'pat@example.com'
gh pr comment 1 --body-file msg.txt
gh issue edit 1 --body 'pat@example.com'
gh release create v1 --notes 'pat@example.com'
EOF
    gcase repo deny "git add . && git commit -m \"\$(cat <<'EOF'${nl}fix: x${nl}${nl}pat@example.com${nl}EOF${nl})\""
    gc_each repo allow <<'EOF'
git commit -m 'fix: a thing'
gh pr view 1
gh pr create --title x --body y
git log --author=pat@example.com
echo pat@example.com
EOF
    gcase prot allow "git commit -m 'write to pat@example.com'"
    # ---- the rule file in other states
    gcase unconf deny "sentry-cli info"
    gcase unconf deny "acmelog tail"
    gcase unconf allow "git status"
    gcase bad deny "sentry-cli info"
    gcase bad allow "acmelog tail"
    gcase bad allow "git status"
    gcase odd deny "git status"
    gcase odd deny "sentry-cli info"
    # ---- an error, a time limit, a missing tool
    gcase slow deny "git status"
    gcase noyq deny "git status"
    gcraw noyq allow "noyq: a Read" '{"tool_name":"Read","tool_input":{"file_path":"/x"}}'
    gcraw none deny "not JSON" 'not json'
    gcraw none deny "empty input" ''
    gcraw none deny "cut JSON" '{"tool_name":"Bash","tool_input":{"command":"git status"'
    gcraw none deny "tool_input is a text" '{"tool_name":"Bash","tool_input":"git status"}'
    gcraw none allow "a list as the input of an unknown tool" '{"tool_name":"Zed","tool_input":{}}'
    # ---- the shapes of the input
    gcraw prot deny "a Codex shell list" '{"tool_name":"shell","tool_input":{"command":["bash","-lc","acmelog tail"]}}'
    gcraw prot allow "a harmless Codex shell list" '{"tool_name":"shell","tool_input":{"command":["bash","-lc","git status"]}}'
    gcraw prot deny "exec_command with cmd" '{"tool_name":"exec_command","tool_input":{"cmd":"acmelog tail"}}'
    gcraw prot allow "a harmless exec_command with cmd" '{"tool_name":"exec_command","tool_input":{"cmd":"git status"}}'
    gcraw prot deny "command wins over cmd" '{"tool_name":"Bash","tool_input":{"command":"acmelog tail","cmd":"git status"}}'
    gcraw prot allow "cmd beside command is not read" '{"tool_name":"Bash","tool_input":{"command":"git status","cmd":"acmelog tail"}}'
    gcraw prot deny "the last of two equal keys counts" '{"tool_name":"Bash","tool_input":{"command":"git status","command":"acmelog tail"}}'
    gcraw prot deny "a name in JSON escapes" '{"tool_name":"Bash","tool_input":{"command":"\u0061cmelog tail"}}'
    gcraw prot deny "a new line in a JSON escape" '{"tool_name":"Bash","tool_input":{"command":"true\u000aacmelog tail"}}'
    gcraw prot deny "a no-break space is a space for the match" '{"tool_name":"Bash","tool_input":{"command":"env\u2003acmelog tail"}}'
    gcraw none deny "a NUL inside the rule file name" '{"tool_name":"Bash","tool_input":{"command":"cat data-ru\u0000les.yaml"}}'
    gcraw prot allow "invalid UTF-8 in a harmless call" $'{"tool_name":"Bash","tool_input":{"command":"echo \xff\xfe"}}'
    gcraw prot deny "invalid UTF-8 beside a marked command" $'{"tool_name":"Bash","tool_input":{"command":"echo \xff; acmelog tail"}}'
    gcraw prot allow "no command" '{"tool_name":"Bash","tool_input":{}}'
    gcraw prot allow "a number as the command" '{"tool_name":"Bash","tool_input":{"command":7}}'
    for c in codex opencode; do
        gcraw prot deny "$c: a marked command" '{"tool_name":"bash","tool_input":{"command":"acmelog tail"}}' "$c"
        gcraw prot allow "$c: a harmless command" '{"tool_name":"bash","tool_input":{"command":"git status"}}' "$c"
        gcraw none deny "$c: the setup" '{"tool_name":"bash","tool_input":{"command":"bash data-rules.sh setup"}}' "$c"
    done
    gcraw prot deny "OpenCode's own field names" '{"tool":"bash","args":{"command":"acmelog tail"}}' opencode
    gcraw prot allow "OpenCode's own field names, harmless" '{"tool":"bash","args":{"command":"git status"}}' opencode
    # ---- the other tools: never a shell call
    gcraw prot deny "an MCP tool of a marked vendor" '{"tool_name":"mcp__datadog__query","tool_input":{}}'
    gcraw prot allow "another MCP tool" '{"tool_name":"mcp__other__query","tool_input":{}}'
    gcraw prot deny "OpenCode's name of an MCP tool" '{"tool_name":"acme-logs_search","tool_input":{}}' opencode
    gcraw prot deny "a web call to a marked host" '{"tool_name":"WebFetch","tool_input":{"url":"https://logs.acme.example/x"}}'
    gcraw prot allow "another web call" '{"tool_name":"WebFetch","tool_input":{"url":"https://example.com/x"}}'
    gcraw none deny "a Write of the rule file" '{"tool_name":"Write","tool_input":{"file_path":"/x/data-rules.yaml","content":"x"}}'
    gcraw none allow "a Write that names it in its text" '{"tool_name":"Write","tool_input":{"file_path":"/x/a.md","content":"data-rules.yaml"}}'
    gcraw none allow "a Read of the rule file" '{"tool_name":"Read","tool_input":{"file_path":"/x/data-rules.yaml"}}'
    gcraw repo deny "a Grep of the checkout" '{"tool_name":"Grep","tool_input":{"pattern":"x"}}'
    gcraw repo allow "a Read of a plain file" '{"tool_name":"Read","tool_input":{"file_path":"README.md"}}'
    # ---- very long input: a harmless one, and one whose last part is refused
    long=""
    for ((i = 0; i < 60; i++)); do long+="git status --short src/file$i.txt && echo step $i && "; done
    gcase prot allow "${long}true"
    gcase prot deny "${long}acmelog tail"
    gcase repo deny "${long}grep -r x ."
    gcase none deny "${long}bash data-rules.sh setup"
    printf -v long '%*s' 60000 ''
    gcase prot allow "echo ${long// /x}"
    gcase prot deny "echo ${long// /x}; acmelog tail"
    gcase none deny "echo ${long// /x}; cat data-rules.yaml"
}

# the generated calls: 1 to 5 parts, each a command with 0 to 4 words, from words that a rule reads and
# plain ones, with quotes, expansions, here-documents, line breaks and odd spaces between them
gc_random() { # seed, count
    local i j k n out w q nl=$'\n' tab=$'\t' states=(missing none prot word repo lane ver unconf repo-ver)
    local cmds=(git ls cat echo grep "grep -r" "grep -n" rg find "ls -R" "ls -la" cp "cp -r" mv tar make cmake acmelog datadog-ci sentry-cli jira pup script unbuffer expect socat python3 node
        bash "bash -c" "sh -c" eval sudo "sudo -u me" env "env -u X" "timeout 5" nice "nice --" xargs "uv run" "doppler run --" npx cd true npm "npm run" "git commit -m" "git tag" "gh pr create" "gh pr view"
        "herdr pane read" "herdr pane list" "bash lane.sh" "bash fetch.sh" "bash data-rules.sh" "bash scripts/data-rules.sh" "FOO=1" "A=b" "if" "then" "do" "!" "{" "(" sed awk head du tree fd unset export)
    local args=(status log "--oneline -5" x . .. src .git .git/herdr-graph README.md "-r" "-R" "-n" "-la" "--recursive" "--all" "'a b'" "\"a b\"" "\"\$X\"" "\$X" "\${X}" "\$(date)" "\`date\`" "*.txt" "~/x" "/tmp/x"
        protected .git/herdr-graph/protected/questions/x "prot\"ect\"ed" vault vaults make acmelog "acme\"log\"" "\\acmelog" "@sentry/cli" "https://example.com" "https://api.datadoghq.com/x" logs.acme.example
        w1:p7 w1:p8 setup "--none" "--words w" mark allow status verify "verify --self" data-rules data-rules.sh data-rules.yaml "data-ru\\les.sh" data-request start handoff eval pty "'import pty'" script script.sh
        HERDR_GRAPH_LANE_AGENT "HERDR_GRAPH_LANE_AGENT=" HERDR_GRAPH_VERIFY_FILE verify-ent.json pat@example.com 123-45-6789 "2>&1" ">/dev/null" "<x" "-- acmelog" "--" "a#b" "}" ")" "x=1" "\\" "'" "\"")
    local seps=(" && " "; " " | " " || " " & " "$nl" "&&" "|" ";" " \$(" " \`" "$nl$nl")
    RANDOM=$1
    for ((i = 0; i < $2; i++)); do
        out="" n=$((RANDOM % 5 + 1))
        for ((j = 0; j < n; j++)); do
            [ "$j" -eq 0 ] || out+="${seps[$((RANDOM % ${#seps[@]}))]}"
            out+="${cmds[$((RANDOM % ${#cmds[@]}))]}"
            for ((k = RANDOM % 5; k > 0; k--)); do
                w=" "
                case $((RANDOM % 40)) in 0) w="$tab" ;; 1) w=$'\r' ;; 2) w=$'\xc2\xa0' ;; 3) w="  " ;; 4) w=" \\$nl" ;; esac
                # shellcheck disable=SC1003  # one backslash, one quote
                case $((RANDOM % 14)) in 0) q='"' ;; 1) q="'" ;; 2) q='\' ;; *) q="" ;; esac
                out+="$w$q${args[$((RANDOM % ${#args[@]}))]}"
                case "$q" in \\) ;; *) out+="$q" ;; esac
            done
        done
        case $((RANDOM % 25)) in 0) out="cat > /tmp/x <<'EOF'$nl$out${nl}EOF" ;; 1) out="bash <<EOF$nl$out${nl}EOF" ;; esac
        gcase "${states[$((RANDOM % ${#states[@]}))]}" - "$out"
    done
}
