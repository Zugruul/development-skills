#!/usr/bin/env bash
# section-planview.sh -- sourced by run-tests.sh; do not run standalone.
# R-APPROVE (plan G.8; tests 32-37) and the required items 1 and 2: plan-view.sh renders the plan's
# Markdown (with mermaid blocks) to HTML and never edits it; each plan revision is its own file and
# the newest is used; the approval question quotes "changed since the version you saw"; a view
# answer re-asks and records nothing; "S4 b" is a decision, other free text is a change request;
# without a question tool the options are lettered A-D with both paths; the planning advice
# question is withdrawn when the plan is approved.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

V_TMP="$(mktemp -d)"
V_REPO="$V_TMP/repo"
git init -q -b main "$V_REPO" && git -C "$V_REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
pv() { (cd "$V_REPO" && env -u HERDR_ENV -u HERDR_PANE_ID XDG_CONFIG_HOME="$V_TMP/config" PATH="$FIX/stub-herdr:$PATH" HERDR_STUB_DIR="$V_TMP" GRAPH_GH=/nonexistent NO_COLOR=1 bash "$PLUGIN/scripts/$1.sh" "${@:2}"); }
printf '{}' >"$V_TMP/state.json"
D="$V_TMP/reports"; mkdir -p "$D"
cat >"$D/lp-plan-r1.md" <<'MD'
# Plan
Split the panel into two panes.
Keep the old keys.
Measure the render time.

```mermaid
graph TD; A-->B
```

## Decisions
- S4 Store: a (recommended) file | b database
MD
cat >"$D/lp-plan-r2.md" <<'MD'
# Plan
Split the panel into two panes, with a shared header.
Keep the old keys.

```mermaid
graph TD; A-->B; B-->C
```

## Decisions
- S4 Store: a (recommended) file | b database

## Changes since revision 1
- the header is shared
- C added after B
MD

echo "== plan view: test_plan_view_render (32) and revisions kept (required item 2) =="
sum="$(cksum <"$D/lp-plan-r2.md")"
out="$(pv plan-view render --lane lp --dir "$D")"
check "it takes the newest revision" "lp-plan-r2.html" "$out"
check "the HTML holds the diagram" "B-->C" "$(cat "$D/lp-plan-r2.html")"
check "as a mermaid block" 'class="mermaid"' "$(cat "$D/lp-plan-r2.html")"
check "with the pinned Mermaid script" "mermaid@10.9.1" "$(cat "$D/lp-plan-r2.html")"
check "the source is byte for byte unchanged" "$sum" "$(cksum <"$D/lp-plan-r2.md")"
check "the earlier revision is kept" "1" "$([ -f "$D/lp-plan-r1.md" ] && echo 1)"
check "newest names the newest file" "$D/lp-plan-r2.md" "$(pv plan-view newest --lane lp --dir "$D")"

echo "== plan view: the question (35, 37) =="
q="$(pv plan-view question --lane lp --dir "$D")"
check "the summary first" "Split the panel into two panes, with a shared header." "$q"
check "changed since the version you saw, quoted from the plan" "changed since the version you saw: the header is shared; C added after B" "$q"
check "the decisions with their recommended option" "S4 Store: a (recommended)" "$q"
check "four options, Approve first" "Approve | See visual plan (HTML) | See Markdown plan | Request changes" "$q"
check "an approve node with no retry edge: no Request changes" "Approve | See visual plan (HTML) | See Markdown plan" "$(pv plan-view question --lane lp --dir "$D" --no-retry | grep -v 'Request changes' | grep 'Approve |')"
plain="$(pv plan-view question --lane lp --dir "$D" --plain)"
check "without a question tool: lettered A-D" "D. Request changes" "$plain"
check "with both absolute paths" "$D/lp-plan-r2.html" "$plain"
check "the Markdown path too" "$D/lp-plan-r2.md" "$plain"

echo "== plan view: a view answer re-asks and records nothing (34) =="
out="$(pv plan-view open md --lane lp --dir "$D")"
check "without Herdr both absolute paths are printed" "$D/lp-plan-r2.md" "$out"
check "the HTML path too" "$D/lp-plan-r2.html" "$out"
check "and it says to ask the same question again" "ASK AGAIN" "$out"

echo "== plan view: free text (36) =="
check "\"S4 b\" is a decision, the others stay recommended" "DECISIONS S4=b" "$(pv plan-view answer --lane lp --dir "$D" --text "S4 b")"
check "other free text is a change request" "REQUEST CHANGES" "$(pv plan-view answer --lane lp --dir "$D" --text "make the header smaller")"
check "with no retry edge it is the user's answer" "ANSWER" "$(pv plan-view answer --lane lp --dir "$D" --text "make the header smaller" --no-retry)"

echo "== plan view: the planning advice is withdrawn when the plan is approved (required item 1) =="
pv lane new --repo "$V_REPO" --lane ap --pattern preview --idea x --gate true >/dev/null
for n in plan review; do pv lane node --repo "$V_REPO" --lane ap --node "$n" --status "done" --result pass >/dev/null 2>&1; done
pv lane ask --repo "$V_REPO" --lane ap --kind advice --text "retried 2 times in 2 h (planning): review asks for changes" >/dev/null
pv lane node --repo "$V_REPO" --lane ap --node approve --status "done" --result pass >/dev/null 2>&1
pv engine tick --repo "$V_REPO" --no-gh >/dev/null 2>&1
check "approved: the planning advice question is withdrawn" "0" "$(yq -r '[.questions[] | select(.kind == "advice" and .answer == null)] | length' "$V_REPO/.git/herdr-graph/ap.yaml")"

rm -rf "$V_TMP"
unset -f pv
