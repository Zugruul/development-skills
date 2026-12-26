# plain-answer.jq -- an answer in plain words, for the index and the answered page.
# plain: the selection text the agent reads ("### UI selection ...") as an array of
# {kind, text}; a note on an element also has {option, path, quote, note}, so a page
# can find the element. The selection itself never changes: this is only a view of it.

def opt_name: if (.name // "") != "" then .name else "Option " + .option end;

def path_kind: (split(" > ") | last // "" | split(".")[0]) as $t
  | if ($t | test("^(svg|path|use|circle|rect|g)$")) then "an icon"
    elif $t == "img" then "a picture"
    elif $t == "button" then "a button"
    elif $t == "a" then "a link"
    elif ($t | test("^(input|textarea|select)$")) then "a field"
    else "a part of the design" end;

def plain:
  reduce ((. // "" | tostring) | split("\n")[]) as $l ([];
    if ($l | test("^\\s*$|^### |^- (Liked aspects|Element notes)[^:]*:\\s*$|^- Favorite: \\(none picked\\)")) then .
    elif ($l | test("^(- )?Use: ")) then
      (($l | capture("^(- )?Use: Option (?<option>\\S+)( — (?<name>.*?))?( \\(as-is, final\\))?$")) // {option: "", name: ($l | ltrimstr("- ") | ltrimstr("Use: "))}) as $c
      | . + [{kind: "approve", text: "You approved \($c | opt_name)."}]
    elif ($l | test("^- Applies to: ")) then . + [{kind: "views", text: "This is for \($l | ltrimstr("- Applies to: "))."}]
    elif ($l | test("^- Favorite: ")) then
      (($l | capture("^- Favorite: Option (?<option>\\S+)( — (?<name>.*))?$")) // {option: "", name: ($l | ltrimstr("- Favorite: "))}) as $c
      | . + [{kind: "favorite", text: "Closest to what you want: \($c | opt_name)."}]
    elif ($l | test("^\\s+- Option \\S+ \\[.*?\\] \".*\": ")) then
      ($l | capture("^\\s+- Option (?<option>\\S+) \\[(?<path>.*?)\\] \"(?<quote>.*?)\": (?<note>.*)$")) as $c
      | . + [$c + {kind: "note", text: "Your note on \(if $c.quote == "" then ($c.path | path_kind) else "“" + $c.quote + "”" end): \($c.note)"}]
    # the lines under a note say in which state it was made, and which one of equal parts it is
    elif ($l | test("^    - (State|Element): ")) and .[-1].kind == "note" then
      if ($l | startswith("    - State: ")) then .[-1].state = ($l | ltrimstr("    - State: "))
      elif ($l | startswith("    - Element: test id ")) then .[-1].testid = ($l | ltrimstr("    - Element: test id "))
      else . end
    elif ($l | test("^\\s+- Option \\S+ \\(.*\\): ")) then
      ($l | capture("^\\s+- Option (?<option>\\S+) \\((?<name>.*?)\\): (?<what>.*)$")) as $c
      | . + [{kind: "liked", text: "You like in \($c | opt_name): \($c.what)."}]
    elif ($l | test("^- Notes: ")) then . + [{kind: "text", text: "You wrote: \($l | ltrimstr("- Notes: "))"}]
    elif length > 0 and .[-1].kind == "text" then .[-1].text += " " + ($l | gsub("^\\s+"; ""))
    else . + [{kind: "other", text: ($l | sub("^\\s*- "; ""))}] end)
  | if length == 0 then [{kind: "other", text: "You sent your answer without notes."}] else . end;
