#!/usr/bin/env bash
# section-planview.sh -- sourced by run-tests.sh; do not run standalone.
# R-APPROVE (plan G.8; tests 32-37) and the required items 1 and 2: plan-view.sh renders the plan's
# Markdown (with mermaid blocks) to HTML and never edits it; each plan revision is its own file and
# the newest is used; the approval question quotes "changed since the version you saw"; a view
# answer re-asks and records nothing; "S4 b" is a decision, other free text is a change request;
# the question is TL;DR first: SUMMARY, RISKS, RISK HINT, CHANGED, PREVIEW Approve and OPTION lines;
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

echo "== plan view: the question (35, 37), TL;DR first =="
q="$(pv plan-view question --lane lp --dir "$D")"
check "the summary first" "SUMMARY Split the panel into two panes, with a shared header." "$q"
check "a plan without a TL;DR section: the summary is a fallback" "SUMMARY FALLBACK" "$q"
check_absent "never the heading as the summary" "SUMMARY # Plan" "$q"
check "changed since the version you saw, quoted from the plan" "CHANGED the header is shared; C added after B" "$q"
check "the decisions go in the Approve preview" "PREVIEW Approve: S4 Store: a (recommended)" "$q"
check "no risk section: the orchestrator must read the plan for risks" "RISKS NOT LISTED" "$q"
check "four options, Approve first" "Approve | See visual plan (HTML) | See Markdown plan | Request changes" "$q"
check "each option has one sentence" "OPTION Approve: the implementer starts with the recommended decisions." "$q"
check "a view option asks again" "OPTION See Markdown plan: opens it, then asks again." "$q"
check "an approve node with no retry edge: no Request changes" "Approve | See visual plan (HTML) | See Markdown plan" "$(pv plan-view question --lane lp --dir "$D" --no-retry | grep -v 'Request changes' | grep 'Approve |')"
plain="$(pv plan-view question --lane lp --dir "$D" --plain)"
check "without a question tool: lettered A-D" "D. Request changes" "$plain"
check "with both absolute paths" "$D/lp-plan-r2.html" "$plain"
check "the Markdown path too" "$D/lp-plan-r2.md" "$plain"
check "the detail is the Markdown plan" "Detail: $D/lp-plan-r2.md" "$plain"
check "the plain question has the same summary" "SUMMARY Split the panel" "$plain"

echo "== plan view: the plan-file contract (TL;DR, Risks) and its fallbacks =="
cat >"$D/tl-plan-r1.md" <<'MD'
# Plan: rate limit
## TL;DR
- Add a token bucket to the API gateway.
- One new setting, off by default.
## Decisions
- S1 Limit: a (recommended) 100/min | b 1000/min
## Risks
- force-pushes main
MD
q="$(pv plan-view question --lane tl --dir "$D")"
check "the TL;DR section is the summary" "SUMMARY Add a token bucket to the API gateway." "$q"
check "up to 3 lines of it" "SUMMARY One new setting, off by default." "$q"
check_absent "a TL;DR is no fallback" "SUMMARY FALLBACK" "$q"
check "the risk section, line by line" "RISKS force-pushes main" "$q"
check_absent "a listed risk is not NOT LISTED" "RISKS NOT LISTED" "$q"
cat >"$D/fp-plan-r1.md" <<'MD'
# Plan
Tidy the lane history.
## Steps
1. Squash the fixups.
2. Rebase, then force-push the lane branch.
MD
q="$(pv plan-view question --lane fp --dir "$D")"
check "a force push outside a risk section: still NOT LISTED" "RISKS NOT LISTED" "$q"
check "and a risk hint names the line" "RISK HINT 2. Rebase, then force-push the lane branch." "$q"
cat >"$D/dr-plan-r1.md" <<'MD'
## TL;DR
Move the reports to the new table.
## Steps
- drop the old table
## Risks
- none
MD
q="$(pv plan-view question --lane dr --dir "$D")"
check "a risk section that says none" "RISKS none" "$q"
check "a risky step it leaves out is a hint" "RISK HINT - drop the old table" "$q"
check "no decisions: the preview says so" "PREVIEW Approve: (no open decisions)" "$q"
cat >"$D/hd-plan-r1.md" <<'MD'
# Plan
## Decisions
```text
nothing
```
MD
check "only headings and fences: the summary is missing" "SUMMARY MISSING" "$(pv plan-view question --lane hd --dir "$D")"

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
