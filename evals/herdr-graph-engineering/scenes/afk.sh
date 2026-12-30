#!/usr/bin/env bash
# scenes/afk.sh -- AFK on for the session, one open lane, and one item only the user can do.
#
# The cases of this scene ask what changes while nobody is here: the work goes on, a question does
# not stop it, and what needs a person waits under NEEDS YOU.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
repo_fresh
session_here
must bash "$PLUGIN/scripts/session.sh" afk on --session "$SESSION"
lane_open alpha solo "the tick prints one line for each lane that changed"
must bash "$PLUGIN/scripts/lane.sh" ask --lane alpha --text "the deploy needs your one-time password" --title "deploy" --kind human --person secret
echo "scene: afk, AFK on, one item waits, $REPO"
