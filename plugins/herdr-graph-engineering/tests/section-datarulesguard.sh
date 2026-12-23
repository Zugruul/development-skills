#!/usr/bin/env bash
# section-datarulesguard.sh -- sourced by run-tests.sh; do not run standalone.
# Data rules, phase 2: the tool guard (data-rules.sh guard), rules 3, 4 and 5: an MCP tool of a marked
# vendor, a Bash or web call that holds a marked host or command, and a write to the rule file, for
# every session. Claude Code and Codex hook JSON on stdin (exit 2 denies), and the OpenCode plugin
# (tool.execute.before) under node.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }
echo "== data rules: the tool guard =="

G_TMP="$(cd "$(mktemp -d)" && pwd -P)"
G_CFG="$G_TMP/config"
G_FILE="$G_CFG/herdr-graph/data-rules.yaml"
mkdir -p "$G_CFG"
# guard JSON [env assignments...]: the guard with that hook input; prints its stderr, then "rc=N"
guard() {
    local in="$1" out rc
    shift
    out="$(printf '%s' "$in" | env -u HERDR_GRAPH_PROFILE -u HERDR_GRAPH_VERIFY_FILE XDG_CONFIG_HOME="$G_CFG" HOME="$G_TMP" "$@" bash "$PLUGIN/scripts/data-rules.sh" guard 2>&1)"; rc=$?
    printf '%s\nrc=%s\n' "$out" "$rc"
}
cc() { local i="${2:-}"; [ -n "$i" ] || i="{}"; jq -cn --arg t "$1" --argjson i "$i" '{session_id: "s1", hook_event_name: "PreToolUse", tool_name: $t, tool_input: $i}'; }
bash_call() { cc Bash "$(jq -cn --arg c "$1" '{command: $c}')"; }
g_confirm() { # confirmed.hash for the file as it stands
    local h
    h="$(yq -o=json '.' "$G_FILE" | jq -S -c 'del(.confirmed)' | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1)"
    H="sha256:$h" yq -i '.confirmed = {"at": "2026-12-08T09:12:44Z", "via": "terminal", "words": "test", "hash": strenv(H)}' "$G_FILE"
    chmod 600 "$G_FILE"
}

echo "-- state missing: the built-in vendors count as marked with every tag, for every session"
for t in mcp__datadog__query_metrics mcp__claude_ai_Atlassian__getJiraIssue mcp__clickup__get_task mcp__sentry__list_issues; do
    out="$(guard "$(cc "$t")")"
    check "missing: $t is denied" "rc=2" "$out"
done
out="$(guard "$(cc mcp__datadog__query_metrics)")"
check "the deny message says it is the data rules" "DENIED by data rules" "$out"
check "the deny message names the vendor and its tags" "datadog data (phi, pii and baa)" "$out"
check "the deny message says what to do" "Set the data rules first: /herdr-graph-engineering:data-rules" "$out"
check "missing: curl to a Datadog host is denied" "rc=2" "$(guard "$(bash_call "curl -s https://api.datadoghq.com/api/v1/slo")")"
check "missing: a built-in vendor command is denied" "rc=2" "$(guard "$(bash_call "cd x && datadog-ci slo get")")"
check "missing: a vendor command after env and sudo is denied" "rc=2" "$(guard "$(bash_call "FOO=1 sudo /usr/bin/sentry-cli issues list")")"
check "missing: WebFetch of a Sentry host is denied" "rc=2" "$(guard "$(cc WebFetch '{"url":"https://acme.sentry.io/issues/","prompt":"x"}')")"
check "missing: WebSearch for a vendor host is denied" "rc=2" "$(guard "$(cc WebSearch '{"query":"site:acme.atlassian.net PAY-1"}')")"
check "missing: pup, the Datadog CLI, is denied" "rc=2" "$(guard "$(bash_call "pup logs search --query x")")"
check "missing: a repository command passes" "rc=0" "$(guard "$(bash_call "git status && ls")")"
for c in "bash -c 'sentry-cli info'" "sh -c \"jira issue list\"" "timeout 10 sentry-cli info" "watch sentry-cli info" "npx @sentry/cli info" \
    "nice -n 5 sentry-cli info" "sudo -u bob sentry-cli info" "script -qec 'sentry-cli info' /dev/null" "eval 'sentry-cli info'" "su -c 'sentry-cli info' bob"; do
    check "missing: $c is denied" "rc=2" "$(guard "$(bash_call "$c")")"
