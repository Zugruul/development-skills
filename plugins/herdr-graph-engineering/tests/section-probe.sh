#!/usr/bin/env bash
# section-probe.sh -- sourced by run-tests.sh; do not run standalone.
# The generic probe model of a monitor lane (monitor.sh probe): read, parse, test, one JSON line per
# probe; the read-only guard that checks every probe before it runs (a table of allowed, refused and
# unknown commands; the shell shape; an approval stored as a monitor_allow rule; HTTP and MCP read
# only; a production target needs the user's words); secrets masked in every output; the per-probe
# time limit and the minimum interval.
# shellcheck disable=SC2016  # single quotes: literal commands for the guard
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# the git config of the host stays out: a runner with git-lfs sets filter.lfs.clean in its system or
# global config, and the guard then refuses every git read (each case below sets its own config)
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
P_TMP="$(mktemp -d)"
P_REPO="$P_TMP/repo"
git init -q -b main "$P_REPO" && git -C "$P_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
P_DIR="$P_REPO/.git/herdr-graph"
P_BIN="$P_TMP/bin" && mkdir -p "$P_BIN"
# a computer whose data rules are set: before setup no read of an outside system runs (section-datarulesblock.sh)
data_rules_none "$P_TMP/config"
# a stub curl: the body, then the status line monitor.sh asks for with -w; the URL path picks the case
cat >"$P_BIN/curl" <<'EOF'
#!/bin/sh
for a in "$@"; do case "$a" in http*) u="$a" ;; esac; done
printf '%s\n' "$*" >>"${P_CURL_LOG:-/dev/null}"
case "$u" in
    */health) printf '{"status":"ok","pods":3}\n__HTTP_STATUS__200' ;;
    */down) printf 'bad gateway\n__HTTP_STATUS__502' ;;
    *) printf 'Authorization: Bearer abcdefghijklmnopqrstuvwxyz0123\n__HTTP_STATUS__200' ;;
