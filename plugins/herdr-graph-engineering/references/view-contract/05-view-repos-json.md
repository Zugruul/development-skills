## view-repos.json

`view-repos.json` is one object: `view_version`, `orchestrators` (the live orchestrators, by name) and `repos` (each repository root with its `closed_keep`). It also names a repository that has no lane file. The engine writes it before `view.json`, so a reader that reads it when `view.json` changes gets the facts of the same tick or a newer one.

`gh` is the state of the GitHub facts cache of the folder's repository, with the times of its last read. It is only here: a GitHub read that changes no lane writes no lane entry. A front end takes the `gh` of a lane entry when there is one (an older engine), else this one.

