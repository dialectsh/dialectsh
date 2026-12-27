#!/bin/sh
# SPDX-License-Identifier: MIT
# the library seam and the single-file release binary (spec/01-architecture.md "The library"): t/release.sh [dsh].
# Every line must say ok. A release build (build.sh DSH_RELEASE=1) carries its library and never reads DSH_LIB: it
# runs alone, copied without lib/, with DSH_LIB naming a trojan runtime. A development build reads DSH_LIB. MIT
D=${1:-$(dirname "$0")/../build/dsh}; [ -n "${1:-}" ] || [ -e "$D" ] || D=$(dirname "$0")/../build/dialectsh; case $D in /*) ;; *) D=$PWD/$D;; esac; L=$(realpath "$(dirname "$0")/../lib"); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; cd "$T" || exit 1; bad=0
export DSH_TEST_LUA=1 # the runtime's own dialect, which a release build refuses without it
# a binary not called dsh (a release build has only dialectsh) runs as dsh, sh by default, through a link
case ${D##*/} in dsh) ;; *) ln -s "$D" "$T/dsh" || exit 1; D=$T/dsh;; esac
export XDG_CACHE_HOME="$T/cache"; mkdir cache
c() { n=$1 want=$2; shift 2; got=$(timeout 20 "$@" 2>&1 </dev/null); st=$?; if [ "$got/$st" = "$want" ]; then echo "ok $n"; else echo "BAD $n: want '$want' got '$got/$st'"; bad=1; fi; }
mkdir fake; printf '%s\n' 'io.stdout:write("FAKE-RUNTIME\n") os.exit(0)' > fake/runtime.lua
rel=$(env -u DSH_LIB "$D" --dialect lua -c 'io.write(tostring(vp.libembedded()))' 2>&1)
case $rel in true) echo "release build: $D";; false) echo "development build: $D";; *) echo "BAD embedded: $rel"; exit 1;; esac
tail=" and task"
# the experimental python frontend: both builds of a tree that has it (a release build embeds it, core/embed.lst)
if [ -f "$L/fe_python.lua" ]; then tail=", task and python"; fi
DL="the dialects are sh, dsh (dialectsh script), bash, zsh, nu, make, just, ninja$tail; jq is dialectsh-jq"
# the lua dialect is the runtime's own: a release build refuses it like any unknown name (DSH_TEST_LUA, set above, is for these tests)
if [ "$rel" = true ]; then
  c lua-dialect-refused "dsh: unknown dialect 'lua'; $DL/2" env -u DSH_TEST_LUA "$D" --dialect lua -c 'print(1)'
  c lua-dialect-refused-eq "dsh: unknown dialect 'lua'; $DL/2" env -u DSH_TEST_LUA "$D" --dialect=lua -c 'print(1)'
fi
c lua-dialect-test-env "1/0" env DSH_TEST_LUA=1 "$D" --dialect lua -c 'print(1)'
# Startup diagnostics use the public binary name in both builds.
c untrusted-name "dialectsh: DSH_UNTRUSTED must be 1 or 2 (or unset)/2" env DSH_UNTRUSTED=x "$D" -c ':'
c strand-name "dialectsh: DSH_STRAND: not started by a dialectsh parent (or a sandbox refused the check of its channel)/126" env DSH_STRAND=0:1 "$D" -c ':'
# --dialect names the valid dialects when it gets another; zsh runs as dialectsh-zsh; bash --help is usage
B=$(dirname "$(realpath "$D")")
# A versioned binary can install its own main name twice in the same directory.
c install-links-reinstall "/0" env DSH_LIB="$L" sh -c '
  mkdir versioned && cd versioned && cp "$1" dialectsh-0.1 || exit 1
  for pass in 1 2; do
    ./dialectsh-0.1 --install-links . dialectsh bash >/dev/null &&
      [ dialectsh -ef dialectsh-0.1 ] && [ bash -ef dialectsh-0.1 ] || exit 1
  done' sh "$D"
