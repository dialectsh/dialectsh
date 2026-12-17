#!/bin/sh
# SPDX-License-Identifier: MIT
# CORE-MATH's worst cases: t/crmath-wc.sh [dsh]. For each of the 13 functions dialectsh takes from CORE-MATH, the binary
# (its Lua dialect, reached by a link named dsh) computes every input of upstream's worst-case file FN.wc, the inputs hardest to
# round, and writes each result's bits. With the host's libmpfr (libmpfr.so.6, or CRMATH_MPFR=PATH), t/crmath-wc.c
# checks every result against MPFR, correctly rounded; CRMATH_REF=0 skips that. Either way each function's results must
# hash to the line in t/crmath-wc.golden, so a C library without MPFR (musl, older glibc) proves the same results.
# The .wc files (173 MB) are not in the tree: CRMATH_WC=DIR (default ~/.cache/dialectsh-crmath-wc) holds them, fetched by
# the commit in third_party/core-math/ORIGIN.toml and checked against its SHA-256s. The status is 1 when one differs.
# Both readers take an snan input as a quiet NaN (MPFR has no signalling NaN), and every NaN result compares as
# "nan": NaN payloads and signs are t/drift.sh's math-edges. MIT
D=${1:-build/dsh}; case $D in /*) ;; *) D=$PWD/$D;; esac
[ -x "$D" ] || { echo "crmath-wc: no executable $D" >&2; exit 2; }
T=$(cd "${0%/*}" && pwd); O=$T/../../third_party/core-math/ORIGIN.toml; G=$T/crmath-wc.golden
C=${CRMATH_WC:-$HOME/.cache/dialectsh-crmath-wc}; mkdir -p "$C" || exit 2
W=$(mktemp -d) || exit 2; trap 'rm -rf "$W"' EXIT; ln -s "$D" "$W/dsh"; D=$W/dsh
export DSH_TEST_LUA=1 # the runtime's own dialect, which a release build refuses without it
commit=$(sed -n 's/^commit = "\(.*\)"$/\1/p' "$O")
FNS="exp log log2 log10 sin cos tan asin acos atan atan2 pow cbrt"
# the inputs: fetched once, then checked against ORIGIN.toml each run
for f in $FNS; do
  want=$(awk -v p="src/binary64/$f/$f.wc" '$1 == "upstream" && $3 == "\"" p "\"" { x = 1; next } x && $1 == "sha256" { gsub(/"/, "", $3); print $3; exit }' "$O")
  [ -n "$want" ] || { echo "crmath-wc: no SHA-256 for $f.wc in $O" >&2; exit 2; }
  if [ ! -s "$C/$f.wc" ]; then
    echo "fetching $f.wc"
    curl -sSf -o "$C/$f.wc.tmp" "https://gitlab.inria.fr/core-math/core-math/-/raw/$commit/src/binary64/$f/$f.wc" && mv "$C/$f.wc.tmp" "$C/$f.wc" \
      || { echo "crmath-wc: cannot fetch $f.wc (no network?): put the files in $C" >&2; exit 2; }
  fi
  got=$(sha256sum "$C/$f.wc" | cut -c1-64)
  [ "$got" = "$want" ] || { echo "crmath-wc: $C/$f.wc has SHA-256 $got, ORIGIN.toml says $want" >&2; exit 2; }
done
ref=${CRMATH_REF:-1}
if [ "$ref" = 1 ]; then
  if ! ${CC:-cc} -O2 -o "$W/ref" "$T/crmath-wc.c" -ldl -lm 2>/dev/null; then echo "crmath-wc: no C compiler: no MPFR check"; ref=0
  elif ! "$W/ref" probe; then echo "crmath-wc: no libmpfr: no MPFR check (the hashes still compare)"; ref=0; fi
fi
bad=0
for f in $FNS; do
  # the binary's results: 16 hex digits of the double, or nan; inputs as t/crmath-wc.c reads them
  CRMATH_FN=$f CRMATH_IN="$C/$f.wc" "$D" --dialect lua -c '
local fn, two = os.getenv("CRMATH_FN"), nil
local F = {exp = math.exp, log = math.log, sin = math.sin, cos = math.cos, tan = math.tan, asin = math.asin, acos = math.acos,
  atan = math.atan, cbrt = math.cbrt, log2 = function(x) return math.log(x, 2) end, log10 = function(x) return math.log(x, 10) end,
  atan2 = function(y, x) return math.atan(y, x) end, pow = function(x, y) return x ^ y end}
local f = F[fn]
two = fn == "pow" or fn == "atan2"
local function num(s)
  local sg, t = s:match("^([+-]?)(.*)$")
  local v
  if t:find("^s?nan") then v = 0 / 0 elseif t:find("^inf") then v = math.huge else v = tonumber(s) end
  if not v then error("crmath-wc: bad input " .. s) end
  v = v + 0.0
  if sg == "-" and (v ~= v or v == math.huge or v == 0) then v = -v end
  return v
end
local fmt, pack, unpack, out, n = string.format, string.pack, string.unpack, {}, 0
for l in io.lines(os.getenv("CRMATH_IN")) do
  l = l:gsub("#.*", "")
  local a, b = l:match("^%s*([^,%s]+)%s*,?%s*([^,%s]*)")
  if a then
    local r = two and f(num(a), num(b)) or f(num(a))
    n = n + 1
    out[n] = r ~= r and "nan" or fmt("%016x", unpack("<i8", pack("<d", r)))
    if n % 65536 == 0 then io.write(table.concat(out, "\n"), "\n") out, n = {}, 0 end
  end
end
if n > 0 then io.write(table.concat(out, "\n"), "\n") end' > "$W/$f.out" || { echo "BAD $f: the binary failed"; bad=1; continue; }
  line="$f $(wc -l < "$W/$f.out" | tr -d ' ') $(sha256sum "$W/$f.out" | cut -c1-64)"
  if [ "$ref" = 1 ]; then "$W/ref" "$f" "$C/$f.wc" "$W/$f.out" || bad=1; fi
  if grep -qx "$line" "$G"; then echo "ok $f (hash)"; else echo "BAD $f: results hash to '$line', not t/crmath-wc.golden's"; bad=1; fi
done
exit $bad
