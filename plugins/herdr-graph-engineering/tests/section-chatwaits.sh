#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes: the commands are text for the check, never run here
# section-chatwaits.sh -- sourced by run-tests.sh; do not run standalone.
# How long a shell command waits (src/waits.awk): each form of a wait, and each text that only names one.
# No command of these tables runs: the check reads text.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

CW_AWK="$PLUGIN/scripts/src/waits.awk"
cw() { local o; o="$(LC_ALL=C "${CW_BIN:-awk}" -f "$CW_AWK" <<<"$1")"; printf "%s\n" "${o%%$'\t'*}"; }
# stops SECONDS COMMAND: the command counts SECONDS (5 or more, or "long": no known end)
CW_MISS="" # each command that the parser stops, and that the quick look of the hook (src/wait-words) lets through
cw_words() {
    local w=""
    case "$1" in *herdr*) return 0 ;; esac
    while IFS= read -r w; do
        [ -n "$w" ] || continue
        case "$1" in *"$w"*) return 0 ;; esac
    done <"$PLUGIN/scripts/src/wait-words"
    CW_MISS="$CW_MISS${1//$'\n'/ | }; "
}
stops() { check_eq "a wait: ${2//$'\n'/ | }" "$1" "$(cw "$2")"; cw_words "$2"; }
# free COMMAND [SECONDS]: under 5 s
free() { check_eq "no wait: ${1//$'\n'/ | }" "${2:-0}" "$(cw "$1")"; }

