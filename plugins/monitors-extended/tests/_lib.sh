#!/usr/bin/env bash
# _lib.sh -- shared helpers for run-tests.sh's section-*.sh files.
# Sourced once by run-tests.sh, after it sets HERE/PLUGIN/fails and before
# any section-*.sh is sourced. Not runnable standalone.

check() { # name  expected-substring  actual-output
    if grep -qF -- "$2" <<<"$3"; then
        echo "ok   $1"
    else
        echo "FAIL $1 — expected to contain: $2"
        echo "     got: $(head -3 <<<"$3")"
        fails=$((fails + 1))
    fi
}

check_rc() { # name  expected-exit-code  actual-exit-code
    if [[ "$2" -eq "$3" ]]; then
        echo "ok   $1"
    else
        echo "FAIL $1 — expected exit $2, got $3"
        fails=$((fails + 1))
    fi
}

check_eq() { # name  expected-exact-output  actual-output
    if [[ "$2" == "$3" ]]; then
        echo "ok   $1"
    else
        echo "FAIL $1 — expected exactly:"
        printf '%s\n' "$2" | sed 's/^/     want|/'
        printf '%s\n' "$3" | sed 's/^/     got |/'
        fails=$((fails + 1))
    fi
}

check_absent() { # name  forbidden-substring  actual-output
    if grep -qF -- "$2" <<<"$3"; then
        echo "FAIL $1 — must NOT contain: $2"
        fails=$((fails + 1))
    else
        echo "ok   $1"
    fi
}

# git_repo <dir> -- a throwaway git repository with one commit.
git_repo() {
    mkdir -p "$1"
    (cd "$1" && git init -q && git config user.email t@t.com && git config user.name t \
        && git commit -q --allow-empty -m init)
}

# canon <dir> -- physical path (macOS /tmp is /private/tmp).
canon() { (cd -P "$1" && pwd -P); }
