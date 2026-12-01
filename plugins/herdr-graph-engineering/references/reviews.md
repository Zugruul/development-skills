# Reviews and custom graphs

<!-- Read by the orchestrator when the orchestrate skill (or a DO line) points here. Paths are relative to this file's skill: the scripts are in ../scripts/ seen from here, written ../../scripts/ as in the skills. -->

## Reviews (`review` and stack lanes)

The output keeps one shape: per pull request, the replies, then **one `COMMENT` review** holding every new inline finding, whose **body is the summary**. Never approve, request changes, merge, push or mark ready.

1. **Drafts.** Every `pr-reviewer` node writes a draft in the brief's format. A draft that looks wrong goes back to its agent as a question; you do not add findings of your own.
2. **Merge** (before the `approve` node), one posting file per pull request in your scratch directory: a finding goes on the pull request that should change; **a finding two reviewers found is posted once** (keep the stronger proof and the better fix prompt); unconfirmed items are not posted, they go to the summary's "Worth a look"; a finding against a merged pull request becomes a proposed follow-up in the lane report.
3. **Approve.** While AFK and auto-merge are on for the lane, do not post and do not ask: follow the `settings` skill's `afk` section, "Human nodes while AFK and auto-merge are on" (steps 4 to 6 are skipped, and step 8 forwards without asking). Otherwise the `approve` node asks the user, with the counts by severity and the titles. If the pull request's head moved since the review, say so and ask whether to re-check first.
4. **Post.** Each `post` node's `poster` re-checks every item against the code, posts the replies, then one `COMMENT` review at the reviewed head commit with the placeholder body `Review summary to follow.`, and reports every URL. With no new findings it posts only the replies.
5. **Verify** through the API, read-only (one `gh api graphql` query, below): exactly the posting file's replies and one `COMMENT` review, no approval and no change request; the pull request's state and draft flag unchanged; the checkout clean.

   The verify query: one call reads the state, the draft flag, the reviews and every review comment, in place of three reads (the reviews, the comments, `gh pr view`):

   ```bash
   gh api graphql -F o=<owner> -F r=<repo> -F n=<number> -f query='query($o: String!, $r: String!, $n: Int!) {
     repository(owner: $o, name: $r) { pullRequest(number: $n) { state isDraft
       reviews(last: 100) { totalCount nodes { databaseId state author { login } commit { oid }
         comments(first: 100) { totalCount nodes { databaseId url path line body replyTo { databaseId } } } } } } } }'
   ```

   A `totalCount` above 100 means the page is cut: say so and read the rest page by page; never verify from a cut page.
6. **Summary.** Write it in the format of `../../references/review-summary.md` exactly (commit checked, who covered what, how verified, whether tests ran; the count line; the numbered table linking each inline comment; "Worth a look", "Checked and found correct", one "Prompt for AI Agents" block). Put it into the review's body: `jq -n --rawfile body <summary> '{body: $body}' > <body.json>` then `gh api -X PUT repos/<owner>/<repo>/pulls/<n>/reviews/<review id> --input <body.json>`. With no new findings, post one `COMMENT` review whose body is the summary instead. Then check the review's body equals the summary file and its state is still `COMMENTED`.
7. Report the verified links, the poster's deviations, the leads that were not real, and the proposed follow-ups.
8. **Close, and forward.** A review lane does not wait for the reviewed pull request to merge: it is ready to close as soon as every `post` node is done (or the user said no at `approve`, so nothing is posted) or its findings were forwarded. Record the posts, or the `approve` no; the engine then moves the lane to DONE (its `posted-review` check, the definition of done). While its findings were neither forwarded nor declined, `engine.sh tick` prints `FORWARD <lane> <pr url> <owner repo> <owner lane> <agent|-> <node|->` (from `review-owner.sh --pr <url>`: the open lane whose branch is the pull request's head branch, in any repository with lanes, and its implementer when live), ask the user first, once per line: "Send the N findings of review <lane> to <owner lane>/<agent>?" (N from the summary's count line).
   - **Yes**: send that agent, as a follow-up, the summary's "Prompt for AI Agents" block exactly as the summary holds it (with the link to the posted review, if any), and tell it to reply in each finding's inline thread, after its fix is pushed, in the format of `../../references/review-brief.md` "Reply to a finding": `Fixed in <short sha link>. Agreed: <why it holds>. <what changed, where>. <tests: updated first and failed; now N/N pass>.`, or `Declined: <reason with evidence>.` Then reopen the owner's node in the owner's repository: `lane.sh node --lane <owner lane> --node <node> --status running --agent <agent> --goal "<goal>" --why finding --from <summary path or URL> --output <new output_path> --note "findings of review <lane> forwarded" --repo <owner repo>` (a DONE owner lane takes no new work: say so, and offer a new lane for the findings instead), and record it on the review lane: `lane.sh set --lane <lane> --key forwarded --value <owner lane>/<agent>`. Follow the owner's agent as any running node (section 4).
   - **No**: `lane.sh set --lane <lane> --key forwarded --value declined`.
   - Agent `-` (the owner's implementer is not running): say so, and ask whether to start one on that node with the block as its brief, or not to forward.
   A lane with `forwarded` set is never offered again; a forwarded lane is ready to close even before it posted. Then ask the close question as for any `CLEANUP` lane.

## Custom graphs (`plan` lanes)

When the planner's lane is done, validate its file: `check-pattern.sh <file> --repo <repo>`. Fix nothing yourself: send problems back to the planner. Show the user the graph (each node with its role or command, its needs, its retry) and the gate commands; only after they approve, start the real lane with `lane.sh new --pattern-file <file>`.
