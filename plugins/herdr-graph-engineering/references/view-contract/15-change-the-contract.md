## Change the contract

1. Add the field to `view.schema.json`, with its type and a description. Add it to `required` only when every entry has it.
2. Write it in the engine.
3. Read it in the front end. If the front end changes its name or type, add a line to "The panel's types".
4. Run `bash tests/run-tests.sh panel panel-ink`.

A change that is not additive (rule 7) raises `view_version` in the engine, in the schema and in every front end, in one pull request.