esac
EOF
chmod +x "$P_BIN/curl"
ps_() { (cd "${P_CWD:-$P_REPO}" && env -u HERDR_PANE_ID -u HERDR_TAB_ID -u HERDR_WORKSPACE_ID XDG_CONFIG_HOME="$P_TMP/config" PATH="$P_BIN:$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$P_TMP" P_CURL_LOG="$P_TMP/curl.log" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$1.sh" "${@:2}"); }
pg() { ps_ monitor guard --repo "$P_REPO" --cmd "$1" 2>&1; }
pg_rc() { ps_ monitor guard --repo "$P_REPO" --cmd "$1" >/dev/null 2>&1; echo $?; }
printf '{"agents": {}}' >"$P_TMP/state.json"

echo "== probe: the guard lets read verbs of known tools pass =="
while IFS= read -r c; do
    [ -n "$c" ] || continue
    check "allowed: $c" "ALLOWED" "$(pg "$c")"
done <<'EOF'
kubectl get pods -n staging -o json
kubectl describe deploy api
kubectl logs deploy/api --tail 50
kubectl -n staging rollout status deploy/api
kubectl top pods
aws ecr describe-images --repository-name api --region eu-west-1
aws --profile ro ecs list-services --cluster c
aws s3 ls s3://bucket/
gh pr view 12 --json state
gh run list --limit 5
gh api repos/o/r/pulls
gh api -X GET repos/o/r/pulls
curl -s https://staging.example.org/health
curl -sI https://staging.example.org/
curl -X HEAD https://staging.example.org/
wget -qO- https://staging.example.org/
docker ps -a
docker logs api --tail 10
docker inspect api
git log --oneline -5
git -C /srv/app status
git rev-parse HEAD
git diff --stat
ps aux
df -h
free -m
uptime
grep -c ERROR app.log
cat /var/log/app.log | grep ERROR | wc -l
kubectl get pods -o json | jq '.items | length'
tail -n 100 app.log | awk '{print $1}' | sort | uniq -c
EOF

echo "== probe: the guard refuses write verbs, whatever the approvals =="
while IFS= read -r c; do
    [ -n "$c" ] || continue
    check "refused: $c" "REFUSED" "$(pg "$c")"
done <<'EOF'
kubectl apply -f x.yaml
kubectl delete pod x
kubectl -n x delete pod y
kubectl patch deploy api -p x
kubectl scale deploy api --replicas 0
kubectl edit deploy api
kubectl rollout restart deploy/api
kubectl exec -it api -- sh
kubectl get secret db -o yaml
aws ecr put-image --repository-name api
aws ec2 create-tags --resources i-1
aws ecs update-service --service api
aws s3 cp a s3://b/a
aws secretsmanager get-secret-value --secret-id db
aws ssm get-parameter --name db --with-decryption
gh pr merge 1
gh pr create --fill
gh pr view 1 --web
gh api -X POST repos/o/r/issues
gh api repos/o/r/issues -f title=x
gh api --method DELETE repos/o/r/git/refs/heads/x
gh auth token
curl -X POST https://staging.example.org/
curl -d a=b https://staging.example.org/
curl -o out.html https://staging.example.org/
curl -sSo out.html https://staging.example.org/
curl --request PUT https://staging.example.org/
wget https://staging.example.org/
docker rm api
docker kill api
docker run alpine
git push
git commit -m x
git -c core.pager=x log
git diff --output=x
rm -rf x
mv a b
kill 1
sort -o out app.log
uniq app.log out
env kubectl delete pod x
sudo cat /etc/shadow
bash -c ls
FOO=1 kubectl get pods
cat .env
EOF

echo "== probe: the guard refuses a shell shape that could write or run more =="
while IFS= read -r c; do
    [ -n "$c" ] || continue
    check "shape refused: $c" "REFUSED" "$(pg "$c")"
done <<'EOF'
kubectl get pods; rm x
kubectl get pods && echo done
kubectl get pods || true
echo $(id)
echo `id`
cat app.log > copy.log
cat app.log >> copy.log
cat < app.log
kubectl get pods | sh
kubectl get pods | tee pods.txt
kubectl get pods | xargs rm
cat $HOME/app.log
cat "$HOME/app.log"
kubectl get pods &
kubectl {delete,get} pods
cat app*.log
awk 'BEGIN{system("rm x")}' app.log
awk '{print > "out"}' app.log
kubectl get pods | sed -n 1p
cat 'unclosed
EOF
check "a newline is refused" "REFUSED" "$(pg "$(printf 'uptime\nrm x')")"
check "the guard says why" "no ;" "$(pg 'kubectl get pods; rm x')"
check_rc "refused: exit 6" 6 "$(pg_rc 'kubectl delete pod x')"
check_rc "allowed: exit 0" 0 "$(pg_rc 'kubectl get pods')"

echo "== probe: an unknown command needs the user's approval of that exact command, once =="
check "unknown: NEEDS APPROVAL" "NEEDS APPROVAL" "$(pg 'mytool status --env staging')"
check_rc "unknown: exit 7" 7 "$(pg_rc 'mytool status --env staging')"
check "sed is no known read tool" "NEEDS APPROVAL" "$(pg 'sed -n 1p app.log')"
P_OUT="$(ps_ monitor allow --repo "$P_REPO" --cmd 'mytool status --env staging' 2>&1)"; P_RC=$?
check_rc "an approval needs the user's words" 2 "$P_RC"
P_OUT="$(ps_ monitor allow --repo "$P_REPO" --cmd 'mytool status --env staging' --words "yes, mytool status is read only" 2>&1)"
check "the approval is stored" "ALLOWED RULE mytool status --env staging" "$P_OUT"
check "as a monitor_allow rule of the repository settings file" "mytool status --env staging" "$(yq -r '.monitor_allow[]' "$P_REPO/.herdr-graph/settings.yaml")"
check "approved: allowed now" "ALLOWED (approved)" "$(pg 'mytool status --env staging')"
check "only that exact command" "NEEDS APPROVAL" "$(pg 'mytool status --env prod')"
check_absent "monitor_allow is a repository setting (no ignored warning)" "ignored repository setting monitor_allow" "$(ps_ monitor guard --repo "$P_REPO" --cmd uptime 2>&1)"
check_rc "a refused command is never approved" 6 "$(ps_ monitor allow --repo "$P_REPO" --cmd 'kubectl delete pod x' --words yes >/dev/null 2>&1; echo $?)"
check_rc "a refused shape is never approved" 6 "$(ps_ monitor allow --repo "$P_REPO" --cmd 'mytool status; rm x' --words yes >/dev/null 2>&1; echo $?)"
check_absent "nothing refused was stored" "delete" "$(cat "$P_REPO/.herdr-graph/settings.yaml")"
printf 'monitor_allow:\n  - "mytool status --env staging"\n  - "kubectl delete pod x"\n' >"$P_REPO/.herdr-graph/settings.yaml"
check "a rule written by hand cannot approve a write verb" "REFUSED" "$(pg 'kubectl delete pod x')"
check "the setting key is listed" 'monitor_allow' "$(grep '^REPO_SETTING_KEYS=' "$PLUGIN/scripts/src/common.sh")"

echo "== probe: read, parse, test, one JSON line per probe =="
printf 'line one\nERROR disk full\nERROR disk full\nok\n' >"$P_REPO/app.log"
P_OUT="$(ps_ monitor probe --repo "$P_REPO" --name errs --read "cmd: grep -c ERROR app.log" --test "== 2" 2>&1)"
check "one JSON line" "errs" "$(jq -r .probe <<<"$P_OUT")"
check "the value" "2" "$(jq -r .value <<<"$P_OUT")"
check "the state" "ok" "$(jq -r .state <<<"$P_OUT")"
check "a time" "T" "$(jq -r .time <<<"$P_OUT")"
check "evidence" "2" "$(jq -r .evidence <<<"$P_OUT")"
check "a failed test" "fail" "$(ps_ monitor probe --repo "$P_REPO" --read "cmd: grep -c ERROR app.log" --test "< 1" 2>&1 | jq -r .state)"
check_rc "a failed test exits 1" 1 "$(ps_ monitor probe --repo "$P_REPO" --read "cmd: grep -c ERROR app.log" --test "< 1" >/dev/null 2>&1; echo $?)"
check "parse exit" "1" "$(ps_ monitor probe --repo "$P_REPO" --read "cmd: grep -q NOPE app.log" --parse exit 2>&1 | jq -r .value)"
check "parse regex with a group" "disk full" "$(ps_ monitor probe --repo "$P_REPO" --read "file: app.log" --parse 'regex:ERROR (disk [a-z]+)' 2>&1 | jq -r .value)"
check "test count on regex lines" "ok" "$(ps_ monitor probe --repo "$P_REPO" --read "file: app.log" --parse 'regex:ERROR' --test "count >= 2" 2>&1 | jq -r .state)"
check "parse text and contains" "ok" "$(ps_ monitor probe --repo "$P_REPO" --read "file: app.log" --parse 'text:disk full' --test "== true" 2>&1 | jq -r .state)"
check "test contains on raw" "ok" "$(ps_ monitor probe --repo "$P_REPO" --read "file: app.log" --test "contains disk full" 2>&1 | jq -r .state)"
check "test matches" "ok" "$(ps_ monitor probe --repo "$P_REPO" --read "file: app.log" --test "matches ^line" 2>&1 | jq -r .state)"
check "an http read: the status code, GET" "200" "$(ps_ monitor probe --repo "$P_REPO" --read "http: https://staging.example.org/health" 2>&1 | jq -r .value)"
check "parse jq on the body" "3" "$(ps_ monitor probe --repo "$P_REPO" --read "http: https://staging.example.org/health" --parse 'jq:.pods' --test "> 2" 2>&1 | jq -r .value)"
check "parse json path" "ok" "$(ps_ monitor probe --repo "$P_REPO" --read "http: https://staging.example.org/health" --parse 'json:$.status' 2>&1 | jq -r .value)"
check "a 502 fails == 200" "fail" "$(ps_ monitor probe --repo "$P_REPO" --read "http: https://staging.example.org/down" --test "== 200" 2>&1 | jq -r .state)"
check "an http POST is refused" "refused" "$(ps_ monitor probe --repo "$P_REPO" --read "http: POST https://staging.example.org/x" 2>&1 | jq -r .state)"
check "HEAD passes" "200" "$(ps_ monitor probe --repo "$P_REPO" --read "http: HEAD https://staging.example.org/health" 2>&1 | jq -r .value)"
check "an unknown command is a needs-approval probe, never run" "needs-approval" "$(ps_ monitor probe --repo "$P_REPO" --read "cmd: terraform show" 2>&1 | jq -r .state)"
check "a refused command is a refused probe" "refused" "$(ps_ monitor probe --repo "$P_REPO" --read "cmd: kubectl delete pod x" 2>&1 | jq -r .state)"
check_rc "a refused probe exits 6" 6 "$(ps_ monitor probe --repo "$P_REPO" --read "cmd: kubectl delete pod x" >/dev/null 2>&1; echo $?)"
check "a secret file is never read" "refused" "$(ps_ monitor probe --repo "$P_REPO" --read "file: .env" 2>&1 | jq -r .state)"
check "an mcp tool from the read list, with what the agent saw" "ok" "$(printf 'state: open\n' >"$P_TMP/seen.txt"; ps_ monitor probe --repo "$P_REPO" --read "mcp: github.list_pull_requests" --observed "$P_TMP/seen.txt" --test "contains open" 2>&1 | jq -r .state)"
check "a writing mcp tool is refused" "refused" "$(ps_ monitor probe --repo "$P_REPO" --read "mcp: github.create_issue" --observed "$P_TMP/seen.txt" 2>&1 | jq -r .state)"
check "an mcp tool of no known kind needs approval" "needs-approval" "$(ps_ monitor probe --repo "$P_REPO" --read "mcp: tools.frobnicate" --observed "$P_TMP/seen.txt" 2>&1 | jq -r .state)"
check "judge: the agent's value with its evidence" "looks normal" "$(ps_ monitor probe --repo "$P_REPO" --read "page: https://staging.example.org/" --parse judge --value "looks normal" --evidence "header and table drawn" 2>&1 | jq -r .value)"
check_rc "judge without evidence is a usage error" 2 "$(ps_ monitor probe --repo "$P_REPO" --read "page: https://staging.example.org/" --parse judge --value "looks normal" >/dev/null 2>&1; echo $?)"

echo "== probe: a production target needs the user's words =="
printf 'browser-forbid:\n  - "*.prod.example.com"\n' >"$P_REPO/.herdr-graph/settings.yaml"
check "a forbidden host without words is refused" "refused" "$(ps_ monitor probe --repo "$P_REPO" --read "http: https://api.prod.example.com/health" 2>&1 | jq -r .state)"
check "the evidence says why" "production" "$(ps_ monitor probe --repo "$P_REPO" --read "http: https://api.prod.example.com/health" 2>&1 | jq -r .evidence)"
check "with the user's words it reads" "200" "$(ps_ monitor probe --repo "$P_REPO" --read "http: https://api.prod.example.com/health" --production-ok "yes, read prod health" 2>&1 | jq -r .value)"
check "a command on a forbidden host too" "refused" "$(ps_ monitor probe --repo "$P_REPO" --read "cmd: curl -s https://api.prod.example.com/health" 2>&1 | jq -r .state)"

echo "== probe: secrets are masked in every output =="
cat >"$P_REPO/leak.log" <<'EOF'
Authorization: Bearer abcdefghijklmnopqrstuvwxyz0123
token ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789
password=hunter2xyz
aws AKIAABCDEFGHIJKLMNOP
url https://deploy:s3cr3tpass@registry.example.org/v2
env value envsecretvalue42
-----BEGIN RSA PRIVATE KEY-----
MIIEpAIBAAKCAQEA
-----END RSA PRIVATE KEY-----
plain line stays
EOF
P_OUT="$(MY_API_TOKEN=envsecretvalue42 ps_ monitor probe --repo "$P_REPO" --read "file: leak.log" 2>&1)"
for s in abcdefghijklmnopqrstuvwxyz0123 ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 hunter2xyz AKIAABCDEFGHIJKLMNOP s3cr3tpass envsecretvalue42 MIIEpAIBAAKCAQEA; do
    check_absent "masked: $s" "$s" "$P_OUT"
done
check "a plain line stays" "plain line stays" "$P_OUT"
check "the mask shows" "***" "$P_OUT"
check_absent "an http header is masked" "abcdefghijklmnopqrstuvwxyz0123" "$(ps_ monitor probe --repo "$P_REPO" --read "http: https://staging.example.org/headers" 2>&1)"
check_absent "monitor.sh mask masks stdin" "hunter2xyz" "$(printf 'password: hunter2xyz\n' | ps_ monitor mask 2>&1)"

echo "== probe: the per-probe time limit and the minimum interval =="
printf 'monitor_allow:\n  - "sleep 5"\n' >"$P_REPO/.herdr-graph/settings.yaml"
P_T0="$(date +%s)"
P_OUT="$(ps_ monitor probe --repo "$P_REPO" --read "cmd: sleep 5" --limit 1 2>&1)"
P_T1="$(date +%s)"
check "stopped at its limit: error" "error" "$(jq -r .state <<<"$P_OUT")"
check "the evidence says TIMEOUT" "TIMEOUT after 1s" "$(jq -r .evidence <<<"$P_OUT")"
check_rc "it did not wait the whole command" 0 "$([ $((P_T1 - P_T0)) -lt 4 ] && echo 0 || echo 1)"
check_rc "a limit over 60 s is refused" 2 "$(ps_ monitor probe --repo "$P_REPO" --read "cmd: uptime" --limit 61 >/dev/null 2>&1; echo $?)"
check "the watchdog is bash, never timeout(1)" "probe_limited" "$(cat "$PLUGIN/scripts/src/probe.sh")"
check_absent "no timeout command" "timeout \"" "$(cat "$PLUGIN/scripts/src/probe.sh")"
# a monitor lane's probes file: declared by the orchestrator, run only through monitor.sh probe
ps_ session set --key pane --value w1:p1 >/dev/null 2>&1
ps_ lane new --repo "$P_REPO" --lane pmon --pattern monitor --idea "watch staging" --owner graph --input targets="cmd: uptime" --input probes="$P_TMP/probes.yaml" >/dev/null 2>&1
cat >"$P_TMP/probes.yaml" <<'EOF'
probes:
  - name: errors
    read: "file: app.log"
    parse: "regex:ERROR"
    test: "count < 1"
    stage: app
    every: 300
  - name: health
    read: "http: https://staging.example.org/health"
    test: "== 200"
    stage: rollout
EOF
: >"$P_TMP/curl.log"
P_OUT="$(ps_ monitor probe --repo "$P_REPO" --monitor pmon 2>&1)"
check_rc "one line per probe" 2 "$(grep -c '"probe"' <<<"$P_OUT")"
check "the errors probe fails" "fail" "$(grep '"errors"' <<<"$P_OUT" | jq -r .state)"
check "the stage is carried" "rollout" "$(grep '"health"' <<<"$P_OUT" | jq -r .stage)"
check "the status file holds each probe" "fail" "$(jq -r '.probes.errors.state' "$P_DIR/pmon-status.json")"
check "with its stage" "app" "$(jq -r '.probes.errors.stage' "$P_DIR/pmon-status.json")"
P_OUT="$(ps_ monitor probe --repo "$P_REPO" --monitor pmon --name health 2>&1)"
check "a probe run again inside its interval is not run again" "true" "$(jq -r .cached <<<"$P_OUT")"
check_rc "curl ran once" 1 "$(wc -l <"$P_TMP/curl.log" | tr -d ' ')"
check "the minimum interval has a floor" "PROBE_MIN" "$(cat "$PLUGIN/scripts/monitor.sh")"

echo "== probe: a path never impersonates a known tool, in any pipe segment =="
while IFS= read -r c; do
    [ -n "$c" ] || continue
    check "path refused: $c" "REFUSED" "$(pg "$c")"
done <<'EOF'
/tmp/cat anything
./cat app.log
bin/grep x app.log
/usr/bin/kubectl get pods
kubectl get pods | /tmp/jq .
cat app.log | ./wc -l
EOF
check "a path to an unknown tool still needs approval" "NEEDS APPROVAL" "$(pg './bin/health --env staging')"
mkdir -p "$P_TMP/fake"
printf '#!/bin/sh\n: >"%s/fake-ran"\n' "$P_TMP" >"$P_TMP/fake/cat" && chmod +x "$P_TMP/fake/cat"
check "an impersonating cat is a refused probe" "refused" "$(ps_ monitor probe --repo "$P_REPO" --read "cmd: $P_TMP/fake/cat app.log" 2>&1 | jq -r .state)"
check_rc "and it never ran" 1 "$([ -e "$P_TMP/fake-ran" ] && echo 0 || echo 1)"

echo "== probe: options of a read tool never write a file or run a helper =="
while IFS= read -r c; do
    [ -n "$c" ] || continue
    check "option refused: $c" "REFUSED" "$(pg "$c")"
done <<'EOF'
wget -O - --execute=logfile=/tmp/probe-review https://staging.example.org/
wget -qO- -e logfile=x https://staging.example.org/
wget -qO- --config=x https://staging.example.org/
wget -qO- -ologfile https://staging.example.org/
wget -qO- ftp://staging.example.org/x
git diff --ext-diff
git log -p --textconv
git show --ext-diff HEAD
git cat-file --filters HEAD:app.log
git cat-file --textconv HEAD:app.log
git ls-remote --upload-pack=touch origin
git ls-remote ext::sh origin
git --exec-path=/tmp log
curl -s -w '%output{/tmp/x}' https://staging.example.org/
curl -s file:///etc/passwd
curl -s dict://staging.example.org/x
curl -u alice:pw https://staging.example.org/
curl -s --unix-socket /var/run/docker.sock https://staging.example.org/
awk -f prog.awk app.log
awk -o out '{print}' app.log
awk --dump-variables=x '{print}' app.log
awk -l lib '{print}' app.log
awk '@load "x"; {print}' app.log
sort --compress-program=sh app.log
sort -S 1M --compress-program sh app.log
grep -r token .
grep -R x /etc
grep -rn x .
grep --recursive x .
grep -d recurse x .
kubectl cluster-info dump --output-directory=x
kubectl config view --raw
gh myext list
gh auth status --show-token
gh auth status -t
gh api graphql
aws s3api get-object-torrent --bucket b --key k out
aws apigateway get-export --rest-api-id a --stage-name s --export-type swagger out.json
aws glacier get-job-output --vault-name v --job-id j out
EOF
while IFS= read -r c; do
    [ -n "$c" ] || continue
    check "option allowed: $c" "ALLOWED" "$(pg "$c")"
done <<'EOF'
wget -q -O - https://staging.example.org/
wget --spider -T 5 https://staging.example.org/
curl -sSfL --max-time 5 -H 'Accept: application/json' https://staging.example.org/
curl -s -o /dev/null -w '%{http_code}' https://staging.example.org/
awk -F, '{print $1}' app.log
git show HEAD:README.md
git log -p -- README.md
gh pr checks 12
EOF
check "a kubeconfig of its own needs approval" "NEEDS APPROVAL" "$(pg 'kubectl --kubeconfig /tmp/k get pods')"
printf '#!/bin/sh\n: >"%s/helper-ran"\n' "$P_TMP" >"$P_TMP/helper.sh" && chmod +x "$P_TMP/helper.sh"
git -C "$P_REPO" config diff.external "$P_TMP/helper.sh"
check "an external diff helper is a refused probe" "refused" "$(ps_ monitor probe --repo "$P_REPO" --read "cmd: git diff --ext-diff" 2>&1 | jq -r .state)"
check "a wget that would write its log is a refused probe" "refused" "$(ps_ monitor probe --repo "$P_REPO" --read "cmd: wget -O - --execute=logfile=$P_TMP/wget.log https://staging.example.org/" 2>&1 | jq -r .state)"
check_rc "no helper ran, no file was written" 1 "$([ -e "$P_TMP/helper-ran" ] || [ -e "$P_TMP/wget.log" ] && echo 0 || echo 1)"

git -C "$P_REPO" config --unset diff.external
echo "== probe: a git read never runs a helper that git's config or environment sets =="
# a repository whose config names helpers; each helper writes a mark when it runs
P_G="$P_TMP/grepo"
git init -q -b main "$P_G"
printf 'one\n' >"$P_G/a.txt" && printf 'x\n' >"$P_G/b.bin" && printf '*.bin diff=hx filter=hx\n' >"$P_G/.gitattributes"
git -C "$P_G" add -A && git -C "$P_G" -c user.name=t -c user.email=t@t commit -q -m init
printf 'two\n' >"$P_G/a.txt" && printf 'y\n' >"$P_G/b.bin"
for h in ext textconv clean fsmon ssh; do printf '#!/bin/sh\n: >"%s/ran-%s"\ncat\n' "$P_TMP" "$h" >"$P_TMP/h-$h.sh" && chmod +x "$P_TMP/h-$h.sh"; done
pgg() { P_CWD="$P_G" pg "$1"; }
pgg_with() { git -C "$P_G" config "$1" "$2"; pgg "$3"; git -C "$P_G" config --unset "$1"; }
check "diff.external refuses git diff, even without --ext-diff" "REFUSED" "$(pgg_with diff.external "$P_TMP/h-ext.sh" 'git diff')"
check "the verdict names the config key" "diff.external" "$(pgg_with diff.external "$P_TMP/h-ext.sh" 'git diff')"
check "diff.external refuses git show" "REFUSED" "$(pgg_with diff.external "$P_TMP/h-ext.sh" 'git show HEAD')"
check "a textconv driver refuses git log -p" "REFUSED" "$(pgg_with diff.hx.textconv "$P_TMP/h-textconv.sh" 'git log -p')"
check "a textconv driver refuses git blame" "REFUSED" "$(pgg_with diff.hx.textconv "$P_TMP/h-textconv.sh" 'git blame b.bin')"
check "an external diff driver refuses git diff" "REFUSED" "$(pgg_with diff.hx.command "$P_TMP/h-ext.sh" 'git diff')"
check "a clean filter refuses git status" "REFUSED" "$(pgg_with filter.hx.clean "$P_TMP/h-clean.sh" 'git status --short')"
check "a filter process refuses git diff" "REFUSED" "$(pgg_with filter.hx.process "$P_TMP/h-clean.sh" 'git diff --stat')"
check "an fsmonitor hook refuses git status" "REFUSED" "$(pgg_with core.fsmonitor "$P_TMP/h-fsmon.sh" 'git status')"
check "core.fsmonitor false is allowed" "ALLOWED" "$(pgg_with core.fsmonitor false 'git status')"
check "log.showSignature refuses git log (gpg runs)" "REFUSED" "$(pgg_with log.showSignature true 'git log -1')"
check "a pretty format with %G refuses git log" "REFUSED" "$(pgg_with pretty.sig '%G?' 'git log --format=sig')"
check "--show-signature is refused" "REFUSED" "$(pgg 'git log --show-signature')"
check "a %G format is refused" "REFUSED" "$(pgg "git log --format='%h %G?'")"
check "core.sshCommand refuses git ls-remote" "REFUSED" "$(pgg_with core.sshCommand "$P_TMP/h-ssh.sh" 'git ls-remote origin')"
check "a credential helper refuses git ls-remote" "REFUSED" "$(pgg_with credential.helper "$P_TMP/h-ssh.sh" 'git ls-remote origin')"
check "-C reads the config of the repository it names" "REFUSED" "$(git -C "$P_G" config diff.external "$P_TMP/h-ext.sh"; pg "git -C $P_G diff"; git -C "$P_G" config --unset diff.external)"
git init -q "$P_TMP/badcfg" && printf '[core\n' >>"$P_TMP/badcfg/.git/config"
check "an unreadable git config is refused" "REFUSED" "$(pg "git -C $P_TMP/badcfg diff")"
check "a folder that is not there is no helper" "ALLOWED" "$(pg "git -C $P_TMP/no-such-repo diff")"
check "a plain git diff with no helper is allowed" "ALLOWED" "$(pgg 'git diff')"
# git resolves a later relative -C from the earlier -C, and a relative --git-dir or --work-tree from
# the last -C; the guard reads the same repository's config (the probe runs from P_REPO, with no grepo)
git -C "$P_G" config diff.external "$P_TMP/h-ext.sh"
check "a relative -C after -C reads the nested repository's config" "REFUSED" "$(pg "git -C $P_TMP -C grepo diff")"
check "three -C steps read the config of the last one" "REFUSED" "$(pg "git -C $P_TMP -C grepo/.git -C .. diff")"
check "a relative --git-dir and --work-tree after -C read their config" "REFUSED" "$(pg "git -C $P_TMP --git-dir grepo/.git --work-tree grepo diff")"
check "--git-dir= and --work-tree= after -C read their config" "REFUSED" "$(pg "git -C $P_TMP --git-dir=grepo/.git --work-tree=grepo diff")"
check "a --git-dir before the -C is resolved from that -C too" "REFUSED" "$(pg "git --git-dir grepo/.git -C $P_TMP --work-tree grepo diff")"
check "an empty -C changes no folder" "REFUSED" "$(pg "git -C $P_TMP -C '' -C grepo diff")"
check "a probe of git -C outer -C nested diff is refused" "refused" "$(ps_ monitor probe --repo "$P_REPO" --read "cmd: git -C $P_TMP -C grepo diff" 2>&1 | jq -r .state)"
check "a probe with a relative --git-dir after -C is refused" "refused" "$(ps_ monitor probe --repo "$P_REPO" --read "cmd: git -C $P_TMP --git-dir grepo/.git --work-tree grepo diff" 2>&1 | jq -r .state)"
git -C "$P_G" config --unset diff.external
check "a nested -C that is not there is no helper" "ALLOWED" "$(pg "git -C $P_TMP -C no-such-repo diff")"
check "a relative -C chain with no helper is allowed" "ALLOWED" "$(pg "git -C $P_TMP -C grepo diff")"
# a link to a secret file, named from git's -C folder, is refused like one named from the probe's folder
printf 'k\n' >"$P_TMP/id_rsa" && ln -s "$P_TMP/id_rsa" "$P_G/notes.txt"
check "a link to a secret file under -C is refused" "REFUSED" "$(pg "git -C $P_G diff --no-index /dev/null notes.txt")"
check "a link to a secret file under a relative -C chain is refused" "REFUSED" "$(pg "git -C $P_TMP -C grepo diff --no-index /dev/null notes.txt")"
rm -f "$P_G/notes.txt"
# the probe itself: refused, and no helper ran
git -C "$P_G" config diff.external "$P_TMP/h-ext.sh"
check "a probe of git diff with diff.external is refused" "refused" "$(P_CWD="$P_G" ps_ monitor probe --repo "$P_G" --read 'cmd: git diff' 2>&1 | jq -r .state)"
git -C "$P_G" config --unset diff.external
git -C "$P_G" config diff.hx.textconv "$P_TMP/h-textconv.sh"
check "a probe of git log -p with a textconv driver is refused" "refused" "$(P_CWD="$P_G" ps_ monitor probe --repo "$P_G" --read 'cmd: git log -p' 2>&1 | jq -r .state)"
git -C "$P_G" config --unset diff.hx.textconv
git -C "$P_G" config filter.hx.clean "$P_TMP/h-clean.sh"
check "a probe of git status with a clean filter is refused" "refused" "$(P_CWD="$P_G" ps_ monitor probe --repo "$P_G" --read 'cmd: git status --short' 2>&1 | jq -r .state)"
git -C "$P_G" config --unset filter.hx.clean
# an environment helper never reaches a probe
P_OUT="$(P_CWD="$P_G" GIT_EXTERNAL_DIFF="$P_TMP/h-ext.sh" ps_ monitor probe --repo "$P_G" --read 'cmd: git diff' 2>&1)"
check "a probe of git diff runs with GIT_EXTERNAL_DIFF in the environment" "ok" "$(jq -r .state <<<"$P_OUT")"
check "and git's own diff ran" "+two" "$(jq -r .evidence <<<"$P_OUT")"
# git status writes no index (no optional locks)
# a new time on a file with no change: git status would write the refreshed index
touch -t 200101010000 "$P_G/.gitattributes"
P_IDX="$(cksum <"$P_G/.git/index")"
check "a probe of git status runs" "ok" "$(P_CWD="$P_G" ps_ monitor probe --repo "$P_G" --read 'cmd: git status --short' 2>&1 | jq -r .state)"
check "and leaves the index as it was" "$P_IDX" "$(cksum <"$P_G/.git/index")"
check_rc "no git helper ran" 1 "$(ls "$P_TMP"/ran-* >/dev/null 2>&1 && echo 0 || echo 1)"

echo "== probe: no secret in probe metadata, no secret file through any reader =="
P_OUT="$(ps_ monitor probe --repo "$P_REPO" --read 'cmd: rm token=exampleSecretValue' 2>&1)"
check "the probe is refused" "refused" "$(jq -r .state <<<"$P_OUT")"
check_absent "the read is masked" "exampleSecretValue" "$(jq -r .read <<<"$P_OUT")"
check_absent "the generated name is masked" "exampleSecretValue" "$(jq -r .probe <<<"$P_OUT")"
check_absent "nothing of the line holds it" "exampleSecretValue" "$P_OUT"
check_absent "the guard's verdict is masked" "exampleSecretValue" "$(pg 'rm token=exampleSecretValue')"
check_absent "a NEEDS APPROVAL verdict is masked" "exampleSecretValue" "$(pg 'mytool --password=exampleSecretValue')"
check_absent "a named probe and its test are masked" "exampleSecretValue" "$(ps_ monitor probe --repo "$P_REPO" --name 'token=exampleSecretValue' --read 'cmd: uptime' --test 'contains password=exampleSecretValue' 2>&1)"
while IFS= read -r c; do
    [ -n "$c" ] || continue
    check "secret read refused: $c" "REFUSED" "$(pg "$c")"
done <<'EOF'
git show HEAD:.env
git cat-file -p HEAD:config/.env
git log -p -- .env
git diff HEAD -- secrets.yaml
git blame id_rsa
jq --rawfile x .env -n '$x'
grep --file=.env x app.log
kubectl get secrets,pods
kubectl get secret.v1 db
kubectl get pods,Secrets
EOF
printf 'TOKEN=exampleSecretValue\n' >"$P_REPO/.env"
ln -s .env "$P_REPO/notes.txt"
check "a link to a secret file is refused" "REFUSED" "$(pg 'cat notes.txt')"
check "a file read of a link to a secret file is refused" "refused" "$(ps_ monitor probe --repo "$P_REPO" --read "file: notes.txt" 2>&1 | jq -r .state)"
check_absent "and it is never read" "exampleSecretValue" "$(ps_ monitor probe --repo "$P_REPO" --read "file: notes.txt" 2>&1)"
rm -f "$P_REPO/notes.txt" "$P_REPO/.env"

echo "== probe: a failed read is an error, unless its exit code is the value =="
P_OUT="$(ps_ monitor probe --repo "$P_REPO" --read 'cmd: cat /nonexistent-monitor-review' --test 'contains No such file' 2>&1)"; P_RC=$?
check "a failed command with a test is an error" "error" "$(jq -r .state <<<"$P_OUT")"
check_rc "and exits 1" 1 "$P_RC"
check "a failed read inside a pipe is an error" "error" "$(ps_ monitor probe --repo "$P_REPO" --read 'cmd: cat /nonexistent-monitor-review | wc -l' --test '== 0' 2>&1 | jq -r .state)"
check "grep that cannot read its file is an error" "error" "$(ps_ monitor probe --repo "$P_REPO" --read 'cmd: grep -c x /nonexistent-monitor-review' --test '== 0' 2>&1 | jq -r .state)"
check "parse exit tests the exit code on purpose" "ok" "$(ps_ monitor probe --repo "$P_REPO" --read 'cmd: cat /nonexistent-monitor-review' --parse exit --test '!= 0' 2>&1 | jq -r .state)"
check "grep with no match is no failure" "ok" "$(ps_ monitor probe --repo "$P_REPO" --read 'cmd: grep -c NOPE app.log' --test '== 0' 2>&1 | jq -r .state)"
# BSD wc -l (macOS) pads its count with spaces ("       0"): the value is the text without them
printf '       3\n' >"$P_REPO/padded.txt"
check_eq "a raw value has no leading spaces (BSD wc -l pads its count)" "3 ok" "$(ps_ monitor probe --repo "$P_REPO" --read 'cmd: cat padded.txt' --test '== 3' 2>&1 | jq -r '"\(.value) \(.state)"')"
rm -f "$P_REPO/padded.txt"
check "grep with no match inside a pipe is no failure" "ok" "$(ps_ monitor probe --repo "$P_REPO" --read 'cmd: cat app.log | grep NOPE | wc -l' --test '== 0' 2>&1 | jq -r .state)"
# ping exits 1 when no reply comes (a total outage): a value the test reads, not a failed read;
# exit 2 (bad host, no permission) stays a failed read
cat >"$P_BIN/ping" <<'EOF'
#!/bin/sh
case "$*" in
    *badhost*) echo "ping: badhost: Name or service not known" >&2; exit 2 ;;
    *) printf '4 packets transmitted, 0 received, 100%% packet loss, time 3062ms\n'; exit 1 ;;
