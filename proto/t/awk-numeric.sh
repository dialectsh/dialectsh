# SPDX-License-Identifier: MIT
# Keep the signed special values consistent across print, printf, and
# sprintf, including width and integer conversions.
set -eu
dsh=$(realpath "${1:-build/dsh}")
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cd "$dir"

run() {
    "$dsh" --dialect sh -c 'awk "$@"' sh "$@"
}
cat >numbers.awk <<'AWK'
BEGIN {
    n = sqrt(-1)
    i = -log(0)
    print n, -n, i, -i
    printf "[%07.3f][%-6X][%.2g][%5d]\n", n, -n, i, -i
    print sprintf("%Pf", i), sprintf("%F", n)
    print sprintf("%|%d %Q %s", 11, "text")
    OFMT = "%s"
    print 1.25
}
AWK
run -f numbers.awk >out 2>err
test "$(cat out)" = '-nan +nan +inf -inf
[   -nan][+NAN  ][+inf][ -inf]
+inf -NAN
%|11 %Q text
1.25'
grep -q 'numbers.awk:2: warning: sqrt: received negative argument -1' err
grep -q 'numbers.awk:8: warning: bad .*OFMT.* specification' err
test "$(wc -l <err)" -eq 2

run 'BEGIN { print sprintf("%3$*2$.*1$f", 2, 6, 1.5) }' >out
test "$(cat out)" = "  1.50"
# Precision can dominate width. A preceding flag must not hide either.
run 'BEGIN {
    if (length(sprintf("%#.50000f", 0.125)) != 50002 ||
        length(sprintf("%#50000x", 255)) != 50000)
        exit 1
}'
rc=0
run 'BEGIN { print sprintf("%3$*4$s", 1, 2, "text") }' >out 2>err || rc=$?
test "$rc" = 2 && test ! -s out || exit 1
grep -q 'ran out for this one' err
for expr in '-2' '"-3"' '1e100' '-log(0)'; do
    rc=0
    echo "BEGIN { NF = $expr }" >fields.awk
    run -f fields.awk >out 2>err || rc=$?
    test "$rc" = 2 && test ! -s out || exit 1
    case $expr in
        -2|'"-3"') grep -q 'cannot set NF to a negative value' err ;;
        *) grep -q 'fatal: NF out of range' err ;;
    esac
done
run 'BEGIN { $0 = "a b c"; NF = 2.5; print $0 }' >out
test "$(cat out)" = 'a b'
echo 'ok awk numeric formats'

# overflow, underflow and arguments outside a function's domain: C's values, as gawk and mawk print them (the
# warnings go to stderr); whole exponents beyond an int; numbers too large for a double in the input
run 'BEGIN {
    print exp(1000), exp(-1000), log(0), -log(0), 10 ^ 400, (-10) ^ 401, 10 ^ -400
    print log(-1), sqrt(-1), (-8) ^ 0.5, sin(-log(0)), cos(log(0))
    print 2 ^ 5000000000, 1 ^ 5000000000, (-1) ^ 4294967297, 2 ^ -5000000000, 0 ^ 5000000000
    x = 2; x ^= 5000000000; print x
    print 5000000000 % 3, -5000000001 % 2, 1e300 % 7, 5.5 % 2
}
{ print ($1 > 1e308), ($2 < -1e308), $3 + 0, $1 + 0, $2 + 0, ($1 > $4), $1 == $2 }' >out 2>err <<'IN'
1e500 -1e500 1e-500 5
IN
test "$(cat out)" = '+inf 0 -inf +inf +inf -inf 0
-nan -nan -nan -nan -nan
+inf 1 -1 0 0
+inf
2 -1 1 1.5
1 1 0 +inf -inf 1 0'
echo 'ok awk values out of range'