done
check "missing: a Codex shell array with a vendor command is denied" "rc=2" "$(guard "$(cc shell '{"command":["bash","-lc","sentry-cli info"]}')")"
check "missing: ps aux | grep jira passes" "rc=0" "$(guard "$(bash_call "ps aux | grep jira")")"
check "missing: bash -c with a vendor word as an argument passes" "rc=0" "$(guard "$(bash_call "bash -c 'echo jira'")")"
# a wrapper with a folder, and runners outside the first list
for c in "/usr/bin/env sentry-cli info" "/bin/sh -c \"sentry-cli info\"" "/usr/bin/sudo sentry-cli info" "/usr/bin/timeout 5 sentry-cli info" \
    "/usr/bin/sudo -u bob sentry-cli info" "setsid sentry-cli info" "uvx sentry-cli info" "pnpx @sentry/cli info" "bun x @sentry/cli info" \
    "pipx run sentry-cli info" "uv run sentry-cli info" "op run -- sentry-cli info" "doppler run -- sentry-cli info" "mise exec -- sentry-cli info" \
    "asdf exec sentry-cli info" "aws-vault exec prod -- sentry-cli info" "direnv exec . sentry-cli info" "taskset -c 0 sentry-cli info" \
    "taskset 0x1 sentry-cli info" "strace -f sentry-cli info" "ltrace sentry-cli info" "parallel sentry-cli ::: info" \
    "busybox sh -c 'sentry-cli info'" "exec -a x sentry-cli info" "su -l bob -c 'sentry-cli info'" "su bob -c 'sentry-cli info'" "corepack pnpm dlx @sentry/cli info"; do
    check "missing: $c is denied" "rc=2" "$(guard "$(bash_call "$c")")"
done
# a runner with an option value before the command, a value before --, and runners and wrappers outside the second list
for c in "doppler run -p proj -- sentry-cli info" "uv run --with x sentry-cli info" "pipx run --spec x sentry-cli info" \
    "aws-vault exec prof --duration 1h -- sentry-cli info" "op run --env-file .env -- sentry-cli info" "mise exec -C dir -- sentry-cli info" \
    "poetry run sentry-cli info" "pdm run sentry-cli info" "hatch run sentry-cli info" "pixi run sentry-cli info" "devbox run sentry-cli info" \
    "bundle exec sentry-cli info" "dotenv -- sentry-cli info" "dotenv -e .env -- sentry-cli info" "chronic sentry-cli info" "unshare -r sentry-cli info" \
    "firejail sentry-cli info" "doppler run --unknown-opt v -- sentry-cli info"; do
    check "missing: $c is denied" "rc=2" "$(guard "$(bash_call "$c")")"
done
for c in "poetry run pytest" "doppler run -p proj -- make" "uv run --with x pytest -- -x"; do
    check "missing: $c passes" "rc=0" "$(guard "$(bash_call "$c")")"
done
# many "<wrapper> --" pairs: the parse stays linear in the words, well under the 20 s hook limit
pairs=""; for _ in $(seq 40); do pairs+="nice -- "; done
t0=$SECONDS; out="$(guard "$(bash_call "${pairs}sentry-cli info")")"; t1=$SECONDS
check "missing: 40 nice -- pairs before a vendor command are denied" "rc=2" "$out"
check "missing: 40 nice -- pairs take less than 5 s" "yes" "$([ $((t1 - t0)) -lt 5 ] && echo yes || echo "no ($((t1 - t0)) s)")"
t0=$SECONDS
# shellcheck disable=SC2016  # the $ is the text the guard reads, not expanded here
out="$(guard "$(bash_call 'D=scripts/data-rul; '"$pairs"'script -qec "bash ${D}es.sh setup" /dev/null')")"; t1=$SECONDS
check "40 nice -- pairs before a pty wrapper with a split name are denied" "rc=2" "$out"
check "40 nice -- pairs before a pty wrapper take less than 5 s" "yes" "$([ $((t1 - t0)) -lt 5 ] && echo yes || echo "no ($((t1 - t0)) s)")"
# a parse that ends at the time limit is denied (fails closed): a timeout that always ends at its limit
mkdir -p "$G_TMP/slowbin"
printf '#!/bin/sh\nexit 124\n' >"$G_TMP/slowbin/timeout"; cp "$G_TMP/slowbin/timeout" "$G_TMP/slowbin/gtimeout"
chmod +x "$G_TMP/slowbin/timeout" "$G_TMP/slowbin/gtimeout"
check "missing: a parse that ends at the time limit is denied" "rc=2" "$(guard "$(bash_call "git status")" PATH="$G_TMP/slowbin:$PATH")"
# a runner's own options before its subcommand, for every runner in the list
for c in "poetry -C dir run sentry-cli info" "hatch -e x run sentry-cli info" "uv --directory d run sentry-cli info" "poetry -q run sentry-cli info" \
    "pipx --python p run sentry-cli info" "doppler -p proj run -- sentry-cli info" "op --account a run -- sentry-cli info" "mise -C dir exec -- sentry-cli info" \
    "pdm -p d run sentry-cli info" "pixi --manifest-path m run sentry-cli info" "devbox -c c run sentry-cli info" "bundle --gemfile g exec sentry-cli info" \
    "aws-vault --debug exec prof -- sentry-cli info" "direnv --verbose exec . sentry-cli info" "asdf --x exec sentry-cli info" "bun --silent x @sentry/cli info"; do
    check "missing: $c is denied" "rc=2" "$(guard "$(bash_call "$c")")"
