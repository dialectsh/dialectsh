# SPDX-License-Identifier: MIT
# Exercise both the native DFA and the POSIX capture path.
set -eu
dsh=$(realpath "${1:-build/dsh}")
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cd "$dir"

run() {
    "$dsh" --dialect sh -c 'awk "$@"' sh "$@"
}
export LC_ALL=C.UTF-8
run 'BEGIN {
    for (i = 0; i <= 2; i++) {
        IGNORECASE = i % 2
        if (("Ä" ~ /ä/) != IGNORECASE || ("ä" ~ /[Ä]/) != IGNORECASE ||
            ("Ä" == "ä") != IGNORECASE || index("éKite", "KITE") != 2 * IGNORECASE)
            exit 1
    }
    if ("ӭ" !~ /^.$/ || "ӭ" !~ /^ӭ$/ || "z" ~ /ӭ/)
        exit 2
    if ("c" !~ /[[.a.]-[.d.]]/ || "d" ~ /[^a[=d=]]/)
        exit 3
    if ("aa" !~ /^a\053$/ || "aa" !~ "^a\\x2b$" || !match("aa", /^(a\053)$/, data) || data[1] != "aa")
        exit 4
    if ("a]" !~ "^[a\\135]$")
        exit 5
    for (i = 0; i < 13; i++)
        text = text text "漢"
    if (sprintf("%*s", length(text) + 1, text) != " " text)
        exit 6
    if (sprintf("%-4.3s", "é\370a") != "é   " || sprintf("%s", "\370") != "\370")
        exit 7

    # Fold equal values and their index tiebreakers consistently.
    IGNORECASE = 1
    scores["A"] = scores["a"] = scores["B"] = 1
    asorti(scores, order, "@val_num_asc")
    if (order[1] order[2] order[3] != "AaB")
        exit 8
    split("É ä Ä é", names)
    asort(names)
    if (names[1] names[2] names[3] names[4] != "ÄäÉé")
        exit 9
    split("01 1.0 1", nums)
    asorti(nums, order, "@val_type_desc")
    if (order[1] order[2] order[3] != "123")
        exit 10
}'
run 'BEGIN { print length("\377"), length("\376") }' >out 2>err
test "$(cat out)" = "1 1"
test "$(grep -c 'Invalid multibyte data' err)" = 1
LC_ALL=C run 'BEGIN { IGNORECASE=1; print length("\377"), index("é", "É") }' >out 2>err
test "$(cat out)" = "1 0"
test ! -s err
rc=0
run 'BEGIN { print "a" ~ /[z-a]/ }' >out 2>err || rc=$?
test "$rc" = 1 && test ! -s out || exit 1
grep -q 'invalid range endpoint' err
run 'BEGIN { print ("uu" ~ /^\u\u$/), ("8" ~ /\8/) }' >out 2>err
test "$(cat out)" = "1 1"
test "$(grep -c 'no hex digits' err)" = 1
test "$(grep -c 'treated as plain' err)" = 1
cat >classes.awk <<'AWK'
BEGIN {
    print (" " ~ /[[:space:]]/), ("]" ~ /[][:space:]]/)
    print (" " ~ /[:space:]/), ("a" ~ /[:space:]/)
}
AWK
run -f classes.awk >out 2>err
test "$(cat out)" = "1 1
0 1"
test "$(wc -l <err)" -eq 1
grep -q 'classes.awk:3: warning: regexp component' err
echo 'ok awk regex'

out=$(echo abc | run '{ print !/d/, 8 / 2, /a/ + /b/, 1 + /c/, split("a b", x, / /) }')
test "$out" = '1 4 2 2 2'
echo 'ok awk implicit record matches in arithmetic'

# /= is assignment only after a variable. In a concatenation the same
# two characters can begin a regexp, including in a field expression.
out=$(echo '6 = x' | run '{
    print $/= x/ ":" /= x/
    print ("matched=" /= x/)
    a[1] = 9
    a[1] /= 2 + 1
    $1 /= 3
    print a[1], $1
}')
test "$out" = '6:1
matched=1
3 2'
echo 'ok awk slash-equals in assignments and regexp literals'
