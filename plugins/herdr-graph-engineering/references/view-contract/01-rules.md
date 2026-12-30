## Rules

1. The engine writes the data files. It never calls, waits for or checks a front end.
2. A front end reads the data files. It never writes a lane file, a session file, a view file or a stream file.
3. A missing, old or stopped front end changes no engine result.
4. The engine writes each file to a temporary file and renames it. A reader never sees half a file. When the text of `view.json`, `view-panel.json` or `view-repos.json` did not change, a tick moves only the modification time of the file.
5. A file can hold more fields than the schema names. A reader ignores a field that it does not know.
6. A new field is optional. It comes in with no change of `view_version`.
7. A change of the meaning or the type of a field, or a removed field, raises `view_version`.
8. A reader that finds a `view_version` above the one it knows keeps its last good data and tells the user to update the plugin.