cw_table() {
echo "== chat waits: sleep, in each place (${CW_BIN:-awk}) =="
stops 45 'sleep 45'
stops 5 'sleep 5'
stops 5 'sleep 5s'
stops 120 'sleep 2m'
stops 3600 'sleep 1h'
stops 65 'sleep 1m 5'
stops 5.5 'sleep 5.5'
stops long 'sleep infinity'
stops long 'sleep $N'
stops 30 'N=30; sleep $N'
stops 30 '/bin/sleep 30'
stops 30 '\sleep 30'
stops 30 'command sleep 30'
stops 30 'env A=1 sleep 30'
stops 30 'A=1 sleep 30'
stops 30 'time sleep 30'
stops 30 'nice -n 5 sleep 30'
stops 30 'nohup sleep 30'
stops 30 'sleep 30 >/dev/null 2>&1'
stops 45 'sleep 45; bash status.sh --text'
stops 45 'sleep 45 && cat f'
stops 45 'cd /tmp && sleep 45 ; ls'
stops 45 $'cd /tmp\nsleep 45\nls'
stops 45 $'sleep \\\n45'
stops 6 'sleep 3; date; sleep 3'
stops 45 'sleep 45 | cat'
stops 30 'false || sleep 30'
stops 30 'if true; then sleep 30; else ls; fi'
stops 30 'if [[ $a =~ (x|y) ]]; then sleep 30; fi'
stops 30 'case "$x" in a) ls ;; b|c) sleep 30 ;; esac'
stops 30 '{ sleep 30; }'
stops 30 'f() { sleep 30; }; f'
stops 30 'function f { sleep 30; }; f'
stops 30 '! sleep 30'
stops 30 'timeout 60 sleep 30'
stops 20 'timeout -k 2 20 sleep 100'
stops 30 'xargs sleep 30'
stops 30 'ls # a remark
sleep 30'

echo "== chat waits: in a subshell, in bash -c =="
stops 30 '(sleep 30)'
stops 30 '(cd /tmp; (sleep 30); ls)'
stops 30 'x=$(sleep 30; echo a)'
stops 30 'echo "$(sleep 30)"'
stops 30 'echo `sleep 30`'
stops 30 'cat <(sleep 30)'
stops 30 'cat < <(sleep 30)'
stops 30 "bash -c 'sleep 30'"
stops 30 'bash -c "sleep 30; ls"'
stops 30 "sh -c 'sleep 30'"
stops 30 "zsh -lc 'sleep 30'"
stops 30 "bash -o pipefail -c 'sleep 30'"
stops 30 "bash -c 'bash -c \"sleep 30\"'"
stops 30 "eval 'sleep 30'"
stops 30 "ssh -p 22 host 'sleep 30'"
stops 30 $'bash <<\'EOF\'\nsleep 30\nEOF'
stops 30 "bash <<<'sleep 30'"

echo "== chat waits: in a loop =="
stops 30 'for i in 1 2 3; do sleep 10; done'
stops 8 'for i in 1 2 3 4; do sleep 2; done'
stops 60 'for i in $(seq 1 30); do sleep 2; done'
stops 60 'for i in $(seq 30); do sleep 2; done'
stops 60 'for i in {1..30}; do sleep 2; done'
stops 60 'for ((i=0; i<30; i++)); do sleep 2; done'
stops long 'for i in $LIST; do sleep 2; done'
stops long 'for f in *.log; do sleep 1; done'
stops long 'while true; do date; sleep 1; done'
stops long 'until grep -q done f; do sleep 2; done'
stops long 'while ! test -f x; do sleep 0.5; done; cat x'
stops long 'while sleep 1; do ls; done'
stops long $'while :\ndo\n  sleep 1\ndone'
stops long "bash -c 'while :; do sleep 1; done'"
stops 12 'for a in 1 2; do for b in 1 2 3; do sleep 2; done; done'
stops 30 'sleep 30 & wait'
stops 30 'sleep 30 & P=$!; ls; wait $P'

echo "== chat waits: the wait commands of this plugin and of common tools =="
stops 600 'bash /p/scripts/wait.sh --timeout 600 --pid 1'
stops 600 'bash "../../scripts/wait.sh" --pid 1 --timeout 600'
stops 600 'scripts/wait.sh --timeout=600 --pid 1'
stops long 'bash /p/scripts/await.sh --session graph'
stops 1800 'bash /p/scripts/await-env.sh --lane l --node n'
stops 60 'bash /p/scripts/await-env.sh --lane l --node n --timeout 60'
stops 900 'bash /p/scripts/pr-ci.sh --pr u --wait --timeout 900'
stops 1800 'bash /p/scripts/gate.sh --lane l --node n --pane p'
stops 1800 'bash /p/scripts/gate.sh --wait --lane l --node n'
stops 540 'bash /p/scripts/listen.sh a b'
stops long 'bash /p/scripts/events.sh watch'
stops 540 'herdr agent wait x --until idle --timeout 540000'
stops long 'herdr agent wait x'
stops long 'herdr pane wait-output p --match x'
stops long 'herdr agent prompt x "go on" --wait'
stops 600 'herdr agent prompt x "go on" --wait --until idle --timeout 600000'
stops long 'herdr agent prompt x "--until working" --wait'
stops long 'await x'
stops long 'gh run watch 12'
stops long 'gh pr checks 12 --watch'
stops long 'gh event listen --resource u'
stops long 'npm test -- --watch'
stops long 'tsc --watch'
stops long 'watch -n 2 ls'
stops long 'tail -f log'
stops long 'tail -n 20 -F log'
stops long 'tail -fn20 log'
stops long 'tail --follow=name log'
stops long 'tail -f log | grep x'
stops 60 'timeout 60 tail -f log'
stops long 'journalctl -u x -f'
stops long 'docker logs -f c'
stops long 'docker compose logs --follow'
stops long 'docker wait c'
stops long 'kubectl get pods -w'
stops long 'kubectl wait --for=condition=ready pod/x'
stops long 'kubectl rollout status d/x'
stops long 'aws ec2 wait instance-running'
stops long 'inotifywait f'

echo "== chat waits: an option before the subcommand, and other forms of a watch =="
stops long 'docker compose -f a.yml logs -f app'
stops long 'docker compose -f a.yml -p x logs --tail 20 --follow app'
stops long 'docker-compose --file a.yml logs -f'
stops long 'docker --context c logs -tf c'
stops long 'docker logs --follow=true c'
stops long 'docker container logs -f c'
stops long 'docker compose wait x'
stops long 'docker container wait x'
stops long 'docker compose -f a.yml up --watch'
stops long 'kubectl logs -f p'
stops long 'kubectl -n ns logs -f p'
stops long 'kubectl -n ns wait pod/x --for=condition=Ready'
stops 60 'kubectl --context c wait pod/x --for=condition=Ready --timeout=60s'
stops long 'kubectl --namespace ns rollout status d/x'
stops long 'kubectl get pods --watch=true'
stops long 'oc -n ns get pods -w'
stops long 'herdr --session s agent wait x'
stops 60 'herdr --session s agent wait x --timeout 60000'
stops long 'gh -R a/b run watch 12'
stops long 'gh run -R a/b watch 12'
stops 1800 'gh event listen --resource u --timeout 30m'
stops long 'aws --region r ec2 wait instance-running'
stops long 'aws logs tail g --follow'
stops long 'journalctl -xefu x'
stops long 'watch df -h'
stops long 'jest --watchAll'
stops long 'npx vitest watch'
stops long 'npm run watch'
stops long 'npm --prefix web run build:watch'
stops long 'pnpm exec vitest watch'
stops long 'yarn watch'
stops long 'cargo watch -x test'

echo "== chat waits: short, or in the background of the shell =="
free 'sleep 4' 4
free 'sleep 0.5; ls' 0.5
free 'for i in 1 2; do sleep 2; done' 4
free 'timeout 3 tail -f log' 3
free 'timeout 60 make'
free 'bash wait.sh --timeout 3 --pid 1' 3
free 'sleep 30 &'
free 'nohup bash -c "sleep 30" >f 2>&1 &'
free '(sleep 30 &)'
free '(while :; do sleep 2; done) >/dev/null 2>&1 & echo $!'
free 'while read -r x; do echo "$x"; done <f'
free 'f() { sleep 30; }'
free 'bash gate.sh --lane l --node n --pane p --detach'
free 'bash gate.sh --collect --lane l --node n'
free 'bash pr-ci.sh --pr u'
free 'make & wait'

echo "== chat waits: text that only names a wait =="
free 'echo sleep 30'
free 'echo "sleep 30; tail -f x"'
free "printf '%s' 'while :; do sleep 5; done'"
free 'git commit -m "sleep 30 is gone"'
free "git commit -m 'fix: do not sleep 30; use wait'"
free $'git commit -m "$(cat <<\'EOF\'\nfix: don\'t wait (see 1)\n\nsleep 30\nwhile :; do sleep 5; done\nEOF\n)"'
free $'cat >run.sh <<\'EOF\'\n#!/bin/bash\nsleep 30\nEOF\nchmod +x run.sh'
free $'cat <<EOF >f\nsleep 30\ntail -f x\nEOF'
free $'cat <<-EOF\n\tsleep 30\n\tEOF\nls'
free $'python3 - <<\'EOF\'\nprint("sleep 30")\nEOF'
free 'grep -rn "sleep 30" scripts'
free 'grep -rn sleep .'
free "rg 'tail -f' ."
free 'grep -- --watch f'
free 'cat sleep'
free 'rm -f sleep.txt wait.sh'
free 'cat scripts/wait.sh'
free 'ls tests/sleep 30'
free 'bash tests/sleep-test.sh 30'
free 'bash run.sh "sleep 30"'
free 'which sleep'
free 'command -v sleep'
free 'man sleep'
free 'sleep --help'
free 'ls # sleep 30'
free 'x="sleep 30"; echo "$x"'
free 'x=(sleep 30); echo "${x[@]}"'
free 'echo $((1 << 2)); ls'
free '((x = 1 << 2)); ls'
free 'jq ".sleep" f'
free "awk '/sleep/ {print 30}' f"
free 'tail -n 30 f'
free 'tail -30 f'
free 'tail -n 5 -- -f'
free 'git log --follow f'
free 'gh run view 12 --log-failed'
free 'gh pr view 1 --json title'
free 'npm test -- --watch=false'
free 'npm test -- --watch false'
free 'docker logs c'
free 'kubectl get pods'
free 'docker compose -f docker-compose.yml logs app'
free 'docker compose -f a.yml logs --tail 20 app'
free 'docker compose --profile p -f a.yml logs app'
free 'docker-compose -f a.yml logs'
free 'docker -H h logs c'
free "docker inspect -f '{{.State}}' logs"
free 'docker compose -f wait ps'
free 'docker rm -f logs'
free 'kubectl -f x logs p'
free 'kubectl apply -f logs'
free 'kubectl delete -f wait'
free 'kubectl exec p -- grep -w x f'
free 'kubectl rollout status d/x --watch=false'
free 'kubectl rollout history d/status'
free 'gh browse watch'
free 'journalctl -u x -n 20'
free 'journalctl -ufoo'
free 'watch --version'
free 'jest --watchAll=false'
free 'npm install watch'
free 'npm run build'
free 'npx vitest run'
free 'cargo build'
free 'bash -n scripts/wait.sh'
free 'bash -n scripts/await.sh'
free 'sh -xn scripts/wait.sh'
free 'bash -o noexec scripts/wait.sh'
free "bash -n -c 'sleep 30'"
free 'bash lane.sh note --lane l --text "wait: sleep 30 --watch"'
free 'herdr agent prompt x "sleep 30 then --wait"'
free 'herdr agent prompt x "go on" --wait --until working --timeout 600000'
free 'herdr agent prompt x "go on" --wait --until=working'
free 'find . -name "*sleep*" -newer 30'
free 'ls "unclosed sleep 30'
free ''
}

