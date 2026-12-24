#!/bin/sh
# SPDX-License-Identifier: MIT
# Run from proto with a development or release build.
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ln -s "$(realpath "${1:-build/dsh}")" "$tmp/jq"
jq=$tmp/jq

reject() {
    if "$jq" -n "$1" 2>"$tmp/error"; then exit 1; fi
    grep -Fq "$2" "$tmp/error" || { cat "$tmp/error"; exit 1; }
}
reject '"bad\q"' 'Invalid escape at line 1, column 4'
reject 'break $outer' '^^^^^^^^^^^^'
reject '% 4' "unexpected '%', expecting end of file"
reject ' }' 'unexpected INVALID_CHARACTER'
printf "%s\n" "['oops']" | "$jq" -R 'try fromjson catch .' | grep -q 'Invalid string literal'

reject 'module .; .' 'Module metadata must be constant'
reject 'include "util" false; .' 'Module metadata must be an object'
reject 'import "x\(.)" as lib; .' 'Import path must be constant'
mkdir "$tmp/price"
printf '%s\n' '2' '5' >"$tmp/price/rates.json"
cat >"$tmp/price/price.jq" <<'JQ'
module {version: 3};
import "rates" as $rates {search: "./"};
def total($qty): $qty * ($rates | add);
JQ
echo 'def total($qty): -1; def unit: "kg";' >"$tmp/unit.jq"
out=$("$jq" -L"$tmp" -nc 'import "unit" as p; import "price" as p; include "price";
  def total($x): 0;
  [p::unit, p::total(3), total(1), ("price" | modulemeta | [.version,.deps[0].as,.defs])]')
[ "$out" = '["kg",21,0,[3,"rates",["total/1"]]]' ]
echo 'include "loop";' >"$tmp/loop.jq"
if "$jq" -L "$tmp" -n 'include "loop"; .' 2>"$tmp/error"; then exit 1; fi
grep -q Circular "$tmp/error"
echo 'ok jq diagnostics and module bindings'

out=$("$jq" -nr '
  def nest: reduce range(10002) as $i (1; {k:.});
  [range(10002) | "k"] as $path |
  (try getpath($path) catch .),
  (try setpath($path; 9) catch .),
  (try delpaths([$path]) catch .),
  (nest as $a |
    ($a | tojson | contains("<skipped: too deep>")),
    (try ($a | contains($a)) catch .),
    (try ($a * $a) catch .),
    (try ($a == nest) catch .),
    (try ($a < $a) catch .))')
[ "$out" = 'Path too deep
Path too deep
Path too deep
true
Containment check too deep
Object merge too deep
Equality check too deep
Comparison too deep' ]
echo 'ok jq depth limits'

[ "$("$jq" -nr '"x" | try test("[") catch . | startswith("Regex failure")')" = true ]
echo 'ok jq caught regex failure prefix'

[ "$("$jq" -nc '"é中" | [match(""; "g").offset]')" = '[0,1,2]' ]
[ "$("$jq" -nc '1 | try ltrimstr("a") catch .')" = '"startswith() requires string inputs"' ]
echo 'ok jq codepoint offsets and strict trim inputs'

# many keys deleted, or many paths set, in time that grows with their number (it was with its square: minutes here)
timeout 60 "$jq" -nr '
  (reduce range(40000) as $i ({}; .[$i | tostring] = {a:$i, b:1})) as $o |
  ($o | del(.[]) | length),
  ($o | del(.[].a) | [.["0"], .["39999"]] | tojson),
  ($o | delpaths([keys_unsorted[] | select(tonumber % 2 == 0) | [.]]) | keys_unsorted | [length, .[0], .[-1]] | tojson),
  ($o | [.[]] | del(.[].b) | [length, .[0], .[-1]] | tojson),
  ($o | pick(.[].a) | [length, .["39999"]] | tojson),
  ($o | [length, .["0"]] | tojson)' >"$tmp/many"
[ "$(cat "$tmp/many")" = '0
[{"b":1},{"b":1}]
[20000,"1","39999"]
[40000,{"a":0},{"a":39999}]
[40000,{"a":39999}]
[40000,{"a":0,"b":1}]' ]
[ "$("$jq" -nc '{a:[1,2,{x:1,y:2}],b:{c:1,d:2},e:null} | . as $x |
    [del(.a[0],.a[2].x,.b.c,.b.zz,.e.f), . == $x, ([[1,2],[3,4],[5,6]] | del(.[1:3][0],.[0][1],.[1][0]))]')" = \
  '[{"a":[2,{"y":2}],"b":{"d":2},"e":null},true,[[1],[5,6]]]' ]
[ "$("$jq" -nc '[foreach (1,2,3) as $i ({a:[]}; setpath(["b"];.a) | setpath(["a",0];$i))],
    (def setpath(a;b): 7; reduce (1,2) as $i ([]; setpath([0];1)))')" = '[{"a":[1],"b":[]},{"a":[2],"b":[1]},{"a":[3],"b":[2]}]
7' ]
echo 'ok jq many deletions and paths'

[ "$("$jq" -nc '[null, true, "a", [1], {}, 0, 1, nan, infinite, 1e-310 | [isnan, isinfinite, isnormal]] | map(map(if . then 1 else 0 end) | join(""))')" = \
  '["000","000","000","000","000","000","001","100","010","000"]' ]
echo 'ok jq number tests of other types'