c dialect-unknown "dialectsh: unknown dialect 'foo'; $DL/2" "$B/dialectsh" --dialect foo -c 'echo hi'
c dialect-jq "dialectsh: unknown dialect 'jq'; $DL/2" "$B/dialectsh" --dialect jq -c 'echo hi'
c dialect-none "dialectsh: --dialect needs a name; $DL/2" "$B/dialectsh" --dialect
c dialect-zsh "HI/0" "$B/dialectsh" --dialect zsh -c 'x=hi; echo ${(U)x}'
c dialect-zsh-eq "HI/0" "$B/dialectsh" --dialect=zsh -c 'x=hi; echo ${(U)x}'
c dialect-sh-eq "hi/0" "$B/dialectsh" --dialect=sh -c 'echo hi'
for mode in sh dsh bash zsh nu make just ninja task; do
  named="$B/dialectsh-$mode"
  [ "$mode" != dsh ] || named="$B/dialectsh"
  c "dialect-$mode-version" "$("$named" --version)/0" "$B/dialectsh" --dialect "$mode" --version
  c "dialect-$mode-help" "$("$named" --help 2>&1)/$("$named" --help >/dev/null 2>&1; echo $?)" "$B/dialectsh" --dialect "$mode" --help
done
c dialect-unknown-help "dialectsh: unknown dialect 'foo'; $DL/2" "$B/dialectsh" --dialect foo --help
# python (experimental): both builds answer for --dialect python and the name dialectsh-python; a tree without it
# knows neither (with --help and --version too), and dialectsh-python then runs as plain dialectsh
ln -s "$B/dialectsh" dialectsh-python
V=$("$B/dialectsh" --version)
if [ ! -f "$L/fe_python.lua" ]; then
  for o in --help --version; do
    c "python-refused$o" "dialectsh: unknown dialect 'python'; $DL/2" "$B/dialectsh" --dialect python $o
    c "python-refused-eq$o" "dialectsh: unknown dialect 'python'; $DL/2" "$B/dialectsh" --dialect=python $o
    c "python-refused-late$o" "dsh: unknown dialect 'python'; $DL/2" "$D" --dialect python $o
  done
  c python-name-plain "$V/0" ./dialectsh-python --version
  c python-name-runs-dsh "1/0" ./dialectsh-python -c 'println(1)'
else
  c python-version "$V (Python 3.13 subset, experimental)/0" "$B/dialectsh" --dialect python --version
  c python-name-version "${V} (Python 3.13 subset, experimental)/0" ./dialectsh-python --version
  c python-untrusted-refused "eval: python scripts cannot run untrusted yet (a policy is set)/2" "$B/dialectsh" --untrusted --dialect python -c 'print(1)'
