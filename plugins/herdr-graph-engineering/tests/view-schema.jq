# view-schema.jq -- checks JSON values against one definition of references/view.schema.json.
# Plain jq, no other tool. It knows the subset of JSON Schema that the view schema uses:
# true, false, $ref ("#/$defs/NAME"), anyOf, type (a name or a list; "integer" is a whole
# number), const, enum, properties, required, additionalProperties (true, false or a schema)
# and items. Any other keyword is ignored.
#
#   jq -r --slurpfile s references/view.schema.json --arg def view -f tests/view-schema.jq FILE
#
# Each input value of FILE (a JSONL file gives one per line) is checked against $defs[$def].
# The output is one line per problem, "<path>: <what>"; no output means every value is valid.

def vs_types: if type == "number" and . == floor then ["number", "integer"] else [type] end;

# vs_type_ok($t): the input has the type $t, a name or a list of names
def vs_type_ok($t): ([$t] | flatten) as $ts | any(vs_types[]; IN($ts[]));

def vs_resolve($root):
  if type == "object" and has("$ref") then
    (.["$ref"] | ltrimstr("#/$defs/")) as $n
    | ($root["$defs"][$n] // error("view-schema: unknown $ref \(.["$ref"])"))
  else . end;

def vs_errors($root; $schema; $path):
  . as $v
  | ($schema | vs_resolve($root)) as $sc
  | if $sc == true then empty
    elif $sc == false then "\($path): no value is allowed here"
    elif ($sc | has("anyOf")) then
      [$sc.anyOf[] as $alt | [$v | vs_errors($root; $alt; $path)]] as $res
      | if any($res[]; length == 0) then empty
        else "\($path): matches no choice (\([$res[] | .[0]] | join(" | ")))" end
    elif ($sc | has("type")) and ($v | vs_type_ok($sc.type) | not) then
      "\($path): \($v | type) is not \([$sc.type] | flatten | join(" or "))"
    else
      (if ($sc | has("const")) and $v != $sc.const then "\($path): \($v | tojson) is not \($sc.const | tojson)" else empty end),
      (if ($sc | has("enum")) and ([$sc.enum[] | select(. == $v)] | length) == 0 then
         "\($path): \($v | tojson) is not one of \($sc.enum | map(tojson) | join(", "))" else empty end),
      (if ($v | type) == "object" then
         (($sc.required // [])[] | select(. as $k | $v | has($k) | not) | "\($path): missing field \(.)"),
         ($v | to_entries[] | .key as $k | .value as $x
           | if (($sc.properties // {}) | has($k)) then $x | vs_errors($root; $sc.properties[$k]; "\($path).\($k)")
             elif ($sc | has("additionalProperties")) then
               (if $sc.additionalProperties == false then "\($path): unknown field \($k)"
                else $x | vs_errors($root; $sc.additionalProperties; "\($path).\($k)") end)
             else empty end)
       else empty end),
      (if ($v | type) == "array" and ($sc | has("items")) then
         $v | to_entries[] | .key as $i | .value | vs_errors($root; $sc.items; "\($path)[\($i)]")
       else empty end)
    end;

$s[0] as $root
| ($root["$defs"][$def] // error("view-schema: no definition \($def)")) as $d
| vs_errors($root; $d; $def)