esac
EOF
chmod +x "$P_BIN/ping"
cp "$P_BIN/ping" "$P_BIN/ping.exe"
printf 'monitor_allow:\n  - "ping -c 4 1.1.1.1"\n  - "ping.exe -n 4 1.1.1.1"\n  - "ping -c 4 badhost"\n' >"$P_REPO/.herdr-graph/settings.yaml"
P_LOSS='regex:([0-9]+)% packet loss'
check_eq "ping exit 1 with 100% loss fails the test with value 100" "100 fail" "$(ps_ monitor probe --repo "$P_REPO" --read 'cmd: ping -c 4 1.1.1.1' --parse "$P_LOSS" --test '< 50' 2>&1 | jq -r '"\(.value) \(.state)"')"
check_eq "ping.exe exit 1 is a value too" "100 fail" "$(ps_ monitor probe --repo "$P_REPO" --read 'cmd: ping.exe -n 4 1.1.1.1' --parse "$P_LOSS" --test '< 50' 2>&1 | jq -r '"\(.value) \(.state)"')"
check "ping exit 2 stays a failed read" "error" "$(ps_ monitor probe --repo "$P_REPO" --read 'cmd: ping -c 4 badhost' --parse "$P_LOSS" --test '< 50' 2>&1 | jq -r .state)"
check "grep's exit 2 stays a failed read" "error" "$(ps_ monitor probe --repo "$P_REPO" --read 'cmd: grep -c x /nonexistent-monitor-review' --test '== 0' 2>&1 | jq -r .state)"
rm -f "$P_BIN/ping" "$P_BIN/ping.exe"
: >"$P_REPO/.herdr-graph/settings.yaml"

