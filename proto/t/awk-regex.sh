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

# A regular expression (or an expression of the program) too long or nested too deep for the stack is a fatal error of
# that awk alone: the shell that called it in its own process goes on. One that is only slow to build can be stopped.
cat >deep.sh <<'SH'
awk 'BEGIN {
    n = 300000
    s = sprintf("%" n "s", "")
    gsub(/ /, "a", s); print "x" ~ s
}' 2>err; echo "$? $(grep -c 'too long or nested too deep' err)"
awk 'BEGIN {
    n = 300000
    s = sprintf("%" n "s", ""); t = s
    gsub(/ /, "(", s); gsub(/ /, ")", t); print "x" ~ (s "x" t)
}' 2>err; echo "$? $(grep -c 'too long or nested too deep' err)"
awk 'BEGIN {
    n = 300000
    s = sprintf("%" n "s", "")
    gsub(/ /, "1 ", s); printf "BEGIN { x = %s1; print length(x) }\n", s >"cat.awk"
}'
awk -f cat.awk 2>err; echo "$? $(grep -c 'too long or nested too deep' err)"
echo alive
SH
"$dsh" --dialect sh deep.sh >out 2>/dev/null
test "$(cat out)" = '2 1
2 1
2 1
alive'
rc=0
"$dsh" --dialect sh -c 'timeout 1 awk "BEGIN { s = sprintf(\"%90000s\", \"\"); gsub(/ /, \"a?\", s); print \"x\" ~ s }"' >out 2>err || rc=$?
test "$rc" = 124
test ! -s out
echo 'ok awk too deep for the stack'
# nested intervals multiply: what they write out is limited, at once and with a message, as one count is (a{1000}), and so
# is the memory for what may follow each character. A bracket expression counts as one character and an operator as none,
# so that a host name, base64 lines, a list of words and a line of CSV stay far enough off
toobig() { # PATTERN MESSAGE
  rc=0
  "$dsh" --dialect sh -c "timeout 5 awk 'BEGIN { print \"a\" ~ \"$1\" }'" >out 2>err || rc=$?
  test "$rc" = 2
  test ! -s out
  grep -q "too big: its repetitions $2" err
}
for repeat in '((a{100}){100}){100}' '((a{100}){100}){10}'; do
  toobig "$repeat" 'write out more than 65536 characters'
done
for repeat in '(a{0,255}){0,255}' '((()){255}){255}'; do
  toobig "$repeat" 'take too much memory'
done
test "$(run 'BEGIN { print sprintf("%2000s", "") ~ /^(( {10}){20}){10}$/, "a.b." ~ /^([[:alnum:]_-]{1,63}[.]){1,20}$/ }')" = '1 1'
echo 'ok awk nested intervals'
test "$(run 'BEGIN {
  host = "^([a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?\\.){1,127}[a-z]{2,63}$"
  print "www.example-1.org" ~ host, "www.-example.org" ~ host
  line = sprintf("%76s", ""); gsub(/ /, "Q", line); line = line "\n"
  print (line line) ~ /^([A-Za-z0-9+\/]{76}\n){1,64}$/, (line "Q" line) ~ /^([A-Za-z0-9+\/]{76}\n){1,64}$/
  for (i = 0; i < 40; i++) words = words (i ? "|" : "") "wd" (100 + i)
  print "wd101wd139" ~ ("^(" words "){1,255}$"), "wd101wd140" ~ ("^(" words "){1,255}$")
}')" = '1 0
1 0
1 0'
test "$(run 'BEGIN {
  csv = "^([^,]{0,255},){0,127}[^,]{0,255}$"
  print "a,bc,,d" ~ csv, (sprintf("%256s", "") ",b") ~ csv
  csv = "^([^,]{1,200},){1,255}$"
  print "a,bc," ~ csv, "a,,bc," ~ csv
  collating = "^([[.a.]b-z0-9]{100}){150}$"
  print "a" ~ collating
}')" = '1 0
1 0
0'
echo 'ok awk repetitions of ordinary patterns'
# an escape with all of its 8 digits is one character (gawk's text), and a range ends at the last character there is: up to
# \u7fffffff it took 8 GB, also in a pattern read from data
test "$(run 'BEGIN { print "\u00000041|", "\u000000e9|", "\u0001F600x", "\u41|" }')" = 'A| é| 😀x A|'
printf '%s\n' '[\u61-\u7fffffff]' '[\u61-\uffffffff]' '[\u61-\u0010ffff]' '[^\u61-\u7fffffff]' '[\u7fffffff]' \
  '^\u00000061$' >patterns
test "$(ulimit -v 2000000; run '{ print "a" ~ $0, "é" ~ $0, "\u0001F600" ~ $0, "A" ~ $0 }' patterns)" = '1 1 1 0
1 1 1 0
1 1 1 0
0 0 0 1
0 0 0 0
1 0 0 0'
echo 'ok awk \u escapes of 8 digits'
# the classes of one expression, a line of data here, have a limit together
i=2 classes=
while [ "$i" -lt 42 ]; do classes="$classes[\\u$i-\\u7fffffff]" i=$((i + 1)); done
echo "$classes" >patterns
rc=0
out=$(ulimit -v 2000000; run '{ print "a" ~ $0 }' patterns 2>&1) || rc=$?
test "$rc" = 2
case $out in *'regular expression too big'*) ;; *) echo "$out"; exit 1 ;; esac
i=2 classes=
while [ "$i" -lt 20 ]; do classes="$classes[\\u$i-\\u7fffffff]" i=$((i + 1)); done
echo "$classes" >patterns
test "$(ulimit -v 2000000; run '{ print "abcdefghijklmnopqrst" ~ $0 }' patterns)" = 1
# equal ones, as a repetition makes them, are held and counted once (and freed once: 200 expressions after each other)
printf '%s\n' '^[\u80-\u10ffff]{1,64}$' '^([\u80-\u10ffff]|[\u61-\uffff]){40}$' '^[^\u80-\u10ffff]{64}$' >patterns
i=0; while [ "$i" -lt 200 ]; do echo "[\\u80-\\uffff]{3}x$i|[\\u80-\\uffff]y"; i=$((i + 1)); done >>patterns
test "$(ulimit -v 400000; run 'BEGIN { for (i = 0; i < 64; i++) { e = e "é"; a = a "a" } }
  NR < 4 { print e ~ $0, (e "é") ~ $0, a ~ $0, substr(a, 1, 40) ~ $0; next } { n += "ééé" "x" NR - 4 ~ $0 } END { print n }' patterns)" = '1 0 0 0
0 0 0 1
0 0 1 0
200'
echo 'ok awk many wide classes in one expression'