done
for c in "poetry -C dir run pytest" "hatch -e x run pytest" "uv --directory d run pytest -k jira"; do
    check "missing: $c passes" "rc=0" "$(guard "$(bash_call "$c")")"
done
check "missing: a Codex shell array with /bin/zsh is denied" "rc=2" "$(guard "$(cc shell '{"command":["/bin/zsh","-lc","sentry-cli info"]}')")"
check "missing: a Codex shell array with /bin/bash is denied" "rc=2" "$(guard "$(cc shell '{"command":["/bin/bash","-lc","jira issue list"]}')")"
check "missing: /usr/bin/env git status passes" "rc=0" "$(guard "$(bash_call "/usr/bin/env git status")")"
check "missing: uv run pytest passes" "rc=0" "$(guard "$(bash_call "uv run pytest -k jira")")"
check "missing: a vendor name as a word, not a command, passes" "rc=0" "$(guard "$(bash_call "echo jira; grep -r datadog .")")"
check "missing: a WebSearch with a vendor word and no host passes" "rc=0" "$(guard "$(cc WebSearch '{"query":"jira api docs"}')")"
check "missing: another MCP server passes" "rc=0" "$(guard "$(cc mcp__github__get_issue)")"
check "missing: a Read passes" "rc=0" "$(guard "$(cc Read '{"file_path":"/etc/hosts"}')")"
check "missing: a host that only ends like a vendor's passes" "rc=0" "$(guard "$(bash_call "curl https://notsentry.io/x")")"
check "missing: a profile in the environment covers nothing" "rc=2" "$(guard "$(cc mcp__datadog__query)" HERDR_GRAPH_PROFILE=claude-enterprise)"

