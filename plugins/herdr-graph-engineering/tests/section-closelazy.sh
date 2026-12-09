#!/usr/bin/env bash
# section-closelazy.sh -- sourced by run-tests.sh; do not run standalone.
# engine.sh close in a partial clone (--filter=blob:none): worktree_kept never lazily fetches a
# missing object from the promisor remote (a branch ref whose commit is not on disk), its fetch has
# a time limit, and a count it cannot make is a kept reason, never "0 unpushed".
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

Z_TMP="$(mktemp -d)"
Z_GIT() { git -c user.name=t -c user.email=t@t -c protocol.file.allow=always "$@"; }
# the promisor: a bare repository that serves filters and any object; its upload-pack is slow, so a
# lazy fetch (or a fetch) shows as time
git init -q --bare -b main "$Z_TMP/origin.git"
git -C "$Z_TMP/origin.git" config uploadpack.allowFilter true
git -C "$Z_TMP/origin.git" config uploadpack.allowAnySHA1InWant true
Z_GIT clone -q "$Z_TMP/origin.git" "$Z_TMP/seed" 2>/dev/null
Z_GIT -C "$Z_TMP/seed" commit -q --allow-empty -m init
Z_GIT -C "$Z_TMP/seed" push -q origin HEAD:main
Z_GIT clone -q --filter=blob:none "file://$Z_TMP/origin.git" "$Z_TMP/clone"
# a commit only the promisor has, and a local branch ref pointing at it (written as a file: git would
# fetch it)
Z_GIT -C "$Z_TMP/seed" commit -q --allow-empty -m other
Z_GIT -C "$Z_TMP/seed" push -q origin HEAD:refs/heads/other
Z_MISSING="$(git -C "$Z_TMP/seed" rev-parse HEAD)"
printf '%s\n' "$Z_MISSING" >"$Z_TMP/clone/.git/refs/heads/other"
printf '#!/bin/sh\nsleep 15\nexec git-upload-pack "$@"\n' >"$Z_TMP/slow-upload-pack"
chmod +x "$Z_TMP/slow-upload-pack"
git -C "$Z_TMP/clone" config remote.origin.uploadpack "$Z_TMP/slow-upload-pack"
# the lane's checkout: a review lane, no branch of its own
git -C "$Z_TMP/clone" worktree add -q --detach "$Z_TMP/wt" 2>/dev/null
zk() { # lane-json: worktree_kept on the clone, then the seconds it took
    (
        export GIT_CONFIG_NOSYSTEM=1
        # shellcheck disable=SC2034  # HERE is used by the sourced files
        HERE="$PLUGIN/scripts"
        # shellcheck source=/dev/null
        . "$PLUGIN/scripts/src/common.sh"
        # shellcheck source=/dev/null
        . "$PLUGIN/scripts/src/lost.sh"
        # shellcheck source=/dev/null
        . "$PLUGIN/scripts/src/proc.sh"
        eval "$(awk '/^worktree_kept\(\) \{/,/^}/' "$PLUGIN/scripts/engine.sh")"
        s=$SECONDS
        worktree_kept "$Z_TMP/clone" "$1" "$Z_TMP/wt"
        echo "took $((SECONDS - s))"
    ) 2>&1
}
zfast() { [ "$(sed -n 's/^took //p' <<<"$1")" -lt 8 ] && echo fast || echo "slow: $1"; }

echo "== close in a partial clone: no lazy fetch of a missing branch commit =="
check "the branch commit is not on disk" "absent" "$(GIT_NO_LAZY_FETCH=1 git -C "$Z_TMP/clone" cat-file -e "$Z_MISSING" 2>/dev/null && echo present || echo absent)"
out="$(zk '{"branch": ""}')"
check "worktree_kept returns at once" "fast" "$(zfast "$out")"
check_absent "nothing unpushed: the checkout is kept for nothing" "not pushed" "$out"
check_absent "and no count error" "cannot count" "$out"
check "nothing was fetched" "absent" "$(GIT_NO_LAZY_FETCH=1 git -C "$Z_TMP/clone" cat-file -e "$Z_MISSING" 2>/dev/null && echo present || echo absent)"

echo "== close in a partial clone: a real unpushed commit is still reported =="
Z_GIT -C "$Z_TMP/wt" commit -q --allow-empty -m "local only"
out="$(zk '{"branch": ""}')"
check "the unpushed commit keeps the checkout" "1 commit(s) not pushed" "$out"
check "fast too" "fast" "$(zfast "$out")"

echo "== close in a partial clone: the branch fetch has a time limit =="
out="$(HERDR_GRAPH_CLOSE_FETCH_LIMIT=2 zk '{"branch": "feat/none"}')"
check "a slow fetch is stopped" "fast" "$(zfast "$out")"
check "the unpushed commit is still reported" "1 commit(s) not pushed" "$out"

echo "== close: a count git cannot make keeps the checkout, never 0 =="
git -C "$Z_TMP/wt" checkout -q --detach "$(git -C "$Z_TMP/wt" rev-parse HEAD)"
rm -f "$Z_TMP/clone/.git/objects/$(git -C "$Z_TMP/wt" rev-parse HEAD | cut -c1-2)/$(git -C "$Z_TMP/wt" rev-parse HEAD | cut -c3-)"
out="$(zk '{"branch": ""}')"
check "the checkout is kept with the reason (status or count failed)" "cannot " "$out"
check "fast" "fast" "$(zfast "$out")"

rm -rf "${Z_TMP:?}"
