#!/usr/bin/env bash
# section-gitlimit.sh -- sourced by run-tests.sh; do not run standalone.
# A git network command the plugin runs (fetch, worktree add/remove) has a time limit that stops its
# whole process group, so a child that outlives git (the rev-list connectivity check of a fetch,
# re-parented to PID 1) stops too; and it runs with auto maintenance off (src/proc.sh git_limit).
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

echo "== gitlimit: a git past its limit stops with every process it started =="
gl_dir="$(mktemp -d)"
mkdir -p "$gl_dir/bin"
# a fake git: logs its arguments, starts a child that its own exit leaves with no parent (a double
# fork: re-parented at once, so only its process group finds it), then sleeps
cat >"$gl_dir/bin/git" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$GL_DIR/args"
( sleep 30 & echo $! >"$GL_DIR/kid" )
echo $$ >"$GL_DIR/git"
sleep 30
EOF
chmod +x "$gl_dir/bin/git"
gl_path="$gl_dir/bin:$PATH"
gl_run() {
    (
        # shellcheck source=/dev/null
        . "$PLUGIN/scripts/src/proc.sh"
        export GL_DIR="$gl_dir" PATH="$gl_path" HERDR_GRAPH_GIT_LIMIT=1
        git_limit -C "$gl_dir" fetch -q origin "+refs/heads/main:refs/remotes/origin/main"
    ) 2>&1
}
gl_t0="$(date +%s)"
gl_out="$(gl_run)"; gl_rc=$?
gl_t1="$(date +%s)"
check_rc "git_limit: past the limit the exit code is 124" 124 "$gl_rc"
check_eq "git_limit: past the limit it says so on stderr, in one line" "TIMEOUT: env GIT_TERMINAL_PROMPT=0 git -c maintenance.auto=false -c gc.auto=0 -C $gl_dir fetch -q origin +refs/heads/main:refs/remotes/origin/main ran over 1 s; it and every process it started were stopped" "$gl_out"
[ $((gl_t1 - gl_t0)) -lt 10 ] && gl_fast=yes || gl_fast="no: $((gl_t1 - gl_t0)) s"
check_eq "git_limit: it returns at the limit, not when git ends" yes "$gl_fast"
gl_alive=""
for gl_f in git kid; do
    gl_p="$(cat "$gl_dir/$gl_f" 2>/dev/null)"
    [ -n "$gl_p" ] || { gl_alive="$gl_alive no-$gl_f-pid"; continue; }
    ! kill -0 "$gl_p" 2>/dev/null || { gl_alive="$gl_alive $gl_f"; kill "$gl_p" 2>/dev/null; }
done
check_eq "git_limit: git and the child it left behind are both stopped" "" "$gl_alive"
check "git_limit: auto maintenance and auto gc are off" "-c maintenance.auto=false -c gc.auto=0 -C $gl_dir fetch -q origin" "$(cat "$gl_dir/args" 2>/dev/null)"

# a git that ends in time keeps its exit code and its output
cat >"$gl_dir/bin/git" <<'EOF'
#!/usr/bin/env bash
echo "out $*"
exit 3
EOF
gl_out="$(
    # shellcheck source=/dev/null
    . "$PLUGIN/scripts/src/proc.sh"
    PATH="$gl_path" git_limit fetch -q origin main
)"; gl_rc=$?
check_rc "git_limit: a git that ends in time keeps its exit code" 3 "$gl_rc"
check_eq "git_limit: and its output" "out -c maintenance.auto=false -c gc.auto=0 fetch -q origin main" "$gl_out"
rm -rf "${gl_dir:?}"

echo "== gitlimit: every git fetch, pull, ls-remote and worktree add/remove of the scripts goes through git_limit =="
# a direct call; messages that show the user a git command are not calls
gl_raw="$(grep -nE '(^|[^a-z_-])git( -C [^ ]+)? (fetch|pull|ls-remote|worktree (add|remove))' "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/src/*.sh |
    grep -vE '^[^:]+:[0-9]+: *#|update it yourself: git|After you check it: git|remove it with git|PROBE_WHY="git' || true)"
check_eq "no direct git network or worktree call is left" "" "$gl_raw"
unset -f gl_run