# the awk of this host, and each other one that is installed (macOS has the BWK awk, Debian mawk)
for CW_BIN in awk gawk mawk original-awk bwk; do
    command -v "$CW_BIN" >/dev/null 2>&1 || continue
    [ "$CW_BIN" = awk ] || ! [ "$(command -v "$CW_BIN")" -ef "$(command -v awk)" ] || continue
    cw_table
done
CW_BIN="awk"

echo "== chat waits: the quick word list and the parser agree =="
check_eq "each wait of the table has a word of wait-words, or herdr" "" "$CW_MISS"

echo "== chat waits: a long command =="
cw_long="$(for i in $(seq 1 4000); do printf 'echo "part %s" >/dev/null; ' "$i"; done)"
CW_T="$SECONDS"
check_eq "a command of 100,000 characters is read to its end" 30 "$(cw "$cw_long sleep 30")"
check_rc "in some seconds at most" 0 "$([ $((SECONDS - CW_T)) -le 8 ] && echo 0 || echo 1)"
check "the output names the wait" "sleep 45" "$(printf 'ls; sleep 45' | LC_ALL=C awk -f "$CW_AWK" | cut -f2)"
unset CW_AWK CW_BIN CW_MISS CW_T cw_long
unset -f cw cw_words stops free cw_table