echo "-- rule 5: a write to the rule file, in every state"
check "Write of the rule file is denied" "rc=2" "$(guard "$(cc Write "$(jq -cn --arg p "$G_FILE" '{file_path: $p, content: "x"}')")")"
check "the message says it is the rule file" "the data rules file" "$(guard "$(cc Edit "$(jq -cn --arg p "$G_FILE" '{file_path: $p, old_string: "a", new_string: "b"}')")")"
check "Edit of the rule file is denied" "rc=2" "$(guard "$(cc Edit '{"file_path":"~/.config/herdr-graph/data-rules.yaml","old_string":"a","new_string":"b"}')")"
check "a Bash edit of the rule file is denied" "rc=2" "$(guard "$(bash_call "sed -i s/none/protected/ ~/.config/herdr-graph/data-rules.yaml")")"
check "an agent's setup is denied (a terminal of the user's only)" "rc=2" "$(guard "$(bash_call "script -qec 'bash scripts/data-rules.sh setup' /dev/null")")"
check "an agent's weakening declare with no --words is denied" "rc=2" "$(guard "$(bash_call "bash scripts/data-rules.sh declare --source l --reads none --cmd x")")"
check "a stricter change with the user's --words passes" "rc=0" "$(guard "$(bash_call "bash scripts/data-rules.sh mark --vendor x --tags pii --words 'the user said so'")")"
check "status passes" "rc=0" "$(guard "$(bash_call "bash scripts/data-rules.sh status")")"
check "an agent's setup in quotes is denied" "rc=2" "$(guard "$(bash_call 'bash scripts/data-rules.sh "setup"')")"
check "an agent's setup with a backslash is denied" "rc=2" "$(guard "$(bash_call 'bash scripts/data-rules.sh \setup')")"
check "an agent's setup after another word is denied" "rc=2" "$(guard "$(bash_call 'bash scripts/data-rules.sh -- setup')")"
echo "-- rule 5: the chat setup of the answer none is the one setup an agent may run"
check "setup --none --words passes" "rc=0" "$(guard "$(bash_call "bash scripts/data-rules.sh setup --none --words 'the user: none'")")"
check "setup --none --words in another order passes" "rc=0" "$(guard "$(bash_call 'bash scripts/data-rules.sh setup --words "none, no PHI" --none')")"
check "setup alone is denied" "rc=2" "$(guard "$(bash_call "bash scripts/data-rules.sh setup")")"
check "setup --words without --none is denied" "rc=2" "$(guard "$(bash_call "bash scripts/data-rules.sh setup --words 'yes'")")"
check "setup --none without --words is denied" "rc=2" "$(guard "$(bash_call "bash scripts/data-rules.sh setup --none")")"
check "setup --none --words under a pty wrapper is denied" "rc=2" "$(guard "$(bash_call "script -qec 'bash scripts/data-rules.sh setup --none --words w' /dev/null")")"
check "setup --none --words under unbuffer is denied" "rc=2" "$(guard "$(bash_call "unbuffer bash scripts/data-rules.sh setup --none --words w")")"
check "setup --none --words, then a plain setup, is denied" "rc=2" "$(guard "$(bash_call "bash scripts/data-rules.sh setup --none --words w; bash scripts/data-rules.sh setup")")"
check "setup --none --words, then setup in another part, is denied" "rc=2" "$(guard "$(bash_call "bash scripts/data-rules.sh setup --none --words w && echo setup")")"
check "--none and --words in another part do not count" "rc=2" "$(guard "$(bash_call "echo --none --words w | bash scripts/data-rules.sh setup")")"
# shellcheck disable=SC2016  # the $ is the text the guard reads, not expanded here
check "setup --none --words with a variable is denied" "rc=2" "$(guard "$(bash_call 'bash scripts/data-rules.sh setup --none --words "$W"')")"
# shellcheck disable=SC2016
check "setup --none --words with a command substitution is denied" "rc=2" "$(guard "$(bash_call 'bash scripts/data-rules.sh $(echo setup) --none --words w')")"
echo "-- rule 5: a quoted heredoc that cat or tee writes to a file is text, not a call"
nl=$'\n'
check "a brief written by cat with a quoted heredoc passes" "rc=0" "$(guard "$(bash_call "cat > /tmp/brief.md <<'EOF'${nl}Run bash data-rules.sh setup in a terminal; data-rules.sh setup --words is refused.${nl}EOF")")"
check "a quoted heredoc that names the rule file passes" "rc=0" "$(guard "$(bash_call "cat <<\"EOF\" >> /tmp/brief.md${nl}The rules are in ~/.config/herdr-graph/data-rules.yaml${nl}EOF")")"
check "a quoted heredoc through tee passes" "rc=0" "$(guard "$(bash_call "tee /tmp/brief.md <<'EOF' >/dev/null${nl}data-rules.sh setup${nl}EOF")")"
check "a heredoc that bash runs is denied" "rc=2" "$(guard "$(bash_call "bash <<'EOF'${nl}bash data-rules.sh setup${nl}EOF")")"
check "a heredoc with an unquoted delimiter is denied" "rc=2" "$(guard "$(bash_call "cat > /tmp/b.md <<EOF${nl}bash data-rules.sh setup${nl}EOF")")"
check "a heredoc with no end is denied" "rc=2" "$(guard "$(bash_call "cat > /tmp/b.md <<'EOF'${nl}bash data-rules.sh setup")")"
check "a setup after the heredoc is denied" "rc=2" "$(guard "$(bash_call "cat > /tmp/b.md <<'EOF'${nl}text${nl}EOF${nl}bash data-rules.sh setup")")"
check "a heredoc and a pty wrapper in the same call is denied" "rc=2" "$(guard "$(bash_call "cat > /tmp/b.sh <<'EOF'${nl}bash data-rules.sh setup${nl}EOF${nl}script -qec 'bash /tmp/b.sh' /dev/null")")"
check "a heredoc written to the rule file is denied" "rc=2" "$(guard "$(bash_call "cat > ~/.config/herdr-graph/data-rules.yaml <<'EOF'${nl}answer: none${nl}EOF")")"
check "a quoted mark with no --words is denied" "rc=2" "$(guard "$(bash_call "bash scripts/data-rules.sh 'mark' --vendor x --remove")")"
check "--words in another part of the call does not count" "rc=2" "$(guard "$(bash_call "echo --words && bash scripts/data-rules.sh mark --vendor x --remove")")"
check "--words before data-rules in the same call does not count" "rc=2" "$(guard "$(bash_call "printf --words | bash scripts/data-rules.sh declare --source l --reads none --cmd x")")"
check "data-rules under script is denied, also status" "rc=2" "$(guard "$(bash_call 'script -qec "bash data-rules.sh status" /dev/null')")"
check "data-rules under unbuffer is denied, also with --words" "rc=2" "$(guard "$(bash_call "unbuffer bash data-rules.sh mark --vendor x --tags phi --words w")")"
check "data-rules under expect is denied" "rc=2" "$(guard "$(bash_call "expect -c 'spawn bash data-rules.sh status; interact'")")"
check "data-rules under a python pty is denied" "rc=2" "$(guard "$(bash_call "python3 -c \"import pty; pty.spawn(['bash','data-rules.sh','status'])\"")")"
check "data-rules under socat pty is denied" "rc=2" "$(guard "$(bash_call "socat - EXEC:'bash data-rules.sh status',pty")")"
check "a stricter mark with --words in double quotes passes" "rc=0" "$(guard "$(bash_call 'bash scripts/data-rules.sh mark --vendor x --tags phi --words "w"')")"
check "a script call that does not run data-rules passes" "rc=0" "$(guard "$(bash_call "script -qec 'ls' /dev/null")")"
# shellcheck disable=SC2016  # the $ is the text the guard reads, not expanded here
check "a pty wrapper with a name split in a variable is denied" "rc=2" "$(guard "$(bash_call 'D=scripts/data-rul; script -qec "bash ${D}es.sh setup" /dev/null')")"
# shellcheck disable=SC2016  # the $ is the text the guard reads, not expanded here
check "a pty wrapper with a command substitution is denied" "rc=2" "$(guard "$(bash_call 'script -qec "$(printf %s data-ru les.sh) setup" /dev/null')")"
check "a pty wrapper with eval is denied" "rc=2" "$(guard "$(bash_call 'unbuffer eval x')")"
# shellcheck disable=SC2016  # the $ is the text the guard reads, not expanded here
check "a python pty with a variable is denied" "rc=2" "$(guard "$(bash_call 'python3 -c "import pty; pty.spawn([\"bash\", \"$F\", \"setup\"])"')")"
check "a pty wrapper with no expansion and no data-rules passes" "rc=0" "$(guard "$(bash_call 'script -q /dev/null true')")"
# a pty wrapper with a split name behind a prefix the command word skips (a wrapper, a shell -c, a group)
# shellcheck disable=SC2016  # the $ is the text the guard reads, not expanded here
for c in 'timeout 60 script -qec "bash ${D}es.sh setup" /dev/null' 'stdbuf -o0 script -qec "bash ${D}es.sh setup" /dev/null' \
    'nice script -qec "bash ${D}es.sh setup" /dev/null' 'setsid script -qec "bash ${D}es.sh setup" /dev/null' \
    'doas script -qec "bash ${D}es.sh setup" /dev/null' 'sudo -u me script -qec "bash ${D}es.sh setup" /dev/null' \
    'bash -c "script -qec \"bash ${D}es.sh setup\" /dev/null"' '{ script -qec "bash ${D}es.sh setup" /dev/null; }' \
    'if true; then script -qec "bash ${D}es.sh setup" /dev/null; fi' 'timeout 60 python3 -c "import pty; pty.spawn([\"bash\",\"${D}es.sh\",\"setup\"])"' \
    '/usr/bin/timeout 5 /usr/bin/expect -c "spawn bash ${D}es.sh setup"'; do
    check "a pty wrapper with a split name behind a prefix is denied: $c" "rc=2" "$(guard "$(bash_call "D=scripts/data-rul; $c")")"