echo "== probe: the session monitor's own health target passes the guard, nothing else of bash =="
check "the health target is allowed" "ALLOWED" "$(pg "bash \"$PLUGIN/scripts/session-monitor.sh\" health --repo \"$P_REPO\"")"
check "the health target without --repo is allowed" "ALLOWED" "$(pg "bash \"$PLUGIN/scripts/session-monitor.sh\" health")"
check "another verb of session-monitor.sh is refused" "REFUSED" "$(pg "bash \"$PLUGIN/scripts/session-monitor.sh\" stop")"
check "more words after health are refused" "REFUSED" "$(pg "bash \"$PLUGIN/scripts/session-monitor.sh\" health --repo \"$P_REPO\" --session x")"
check "a session-monitor.sh of another folder is refused" "REFUSED" "$(pg "bash \"$P_TMP/session-monitor.sh\" health")"
check "bash with any other script is refused" "REFUSED" "$(pg "bash \"$PLUGIN/scripts/lane.sh\" list")"

echo "== probe: panel: reads the graph panel through every pane id change, and nothing else =="
# the fake herdr: the graph panel (its title, no agent, this plugin's folder), an agent pane and a
# shell pane that both copy the panel's title
P_PDIR="/x/plugins/herdr-graph-engineering"
p_panes() { # panel pane id ("" = no panel)
    jq -cn --arg p "$1" --arg d "$P_PDIR" '{agents: {}, pane_list: ((if $p != "" then [{pane_id: $p, tab_id: "w8:t1", cwd: $d, terminal_title_stripped: "herdr-graph-panel"}] else [] end)
        + [{pane_id: "w8:p1", tab_id: "w8:t1", agent: "claude", cwd: $d, terminal_title_stripped: "herdr-graph-panel"},
           {pane_id: "w8:p2", tab_id: "w8:t1", cwd: "/home/u", terminal_title_stripped: "herdr-graph-panel"}]),
        panes: {"w8:p6F": {lines: ["PANEL F"]}, "w8:p6K": {lines: ["PANEL K"]}, "w8:p1": {lines: ["AGENT SECRET"]}, "w8:p2": {lines: ["SHELL"]}}}' >"$P_TMP/state.json"
}
pp() { ps_ monitor probe --repo "$P_REPO" --read "${1:-panel:}" 2>&1; }
: >"$P_REPO/.herdr-graph/settings.yaml"
p_panes w8:p6F
check "panel: without approval needs it" "needs-approval" "$(pp | jq -r .state)"
check "the approval asked is panel:, not a pane id" 'allow --cmd \"panel:\"' "$(pp)"
check "panel: with another plugin id is refused" "refused" "$(pp 'panel: other.plugin' | jq -r .state)"
check_rc "another plugin id is never approved" 6 "$(ps_ monitor allow --repo "$P_REPO" --cmd 'panel: other.plugin' --words yes >/dev/null 2>&1; echo $?)"
check "the approval is stored as panel:" "ALLOWED RULE panel:" "$(ps_ monitor allow --repo "$P_REPO" --cmd 'panel: herdr-graph-engineering.graph' --words "yes, read the graph panel" 2>&1)"
check "one monitor_allow rule of kind panel" "panel:" "$(yq -r '.monitor_allow[]' "$P_REPO/.herdr-graph/settings.yaml")"
check "approved: the panel is read" "PANEL F" "$(pp | jq -r .evidence)"
p_panes w8:p6K
check "after a restart (a new pane id) the new panel is read, with no new rule" "PANEL K" "$(pp | jq -r .evidence)"
# a tall panel: 88 rows, and a bare herdr pane read gives only the last 79, as real herdr does
jq -c '.pane_list[0].viewport_rows = 88 | .panes["w8:p6K"] = {bare_lines: 79, lines: (["PANEL TOP ROW"] + [range(2; 89) | "row \(.)"])}' "$P_TMP/state.json" >"$P_TMP/s.json" && mv "$P_TMP/s.json" "$P_TMP/state.json"
: >"$P_TMP/calls.log"
check "a tall panel is read whole: its first row is there" "true" "$(ps_ monitor probe --repo "$P_REPO" --read panel: --parse "text:PANEL TOP ROW" 2>&1 | jq -r .value)"
check "the read asks for the pane's viewport_rows" "pane read w8:p6K --lines 88" "$(cat "$P_TMP/calls.log")"
# real herdr gives the viewport under scroll, beside the scrollback: a read of more lines than the
# viewport takes scrollback rows (old frame tops) into the screen file
jq -c '.pane_list[0] |= (del(.viewport_rows) + {scroll: {viewport_rows: 77, max_offset_from_bottom: 22, offset_from_bottom: 0}})' "$P_TMP/state.json" >"$P_TMP/s.json" && mv "$P_TMP/s.json" "$P_TMP/state.json"
: >"$P_TMP/calls.log"
pp >/dev/null
check "the read asks for scroll.viewport_rows, never the scrollback" "pane read w8:p6K --lines 77" "$(cat "$P_TMP/calls.log")"
jq -c 'del(.pane_list[0].viewport_rows, .pane_list[0].scroll)' "$P_TMP/state.json" >"$P_TMP/s.json" && mv "$P_TMP/s.json" "$P_TMP/state.json"
: >"$P_TMP/calls.log"
pp >/dev/null
check "no viewport_rows in pane list: the read asks for 200 lines" "pane read w8:p6K --lines 200" "$(cat "$P_TMP/calls.log")"
check_absent "never the agent pane with the panel's title" "AGENT SECRET" "$(pp)"
check_absent "never the shell pane with the panel's title" "SHELL" "$(pp)"
p_panes ""
check "no panel running: an error" "error" "$(pp | jq -r .state)"
check "the error says no graph panel runs" "no graph panel runs" "$(pp | jq -r .evidence)"
printf 'monitor_allow:\n  - "herdr pane read w8:p6F"\n' >"$P_REPO/.herdr-graph/settings.yaml"
check "no panel running is never an approval request" "error" "$(pp | jq -r .state)"
p_panes w8:p6K
check "migration: an older herdr pane read rule approves panel:" "PANEL K" "$(pp | jq -r .evidence)"
check "the older rule still allows only its exact command" "ALLOWED (approved)" "$(pg 'herdr pane read w8:p6F')"
check "herdr pane read of another pane still needs approval" "NEEDS APPROVAL" "$(pg 'herdr pane read w8:p1')"
check "herdr pane run is refused" "REFUSED" "$(pg 'herdr pane run w8:p1 ls')"
check "herdr agent prompt is refused" "REFUSED" "$(pg 'herdr agent prompt a hi')"
check "herdr pane close is refused" "REFUSED" "$(pg 'herdr pane close w8:p6K')"
check "herdr with another server is refused" "REFUSED" "$(pg 'herdr --session other pane read w8:p6F')"
check_rc "a refused herdr verb is never approved" 6 "$(ps_ monitor allow --repo "$P_REPO" --cmd 'herdr pane send-text w8:p1 x' --words yes >/dev/null 2>&1; echo $?)"
printf '{"agents": {}}' >"$P_TMP/state.json"
rm -rf "${P_TMP:?}"
unset GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
