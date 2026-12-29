# plain-answer.jq -- an answer in plain words, for the index and the answered page.
# plain: the selection text the agent reads ("### UI selection ...") as an array of
# {kind, text}; a note on an element also has {option, path, quote, note}, so a page
# can find the element, and images (the paths) when it has some. The selection itself never
# changes: this is only a view of it.
# with_images($images): the selection text with a line "    - Image: <path>" under the note of
# each {note, path}; note is the number of the element note, from 1. The hub calls it once,
# before it writes the answer.

def opt_name: if (.name // "") != "" then .name else "Option " + .option end;

def path_kind: (split(" > ") | last // "" | split(".")[0]) as $t
  | if ($t | test("^(svg|path|use|circle|rect|g)$")) then "an icon"
    elif $t == "img" then "a picture"
    elif $t == "button" then "a button"
    elif $t == "a" then "a link"
    elif ($t | test("^(input|textarea|select)$")) then "a field"
    else "a part of the design" end;

def is_note: test("^\\s+- Option \\S+ \\[.*?\\] \".*\": ");
def is_under_note: test("^    - (State|Element|Image): ");
def note_count: [split("\n")[] | select(is_note)] | length;

def with_images($images):
  def put: . as $s | if .open then .out += [$images[] | select(.note == $s.n) | "    - Image: " + .path] | .open = false else . end;
  reduce split("\n")[] as $l ({out: [], n: 0, open: false};
    if .open and ($l | is_under_note) then . else put end
    | if ($l | is_note) then .n += 1 | .open = true else . end
    | .out += [$l])
  | put | .out | join("\n");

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
    elif ($l | is_note) then
      ($l | capture("^\\s+- Option (?<option>\\S+) \\[(?<path>.*?)\\] \"(?<quote>.*?)\": (?<note>.*)$")) as $c
      | . + [$c + {kind: "note", text: "Your note on \(if $c.quote == "" then ($c.path | path_kind) else "“" + $c.quote + "”" end): \($c.note)"}]
    # the lines under a note say in which state it was made, which one of equal parts it is, and
    # where its images are
    elif ($l | is_under_note) and .[-1].kind == "note" then
      if ($l | startswith("    - State: ")) then .[-1].state = ($l | ltrimstr("    - State: "))
      elif ($l | startswith("    - Element: test id ")) then .[-1].testid = ($l | ltrimstr("    - Element: test id "))
      elif ($l | startswith("    - Image: ")) then .[-1].images += [$l | ltrimstr("    - Image: ")]
      else . end
    elif ($l | test("^\\s+- Option \\S+ \\(.*\\): ")) then
      ($l | capture("^\\s+- Option (?<option>\\S+) \\((?<name>.*?)\\): (?<what>.*)$")) as $c
      | . + [{kind: "liked", text: "You like in \($c | opt_name): \($c.what)."}]
    elif ($l | test("^- Notes: ")) then . + [{kind: "text", text: "You wrote: \($l | ltrimstr("- Notes: "))"}]
    elif length > 0 and .[-1].kind == "text" then .[-1].text += " " + ($l | gsub("^\\s+"; ""))
    else . + [{kind: "other", text: ($l | sub("^\\s*- "; ""))}] end)
  | map(if .images then .text += " (\(.images | length) image\(if (.images | length) == 1 then "" else "s" end))" else . end)
  | if length == 0 then [{kind: "other", text: "You sent your answer without notes."}] else . end;