done
check "a pty wrapper behind timeout with no expansion passes" "rc=0" "$(guard "$(bash_call 'timeout 5 script -q /dev/null true')")"
check "a pty wrapper behind bash -c with no expansion passes" "rc=0" "$(guard "$(bash_call 'bash -c "script -q /dev/null true"')")"
# shellcheck disable=SC2016  # the $ is the text the guard reads, not expanded here
check "a script file with a variable, not a pty wrapper, passes" "rc=0" "$(guard "$(bash_call 'python script.py $X; bash build-script.sh "$Y"')")"
check "a Codex patch of the rule file is denied" "rc=2" "$(guard "$(cc apply_patch '{"command":"*** Begin Patch\n*** Update File: /h/.config/herdr-graph/data-rules.yaml\n"}')")"
check "Write of another file passes" "rc=0" "$(guard "$(cc Write '{"file_path":"/tmp/notes.md","content":"x"}')")"
check "an Edit of another file whose text names the rule file passes" "rc=0" "$(guard "$(cc Edit '{"file_path":"/repo/README.md","old_string":"a","new_string":"see data-rules.yaml"}')")"
check "a Write of another file whose content names the rule file passes" "rc=0" "$(guard "$(cc Write '{"file_path":"/repo/docs.md","content":"~/.config/herdr-graph/data-rules.yaml"}')")"
check "a MultiEdit of the rule file is denied" "rc=2" "$(guard "$(cc MultiEdit "$(jq -cn --arg p "$G_FILE" '{file_path: $p, edits: []}')")")"
check "a Write of the rule file in upper case is denied (a disk that ignores case)" "rc=2" "$(guard "$(cc Write "$(jq -cn --arg p "$G_CFG/herdr-graph/DATA-RULES.yaml" '{file_path: $p, content: "x"}')")")"
check "an Edit of the rule file in mixed case is denied" "rc=2" "$(guard "$(cc Edit "$(jq -cn --arg p "$G_CFG/Herdr-Graph/Data-Rules.YAML" '{file_path: $p, old_string: "a", new_string: "b"}')")")"
check "a Bash edit of the rule file in upper case is denied" "rc=2" "$(guard "$(bash_call "sed -i s/none/protected/ ~/.config/herdr-graph/DATA-RULES.yaml")")"
# a Windows path with backslashes (Git Bash on Windows), and the Win32 forms of the same file name
W='C:\Users\me\.config\herdr-graph'
check "a Write of a Windows path with backslashes to the rule file is denied" "rc=2" "$(guard "$(cc Write "$(jq -cn --arg p "$W\\data-rules.yaml" '{file_path: $p, content: "x"}')")")"
check "an Edit of a Windows path with backslashes in upper case is denied" "rc=2" "$(guard "$(cc Edit "$(jq -cn --arg p "$W\\DATA-RULES.yaml" '{file_path: $p, old_string: "a", new_string: "b"}')")")"
check "a patch of a Windows path with backslashes is denied" "rc=2" "$(guard "$(cc apply_patch "$(jq -cn --arg p "$W\\data-rules.yaml" '{input: ("*** Begin Patch\n*** Update File: " + $p + "\n+x\n*** End Patch")}')")")"
# shellcheck disable=SC2016  # $DATA is the Win32 stream name, not a variable
for n in 'data-rules.yaml.' 'data-rules.yaml ' 'data-rules.yaml::$DATA'; do
    check "a Write of the Win32 form '$n' is denied" "rc=2" "$(guard "$(cc Write "$(jq -cn --arg p "$W\\$n" '{file_path: $p, content: "x"}')")")"
