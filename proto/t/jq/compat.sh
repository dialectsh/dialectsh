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
