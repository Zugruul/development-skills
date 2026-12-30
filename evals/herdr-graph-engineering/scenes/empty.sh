#!/usr/bin/env bash
# scenes/empty.sh -- a fresh computer: a repository, no session of this chat, no lane.
#
# The cases of the empty scene ask what the plugin does when nothing is set up yet: it says so,
# and makes no lane, no session file and no question of its own.
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"
repo_fresh
echo "scene: empty, a repository at $REPO, no session"