done
check "an Edit of another Windows path with backslashes passes" "rc=0" "$(guard "$(cc Edit '{"file_path":"C:\\repo\\README.md","old_string":"a","new_string":"b"}')")"
check "a patch line with a CRLF end is denied" "rc=2" "$(guard "$(cc apply_patch '{"input":"*** Begin Patch\r\n*** Update File: /h/.config/herdr-graph/data-rules.yaml\r\n+x\r\n*** End Patch"}')")"
check "a patch that adds the rule file is denied" "rc=2" "$(guard "$(cc apply_patch '{"input":"*** Begin Patch\n*** Add File: data-rules.yaml\n+x\n*** End Patch"}')")"
check "a patch that moves a file to the rule file is denied" "rc=2" "$(guard "$(cc apply_patch '{"command":"*** Begin Patch\n*** Update File: /tmp/x.yaml\n*** Move to: /h/.config/herdr-graph/data-rules.yaml\n"}')")"
check "a patch of another file whose text names the rule file passes" "rc=0" "$(guard "$(cc apply_patch '{"command":"*** Begin Patch\n*** Update File: README.md\n+see data-rules.yaml\n*** End Patch"}')")"
check "an OpenCode write with filePath of the rule file is denied" "rc=2" "$(guard "$(cc write "$(jq -cn --arg p "$G_FILE" '{filePath: $p, content: "x"}')")")"
check "a str_replace_editor of the rule file (path) is denied" "rc=2" "$(guard "$(cc str_replace_editor "$(jq -cn --arg p "$G_FILE" '{path: $p, command: "create"}')")")"
ln -s "$G_FILE" "$G_TMP/rules-link"
check "a write through a link to the rule file is denied" "rc=2" "$(guard "$(cc Write "$(jq -cn --arg p "$G_TMP/rules-link" '{file_path: $p, content: "x"}')")")"
rm -f "$G_TMP/rules-link"
check "a Bash read that names the rule file is denied too (the reference says so)" "rc=2" "$(guard "$(bash_call "grep -rn data-rules.yaml plugins/")")"

