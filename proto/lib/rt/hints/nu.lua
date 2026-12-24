-- SPDX-License-Identifier: MIT
-- rt/hints/nu.lua: what nu 0.117 has and dialectsh-nu does not, and what to write instead (lib/rt/hints.lua). C: the
-- built-in commands. true: the message says what to do itself. In a replacement the words in capitals are the reader's own. t/hints/nu.tab has a case for each. MIT
local function awk(expression) return "use: ^awk 'BEGIN {printf \"%.17g\", " .. expression .. "}' | into float" end
local COLUMNS = "use: lines | skip 1 | split column --regex '\\s+' NAME1 NAME2"
local C = {
  ["math sin"] = awk("sin(X)"), ["math cos"] = awk("cos(X)"), ["math tan"] = awk("sin(X)/cos(X)"),
  ["math arctan"] = awk("atan2(X, 1)"), ["math arcsin"] = awk("atan2(X, sqrt(1-X*X))"),
  ["math arccos"] = awk("2*atan2(sqrt(1-X), sqrt(1+X))"),
  ["hash sha512"] = "use: ^sha512sum | str substring 0..127",
  ["encode hex"] = "use: ^basenc --base16 -w0", ["decode hex"] = "use: ^basenc --base16 -d",
  ["encode base32"] = "use: ^base32 -w0", ["decode base32"] = "use: ^base32 -d",
  ["encode base32hex"] = "use: ^basenc --base32hex -w0", ["decode base32hex"] = "use: ^basenc --base32hex -d",
  ["url encode"] = "nearest: ^jq -Rsr @uri (as url encode --all)", ["url decode"] = "use: ^jq -Rsr @urid",
  ["random int"] = "use: ^shuf -i MIN-MAX -n 1 | into int",
  ["random uuid"] = "use: open --raw /proc/sys/kernel/random/uuid | str trim",
  shuffle = "for strings without a newline, use: to text | ^shuf | lines",
  ["detect columns"] = COLUMNS, ["from ssv"] = COLUMNS,
  headers = "use: rename NAME1 NAME2 | skip 1",
  ["drop column"] = "use: reject NAME",
  ["from yml"] = "use: from yaml", ["to yml"] = "use: to yaml", ["to txt"] = "use: to text",
  ["from dotenv"] = "for lines NAME=VALUE without quotes and comments, use: lines | parse '{k}={v}' | transpose --header-row --as-record",
  ["to dotenv"] = "for values without blanks and quotes, use: items {|k v| $\"($k)=($v)\"} | to text",
  histogram = "nearest: uniq --count (the counts alone)",
  ["seq date"] = "use: 0..N | each {|i| DATE + $i * 1day | format date %F}",
  inspect = "for a list, use: each {|x| print $x; $x}", panic = "nearest: error make {msg: TEXT} (try can catch it)",
  ["is-admin"] = "use: (^id -u | into int) == 0",
  ["bytes length"] = "use: ^wc -c | into int",
  du = "nearest: ^du -sk PATH (text, in KiB)", clear = "use: ^clear",
  ["sys cpu"] = "for the number of processors, use: ^nproc | into int", ["sys host"] = "nearest: ^uname -a (one line of text)",
  ["sys mem"] = "nearest: open --raw /proc/meminfo (text)", ["sys disks"] = "nearest: ^df -k (text)",
  ["sys users"] = "nearest: open --raw /etc/passwd (text)",
  exec = "use: ^CMD; exit $env.LAST_EXIT_CODE",
  version = "this is dialectsh-nu, for scripts of nu 0.117; nearest: ^dialectsh-nu --version",
  explore = "without it: the value is printed", metadata = "without it: nothing says where a value comes from",
  ["metadata set"] = "without it: the value is the same, but nothing says where it comes from",
  ["attr search-terms"] = "on the line above def, use: @search-terms TEXT",
  ["attr deprecated"] = "on the line above def, use: @deprecated", ["attr interactive"] = "on the line above def, use: @interactive"
}
local M = {
  ref = "nu 0.117", ours = "this nu", program = "nu",
  ["nu's standard library (use std/assert)"] = "use: if not (CONDITION) {error make {msg: TEXT}}",
  ["nu's standard library (use std/log)"] = "use: print --stderr TEXT",
  ["keyword 'exec'"] = C.exec,
  like = {
    {"^open of ", true}, {"^touch %-%-date ", true},
    -- without a replacement: the names of a group, then single things of the language and of the commands
    {"^nushell command '", false}, {"^command '", false}, {"^flag .* for '", false}, {"^argument ", false},
    {"^keyword '", false}, {"^module ", false}, {"^nu's standard library ", false}, {"^the option %-", false},
    {"^%-%-", false}, {"^overlay ", false}, {"^hiding ", false}, {"^an? ", false}, {"^the ", false}, {"^parameters ", false},
    {"^with%-env$", false}, {"^do %-%-env ", false}, {"^assignment to ", false}, {"^variable ", false}, {"^unlet ", false},
    {"^redirection ", false}, {"^stderr pipe ", false}, {"^float literal ", false}, {"^case%-insensitive ", false},
    {"^%$env%.config%.", false}, {"^decode ", false}, {"^into %l+ ", false}, {"^format date ", false}, {"^ansi ", false},
    {"^[tf][or]o?m? %l+[ :]", false}, {"^save ", false}, {"^glob pattern ", false}, {"^help ", false}, {"^nu%-check ", false},
    {"^type annotation ", false}, {"^get ", false}, {"^table ", false}, {"^transpose ", false}, {"^find ", false},
    {"^reverse ", false}, {"^ls ", false}, {"^query db ", false}, {"^str ", false}, {"^touch ", false}, {"^mktemp ", false},
    {"^wrapping ", false}, {"^YAML ", false}, {"^script too ", false}
  }
}
for name, hint in pairs(C) do M["nushell command '" .. name .. "'"] = hint end
return M
