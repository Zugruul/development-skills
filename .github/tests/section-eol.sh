#!/usr/bin/env bash
# section-eol.sh -- sourced by run-tests.sh; do not run standalone.
# Line ends: every text file is stored and checked out with LF, also in a clone made with
# core.autocrlf=true (the Git for Windows default), where a CRLF script fails in bash
# ($'\r': command not found). .gitattributes holds the rule; no tracked text file has CRLF.
echo "== eol =="
check "the .gitattributes rule: text files with LF" "* text=auto eol=lf" "$(cat "$REPO/.gitattributes" 2>/dev/null)"
check "a script's eol attribute is lf" "eol: lf" "$(git -C "$REPO" check-attr eol -- plugins/herdr-graph-engineering/scripts/engine.sh 2>&1)"
check_absent "no tracked text file is stored with CRLF" "i/crlf" "$(git -C "$REPO" ls-files --eol 2>/dev/null)"
E_TMP="$(mktemp -d)"
E_OUT="not cloned"
if git clone -q --shared --no-checkout "$REPO" "$E_TMP/c" 2>/dev/null; then
    # the committed rule first (none before it is committed), then a script, as Git for Windows does
    git -C "$E_TMP/c" checkout -q HEAD -- .gitattributes 2>/dev/null
    if git -C "$E_TMP/c" -c core.autocrlf=true checkout -q HEAD -- plugins/herdr-graph-engineering/scripts/engine.sh 2>/dev/null; then
        case "$(head -5 "$E_TMP/c/plugins/herdr-graph-engineering/scripts/engine.sh")" in *$'\r'*) E_OUT="has CR" ;; *) E_OUT="no CR" ;; esac
    fi
fi
check "a clone with core.autocrlf=true checks the scripts out with LF" "no CR" "$E_OUT"
rm -rf "${E_TMP:?}"
