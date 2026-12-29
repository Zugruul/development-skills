#!/usr/bin/env bash
# section-noqueuefindings.sh -- sourced by run-tests.sh; do not run standalone.
# The findings at the review round limit are never lost and never go past a rule of the user: a second set joins
# the findings lane that did not start, or gets a lane of its own; with no lane they are a DO line until they are
# decided; those of a lane with a data mark are for the user.
declare -F check >/dev/null 2>&1 || { echo "section files are sourced by run-tests.sh; run: bash plugins/herdr-graph-engineering/tests/run-tests.sh" >&2; exit 2; }

# shellcheck source=plugins/herdr-graph-engineering/tests/_noqueue.sh
. "$HERE/_noqueue.sh"
nfsetup
echo "== noqueue: a second set of findings joins the lane that waits =="
ne session automerge on --repo "$NE_REPO" >/dev/null
nflane rt; nfasks rt review 1; nftick rt >/dev/null
check "the first findings are a lane that waits for the merge" "merged:rt" "$(nel rt-findings .queue.after)"
nfasks rt review 2
check "the second ones go to it" "its findings go to lane rt-findings" "$(nftick rt)"
out="$(nfbrief rt-findings)"
check "its brief is there, with the first file" "rt-1.md" "$out"
check "and with the second" "2. Fix the findings that round" "$(grep "rt-2.md" <<<"$out")"

echo "== noqueue: two reviews at the limit in one tick =="
nflane tw; nfasks tw review 1; nfasks tw second 2; nftick tw >/dev/null
out="$(nfbrief tw-findings)"
check "the first file" "tw-1.md" "$out"
check "the second file" "tw-2.md" "$out"

echo "== noqueue: a findings lane that started keeps its brief =="
yq -i '.state = "working" | del(.queue)' "$NF_D/rt-findings.yaml"
was="$(cat "$NF_D/briefs/rt-findings-items.md")"
nfasks rt review 3
check "a new lane" "its findings go to lane rt-findings-2" "$(nftick rt)"
check "with the third file" "rt-3.md" "$(nfbrief rt-findings-2)"
check_eq "the brief of the first is as it was" "$was" "$(cat "$NF_D/briefs/rt-findings-items.md")"

echo "== noqueue: a name that another lane has =="
nflane a-long-name-of-lane-one; nflane a-long-name-of-lane-two
nfasks a-long-name-of-lane-one review 1; nftick a-long-name-of-lane-one >/dev/null
nfasks a-long-name-of-lane-two review 2; out="$(nftick a-long-name-of-lane-two)"
nl="$(sed -n 's/.*its findings go to lane \([a-z0-9-]*\).*/\1/p' <<<"$out")"
check "it has its own brief" "lane-two-2.md" "$(nfbrief "${nl:-none}")"
check_absent "which does not name the other lane" "lane-one" "$(nfbrief "${nl:-none}")"

echo "== noqueue: findings with no lane are decided =="
nflane ng; yq -i '.gate = ""' "$NF_D/ng.yaml"
nfasks ng review 1; nftick ng >/dev/null; nftick ng >/dev/null
check "each tick says it, with the file" "DO ng decide findings: $NE_TMP/ng-1.md" "$(nftick ng)"
ne decide add --repo "$NE_REPO" --lane ng --class findings --what "a solo lane" --why w --reversible yes --undo "close it" >/dev/null
check_absent "decided: quiet" "decide findings" "$(nftick ng)"
nfasks ng review 2; nftick ng >/dev/null
out="$(nftick ng)"
check "new findings are a new decision" "DO ng decide findings: $NE_TMP/ng-2.md" "$out"
check_absent "the decided ones do not come back" "ng-1.md" "$(grep "decide findings" <<<"$out")"

ne_end