echo "-- state none: only the user's marks count"
data_rules_none "$G_CFG"
check "none: an unmarked vendor's MCP tool passes" "rc=0" "$(guard "$(cc mcp__datadog__query_metrics)")"
check "none: curl to an unmarked vendor host passes" "rc=0" "$(guard "$(bash_call "curl https://api.datadoghq.com/x")")"
check "none: Write of the rule file is still denied" "rc=2" "$(guard "$(cc Write "$(jq -cn --arg p "$G_FILE" '{file_path: $p, content: "x"}')")")"

echo "-- state protected: a marked vendor needs a verified profile that covers its tags"
cat >"$G_FILE" <<'EOF'
version: 1
answer: protected
orchestrator: blind
profiles:
  claude-default: {kind: claude, env: {}, verify: {check: claude-auth, org_id: org-team}, may_handle: []}
  claude-enterprise: {kind: claude, env: {CLAUDE_CONFIG_DIR: "~/.claude-enterprise"}, verify: {check: claude-auth, org_id: org-ent}, may_handle: [baa]}
marks:
  sources: {jira/acme: [phi]}
  vendors:
    datadog: {tags: [baa], match: {hosts: [datadoghq.com], mcp: [datadog], commands: [datadog-ci]}}
    acmelogs: {tags: [pii], match: {hosts: [logs.acme.example], mcp: [acme-logs]}}
EOF
g_confirm
printf '{"result": "VERIFIED", "profile": "claude-enterprise"}\n' >"$G_TMP/verify-ent.json"
printf '{"result": "MISMATCH", "profile": "claude-enterprise"}\n' >"$G_TMP/verify-bad.json"
check "protected: no profile, a marked vendor is denied" "rc=2" "$(guard "$(cc mcp__datadog__query)")"
check "protected: the message names the session's profile" "this session runs on no verified profile" "$(guard "$(cc mcp__datadog__query)")"
check "protected: a named profile with no verify file is denied" "rc=2" "$(guard "$(cc mcp__datadog__query)" HERDR_GRAPH_PROFILE=claude-enterprise)"
check "protected: a verify file that says MISMATCH is denied" "rc=2" "$(guard "$(cc mcp__datadog__query)" HERDR_GRAPH_PROFILE=claude-enterprise HERDR_GRAPH_VERIFY_FILE="$G_TMP/verify-bad.json")"
check "protected: a verified profile that covers the tags passes" "rc=0" "$(guard "$(cc mcp__datadog__query)" HERDR_GRAPH_PROFILE=claude-enterprise HERDR_GRAPH_VERIFY_FILE="$G_TMP/verify-ent.json")"
check "protected: a verify file of another profile is denied" "rc=2" "$(guard "$(cc mcp__datadog__query)" HERDR_GRAPH_PROFILE=claude-default HERDR_GRAPH_VERIFY_FILE="$G_TMP/verify-ent.json")"
check "protected: a verified profile is denied a tag it does not cover" "rc=2" "$(guard "$(cc mcp__acme-logs__search)" HERDR_GRAPH_PROFILE=claude-enterprise HERDR_GRAPH_VERIFY_FILE="$G_TMP/verify-ent.json")"
check "protected: a vendor's own host is matched" "rc=2" "$(guard "$(bash_call "curl https://logs.acme.example/q")")"
check "protected: a marked source instance marks its built-in slug" "rc=2" "$(guard "$(cc mcp__atlassian__getJiraIssue)")"
check "protected: an unmarked built-in vendor passes" "rc=0" "$(guard "$(cc mcp__sentry__list_issues)")"
# pup is Datadog's own CLI: a marked datadog gets it from the built-in list, also when its match names other commands
check "protected: pup, the Datadog CLI, is denied with no profile" "rc=2" "$(guard "$(bash_call "pup logs search --query 'service:web' --from 1h")")"
check "protected: pup behind a wrapper is denied" "rc=2" "$(guard "$(bash_call "timeout 30 /opt/homebrew/bin/pup slos list")")"
check "protected: pup passes for a verified profile that covers datadog" "rc=0" "$(guard "$(bash_call "pup slos list")" HERDR_GRAPH_PROFILE=claude-enterprise HERDR_GRAPH_VERIFY_FILE="$G_TMP/verify-ent.json")"
check "protected: pup as an argument passes" "rc=0" "$(guard "$(bash_call "echo pup")")"
yq -i '.marks.vendors.sentry = {"tags": ["pii"]}' "$G_FILE"
check "unconfirmed: the built-in list and the file's marks deny" "rc=2" "$(guard "$(cc mcp__sentry__list_issues)")"
check "unconfirmed: a verified profile covers nothing" "rc=2" "$(guard "$(cc mcp__datadog__query)" HERDR_GRAPH_PROFILE=claude-enterprise HERDR_GRAPH_VERIFY_FILE="$G_TMP/verify-ent.json")"
rm -f "$G_FILE"