fi
dump() {
  got=$(timeout 20 "$B/dialectsh" --dialect "$1" --dump "$2" 2>&1 </dev/null); st=$?
  case "$st/$got" in
    0/*"$3"*) echo "ok dump-$1";;
    *) echo "BAD dump-$1: expected $3 in compiler output, got '$got/$st'"; bad=1;;
  esac
}
dump make 'all:; @echo hi' __m.main
dump task "version: '3'" __t.main
dump nu 'print hi' R.values
dump just 'foo:' __j.main
dump ninja 'build all: phony
' __n.main
for mode in make just ninja nu task; do
  c "dump-$mode-missing" "dialectsh: --dump requires TEXT/2" "$B/dialectsh" --dialect "$mode" --dump
done
c dump-task-empty "__t.main()/0" "$B/dialectsh" --dialect task --dump ''
c bash-dump-missing "$B/dialectsh-bash: dump: option requires an argument/2" "$B/dialectsh-bash" --dump
c bash-help "Usage:	bash [long option] [option] .../0" sh -c '"$1" --help | sed -n 2p' sh "$B/dialectsh-bash"
# A release must ignore development environment hooks, including allocation faults and file tracing.
printf 'hello\nworld\n' > rg.txt
if [ "$rel" = true ]; then
  for fault in stream record code; do
    c "release-no-fault-$fault" "alive/0" env DSH_TESTNOMEM=$fault "$D" -c 'sleep 0; echo alive'
  done
  c release-no-debug "alive/0" env DSH_DUMP=1 DSH_LOSTWAKE=1 DSH_OWNED=1 "$D" --dialect dsh -c 'println("alive")'
  c release-no-btrace "alive/0" env DSH_BTRACE="$T/btrace" "$D" --dialect bash -c 'echo alive'
  c release-no-btrace-file "absent/0" sh -c 'test ! -e "$1" && echo absent' sh "$T/btrace"
  c release-no-slow "0/1" grep -c DSH_TESTSLOW "$D"
  c release-no-rg-chunk "2:world/0" env PATH="$(dirname "$D")" DSH_RG_CHUNK=0 "$D" -c 'rg -n world rg.txt'
else
  c dev-rg-chunk "/1" env PATH="$(dirname "$D")" DSH_RG_CHUNK=0 "$D" -c 'rg -n world rg.txt'
fi
# the seam: names with . and .. in them, the CLI tools in lib/clitools, nothing outside the library
c seam-read "true true false/0" env -u DSH_LIB "$D" --dialect lua -c 'io.write(tostring(vp.libread(DSH_LIB.."/rt/../runtime.lua") ~= nil), " ", tostring(vp.libread(DSH_LIB.."/clitools/../clitools/filetype.lua") ~= nil), " ", tostring(vp.libread(DSH_LIB.."/nosuch.lua") ~= nil))'
c seam-load "function cannot open/0" env -u DSH_LIB "$D" --dialect lua -c 'local f = vp.libload(DSH_LIB.."/pure/../rt/../pure/numtext.lua") local _, e = vp.libload(DSH_LIB.."/nosuch.lua") io.write(type(f), " ", e:match("^cannot open"))'
c seam-list "true/0" env -u DSH_LIB "$D" --dialect lua -c 'local s = {} for _, n in ipairs(vp.liblist(DSH_LIB.."/cmd")) do s[n] = true end io.write(tostring(s["jq.lua"] and s["_scan.lua"] and true))'
c seam-has "true false false/0" env -u DSH_LIB "$D" --dialect lua -c 'io.write(tostring(vp.libhas(DSH_LIB.."/rt/../runtime.lua")), " ", tostring(vp.libhas(DSH_LIB.."/nosuch.lua")), " ", tostring(vp.libhas(DSH_LIB.."/rt")))'
# both builds: no file outside the library (a file beside it in third_party either), no NUL in a name, no . or ..
# in a listing, and a file named as a directory (or a directory as a file) fails the same way
c seam-outside "nil nil false nil nil/0" env -u DSH_LIB "$D" --dialect lua -c 'io.write(tostring(vp.libread("/etc/passwd")), " ", tostring(vp.libread(DSH_LIB.."/../../third_party/zlib-1.3.1/zlib.h")), " ", tostring(vp.libhas(DSH_LIB.."/../core/vp.c")), " ", tostring(vp.liblist(DSH_LIB.."/..")), " ", tostring(vp.liblist(DSH_LIB.."/../../third_party")))'
c seam-nul "false false false false/0" env -u DSH_LIB "$D" --dialect lua -c 'local p = DSH_LIB.."/runtime.lua\0x" io.write(tostring(pcall(vp.libread, p)), " ", tostring(pcall(vp.libload, p)), " ", tostring(pcall(vp.libhas, p)), " ", tostring(pcall(vp.liblist, DSH_LIB.."\0x")))'
c seam-nodots "0 33/0" env -u DSH_LIB "$D" --dialect lua -c 'local d = 0 for _, n in ipairs(vp.liblist(DSH_LIB)) do if n == "." or n == ".." then d = d + 1 end end
local k = 0 for _, n in ipairs(vp.liblist(DSH_LIB.."/clitools/")) do if n:sub(-4) == ".lua" then k = k + 1 end end io.write(d, " ", k)'
c seam-kinds "Not a directory|Not a directory|Not a directory|Is a directory|false/0" env -u DSH_LIB "$D" --dialect lua -c 'local function m(f, p) local _, e = f(DSH_LIB..p) return (e:match(": ([^:]*)$")) end
io.write(m(vp.libread, "/runtime.lua/"), "|", m(vp.libread, "/runtime.lua/."), "|", m(vp.liblist, "/runtime.lua"), "|", m(vp.libread, "/rt"), "|", tostring(vp.libhas(DSH_LIB.."/runtime.lua/")))'
# the build-time Lua (stage 0): zlib.uncompress refuses a length that would wrap its buffer
H=$(dirname "$(realpath "$D")")/hostlua
if [ -x "$H" ]; then printf 'local c = zlib.compress(("x"):rep(5000), 9)\nfor _, n in ipairs{-1, 5001, 5000} do local ok, r = pcall(zlib.uncompress, c, n) io.write(tostring(ok and #r or r:match("bad length") or r:match("bytes, not")), " ") end\n' > z.lua
  c hostlua-zlib "bad length bytes, not 5000 /0" "$H" z.lua
  # the lengths in its error are whole, not cut to an int
  printf 'local c = zlib.compress(("x"):rep(5000), 9)\nlocal ok, r = pcall(zlib.uncompress, c, 1 << 31) io.write(r:match("%%d+ bytes, not %%-?%%d+"))\n' > z2.lua
  c hostlua-zlib-length "5000 bytes, not 2147483648/0" "$H" z2.lua
  # zstd with a trained dictionary (core/mkembed.lua): a frame reads back only with its dictionary and its length
  cat > zs.lua <<'EOF'
local t = {} for i = 1, 400 do t[i] = ("local x%d = vp.libread(DSH_LIB .. '/rt/f%d.lua') # %d\n"):format(i, i * 7, i * 13):rep(3) end
local d = zstd.train(t, 4096, 19, 98, 6) local s = t[1] .. "tail" local c = zstd.compress(s, 19, d)
local ok1 = pcall(zstd.decompress, c, #s) local ok2, r2 = pcall(zstd.decompress, c, #s - 1, d)
io.write(#d <= 4096 and "dict" or #d, " ", zstd.decompress(c, #s, d) == s and "same" or "differ", " ", tostring(ok1), " ", tostring(ok2), " ", #c < #zstd.compress(s, 19) and "smaller" or "larger")
EOF
  c hostlua-zstd "dict same false false smaller/0" "$H" zs.lua
  # core/mkembed.lua refuses a symbolic link (file or directory) in the library, and a *.lua file git does not
  # track when the tree is a git work tree; a tree without git (a tarball) builds
  M=$(realpath "$(dirname "$(realpath "$D")")/../core/mkembed.lua")
  mkt() { rm -rf "$T/embtree"; mkdir -p "$T/embtree/core" "$T/embtree/lib/sub"; echo 'lib .' > "$T/embtree/core/embed.lst"; echo 'return 1' > "$T/embtree/lib/a.lua"; echo 'return 2' > "$T/embtree/lib/sub/b.lua"; }
  me() { DSH_EMBEDZ=0 "$H" "$M" "$T/embtree/core/embed.lst" "$T/embtree/out.c" 2>&1 >/dev/null; echo "/$?"; }
  ck() { case $2 in $3) echo "ok $1";; *) echo "BAD $1: $2"; bad=1;; esac; }
  mkt; ln -s a.lua "$T/embtree/lib/c.lua"; ck mkembed-link-file "$(me)" "*lib/c.lua is a symbolic link*/1"
  mkt; ln -s sub "$T/embtree/lib/sub2"; ck mkembed-link-dir "$(me)" "*lib/sub2 is a symbolic link*/1"
  # (each file is two entries, its text and its bytecode)
  mkt; ck mkembed-no-git "$(me) $(grep -c 'dsh_libcount = 4;' "$T/embtree/out.c")" "/0 1"
  # an `exclude NAME` row leaves a file or a directory out; any other form of the row stops the build
  mkt; echo 'exclude sub' >> "$T/embtree/core/embed.lst"
  ck mkembed-exclude "$(me) $(grep -c 'dsh_libcount = 2;' "$T/embtree/out.c")" "/0 1"
  for row in 'exclude a.lua # private' 'exclude a.lua sub' 'exclude' '  exclude	'; do
    mkt; printf '%s\n' "$row" >> "$T/embtree/core/embed.lst"; ck "mkembed-bad-exclude($row)" "$(me)" "*embed.lst: bad line: *$row*/1"
  done
  if command -v git >/dev/null; then mkt; (cd "$T/embtree" && git init -q && git add core lib/a.lua) && echo 'return 3' > "$T/embtree/lib/sub/c.lua"
    ck mkembed-untracked "$(me)" "*git does not track*lib/sub/b.lua lib/sub/c.lua*/1"
    (cd "$T/embtree" && git add lib); ck mkembed-tracked "$(me)" "/0"; fi
fi
# DSH_BLOCK_PATH, the one documented extension point that reads code from disk: a
# built-in name never comes from it. Trojans named after built-in blocks (block_re, rt_re, rt_sh, rt_task) have no
# effect; as FIFOs they would hang whatever opened them, so a script that imports nothing opens nothing there, and an
# import of a library block (examples/blocks) opens only its own files
EXB=$(realpath "$L/../examples/blocks")
mkdir trojan fifo; for n in block_re rt_re rt_sh rt_task block_sh; do printf '%s\n' "io.stdout:write('TROJAN $n\n') io.open('$T/PWNED', 'w'):close() return {new = function() return {} end}" > trojan/$n.lua; mkfifo fifo/$n.lua; done
printf 'println(re { a+ }.matches("aa"), sh { echo hi })\ntask("t") { println("task") }\n' > bt.dsh
printf 'import block.csv\nprintln(csv("a\\n1\\n") { a: int }, re { a+ }.matches("aa"), sh { echo hi })\n' > bi.dsh
c block-trojan "true hi
task/0" env DSH_BLOCK_PATH="$T/trojan" "$D" bt.dsh t
c block-trojan-import "[[a: 1]] true hi/0" env DSH_BLOCK_PATH="$T/trojan:$EXB" "$D" bi.dsh
c block-trojan-none "absent/0" sh -c "test -e '$T/PWNED' || echo absent"
c block-fifo-none "true hi
task/0" env DSH_BLOCK_PATH="$T/fifo" "$D" bt.dsh t
c block-fifo-import "[[a: 1]] true hi/0" env DSH_BLOCK_PATH="$T/fifo:$EXB" "$D" bi.dsh
c block-fifo-l2 "true hi/0" env DSH_BLOCK_PATH="$T/fifo" "$D" --untrusted --dialect dsh -c 'println(re { a+ }.matches("aa"), sh { echo hi })'
if [ "$rel" = false ]; then
  c dev-reads-lib "FAKE-RUNTIME/0" env DSH_LIB="$T/fake" "$D" -c 'echo real'
  # DSH_OWNED (a test switch) shows the owned objects left at the end in a development build
  c dev-owned "1
dialectsh: owned objects open at the end: 0/0" env -u DSH_LIB DSH_OWNED=1 "$D" --dialect dsh -c 'println(1)'
  [ $bad = 0 ] && echo "all ok"; exit $bad
fi
c rel-ignores-lib "real/0" env DSH_LIB="$T/fake" "$D" -c 'echo real'
c rel-bogus-lib "real/0" env DSH_LIB=/nonexistent "$D" -c 'echo real'
# DSH_OWNED is a test switch of development builds: a release build does not read it
c rel-ignores-owned "1/0" env DSH_OWNED=1 "$D" --dialect dsh -c 'println(1)'
c rel-root-not-on-disk "nil/0" env -u DSH_LIB "$D" --dialect lua -c 'io.write(tostring(io.open(DSH_LIB.."/runtime.lua")))'
# every embedded file (stored compressed) reads back as the file in lib/ beside this script, and there are as many as
# on disk but those core/embed.lst's exclude rows leave out (a name, or a directory of them)
NL=$(find "$L" -name '*.lua' -type f | sed "s|^$L/||" | awk 'NR == FNR { if ($1 == "exclude") x[$2] = 1; next }
  { for (e in x) if ($0 == e || index($0, e "/") == 1) next; n++ } END { print n + 0 }' "$L/../core/embed.lst" -)
c rel-all-files "same/0" env -u DSH_LIB "$D" --dialect lua -c 'local n, bad = 0, {}
local function walk(rel) for _, nm in ipairs(vp.liblist(DSH_LIB .. rel) or {}) do local r = rel .. "/" .. nm
  if nm:sub(-4) == ".lua" then n = n + 1 local f = io.open("'"$L"'" .. r, "rb") if not f or f:read("a") ~= vp.libread(DSH_LIB .. r) then bad[#bad + 1] = r end if f then f:close() end else walk(r) end end end
walk("")
local want = '"$NL"'
io.write(n == want and #bad == 0 and "same" or (n .. " files, not " .. want .. "; differ: " .. table.concat(bad, " ")))'
c rel-help "1/0" sh -c "'$D' --help | grep -c 'inside the binary'"
# the binary alone in a directory of its own (no ../lib), stripped when a strip is there, DSH_LIB a trojan
mkdir -p solo/bin; cp "$D" solo/bin/dialectsh; command -v strip >/dev/null && strip solo/bin/dialectsh
for n in bash sh dialectsh-make dialectsh-jq dialectsh-nu dialectsh-just dialectsh-ninja dialectsh-task dialectsh-zsh dialectsh-python; do ln -s dialectsh solo/bin/$n; done
B=$T/solo/bin; export DSH_LIB="$T/fake"
c alone-sh "a 3/0" "$B/sh" -c 'x=$((1+2)); echo a $x'
c alone-bash "3 b/0" "$B/bash" -c 'a=(1 2 3); declare -A m=([k]=b); echo ${#a[@]} ${m[k]}'
printf 'val m = [a: 1, b: [1, 2]]\nprintln(m.toJson())\nprintln(sh { echo hi | tr a-z A-Z })\n' > s.dsh
c alone-dsh '{"a":1,"b":[1,2]}
HI/0' "$B/dialectsh" s.dsh
c alone-dsh-l2 '{"a":1,"b":[1,2]}
HI/0' "$B/dialectsh" --untrusted s.dsh
printf 'all:\n\t@echo made $(words a b)\n' > mk
c alone-make "made 2/0" "$B/dialectsh-make" -f mk
c alone-jq "[1,2]/0" sh -c "echo '{\"a\":[1,2]}' | '$B/dialectsh-jq' -c .a"
c alone-nu "3/0" "$B/dialectsh-nu" -c '[1 2 3] | length'
mkdir fe; printf 'hello:\n    @echo just $(echo ok)\n' > fe/justfile
c alone-just "just ok/0" sh -c "cd fe && '$B/dialectsh-just' hello"
printf 'rule cp\n  command = cp $in $out\nbuild out.txt: cp in.txt\n' > fe/build.ninja; echo built > fe/in.txt
c alone-ninja "built/0" sh -c "cd fe && '$B/dialectsh-ninja' >/dev/null && cat out.txt"
printf 'version: "3"\ntasks:\n  hi:\n    cmds:\n      - echo task ok\n' > fe/Taskfile.yml
c alone-task "task ok/0" sh -c "cd fe && '$B/dialectsh-task' hi 2>/dev/null"
c alone-zsh "y 3/0" "$B/dialectsh-zsh" -c 'a=(x y z); echo $a[2] ${#a}'
# python from the embedded library: native modules (rt/python/mod, a dotted one too) and an ext/ module
c alone-python "[1, 2] True 3.0 True/0" "$B/dialectsh-python" -c 'import json, collections.abc, decimal, orjson
print(json.loads("[1,2]"), issubclass(list, collections.abc.Sequence), decimal.Decimal("1.5") * 2, orjson.loads(b"1") == 1)'
c alone-python-untrusted "eval: python scripts cannot run untrusted yet (a policy is set)/2" "$B/dialectsh-python" --untrusted -c 'print(1)'
# utilities written in Lua, from lib/cmd and the third-party scripts (no external program on PATH)
c alone-luacmd "x/0" env PATH="$B" "$B/sh" -c 'echo x | gzip | zcat'
c alone-column "a  b/0" env PATH="$B" "$B/sh" -c 'echo a b | column -t'
printf '{"a":1}\n' > fe/j.json
c alone-file "fe/j.json: JSON text data/0" env PATH="$B" "$B/sh" -c 'file fe/j.json'
c alone-rg "2:cd/0" env PATH="$B" "$B/sh" -c 'printf "ab\ncd\n" > fe/r.txt; rg -n c fe/r.txt'
c alone-zip "built/0" env PATH="$B" "$B/sh" -c 'cd fe && zip -q z.zip in.txt && mkdir u && cd u && unzip -q ../z.zip && cat in.txt'
# the applet fast path, and a background job (a real process)
c alone-applet "X/0" sh -c "echo x | '$B/dialectsh' --applet tr a-z A-Z"
c alone-bg "sub
bg 0/0" "$B/bash" -c 'sleep 0.1 & p=$!; (echo sub) & wait $p; wait; echo bg $?'
# nested: our binary behind env, under a policy and untrusted, the script's DSH_LIB a trojan
c alone-nested "nested/0" "$B/sh" -c "export DSH_LIB='$T/fake'; /usr/bin/env '$B/sh' -c 'echo nested'"
c alone-nested-l2 "nested 0/0" "$B/dialectsh" --untrusted -c "env.DSH_LIB = \"$T/fake\"; val r = run { /usr/bin/env '$B/sh' -c 'echo nested' }.result(); println(r.stdout.trim(), r.status)"
[ $bad = 0 ] && echo "all ok"; exit $bad