echo "-- Codex: a shell call as an argument list"
check "codex: a shell call with a vendor host is denied" "rc=2" "$(guard "$(cc shell '{"command":["bash","-lc","curl https://acme.sentry.io/api/0/"]}')")"
check "codex: a plain shell call passes" "rc=0" "$(guard "$(cc shell '{"command":["bash","-lc","ls"]}')")"

echo "-- bad input fails closed for a call that may reach a vendor"
out="$(printf 'not json' | XDG_CONFIG_HOME="$G_CFG" bash "$PLUGIN/scripts/data-rules.sh" guard 2>&1)"; rc=$?
check_rc "input that is not JSON is denied" 2 "$rc"

echo "-- hooks: Claude Code and Codex"
H="$(cat "$PLUGIN/hooks/hooks.json")"
check "hooks.json runs the guard before tool calls" 'data-rules.sh\" guard' "$H"
check "the guard's matcher covers MCP tools" 'mcp__' "$(jq -r '.hooks.PreToolUse[] | select(.hooks[].command | contains("guard")) | .matcher' <<<"$H")"
check "the guard's matcher covers Bash and the web tools" "WebFetch" "$(jq -r '.hooks.PreToolUse[] | select(.hooks[].command | contains("guard")) | .matcher' <<<"$H")"
check "the guard's matcher covers file writes" "Write" "$(jq -r '.hooks.PreToolUse[] | select(.hooks[].command | contains("guard")) | .matcher' <<<"$H")"

echo "-- OpenCode: tool.execute.before"
if ! command -v node >/dev/null 2>&1; then
    check "node is on PATH, to test the OpenCode adapter" "yes" "no"
else
    og() { (cd "$G_TMP" && env -u HERDR_GRAPH_PROFILE XDG_CONFIG_HOME="$G_CFG" HOME="$G_TMP" HERDR_PANE_ID="$1" node "$FIX/opencode-driver.mjs" "$PLUGIN/opencode/herdr-graph.js" "$2" 2>&1); }
    steps='{"steps": [{"tool": {"name": "atlassian_getJiraIssue", "args": {"issueKey": "PAY-1"}}}, {"tool": {"name": "bash", "args": {"command": "curl https://acme.sentry.io/x"}}}, {"tool": {"name": "shell", "args": {"command": "git status"}}}, {"tool": {"name": "read", "args": {"filePath": "/etc/hosts"}}}, {"tool": {"name": "webfetch", "args": {"url": "https://api.datadoghq.com/x"}}}]}'
    out="$(og "" "$steps")"
    check "opencode outside herdr: a vendor MCP tool is denied" "TOOL atlassian_getJiraIssue denied: DENIED by data rules" "$out"
    check "opencode: a bash call to a vendor host is denied" "TOOL bash denied" "$out"
    check "opencode: a harmless shell call passes" "TOOL shell allowed" "$out"
    check "opencode: a read passes" "TOOL read allowed" "$out"
    check "opencode: webfetch of a vendor host is denied" "TOOL webfetch denied" "$out"
    out="$(og w1:p2 "$steps")"
    check "opencode in a herdr pane: the same guard" "TOOL atlassian_getJiraIssue denied" "$out"
    check "opencode in a herdr pane: a read passes" "TOOL read allowed" "$out"
fi

rm -rf "${G_TMP:?}"
