# SPDX-License-Identifier: MIT
# A runtime failure in an earlier -f file must name that definition.
set -eu
dsh=$(realpath "${1:-build/dsh}")
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cd "$dir"
printf 'function bad() {\n  print 1/zero\n}\n' >fn.awk
echo '{bad()}' >main.awk
echo hello >data
rc=0
out=$("$dsh" --dialect sh -c 'awk -f fn.awk -f main.awk data' 2>&1) || rc=$?
test "$rc" = 2
test "$out" = 'awk: fn.awk:2: (FILENAME=data FNR=1) fatal: division by zero'

# Invalid field layouts fail on assignment even if no fields are read.
echo 'BEGIN { FIELDWIDTHS = "1 3:-1 4"; print "late" }' >bad.awk
rc=0
out=$("$dsh" --dialect sh -c 'awk -f bad.awk' 2>&1) || rc=$?
test "$rc" = 2
case "$out" in
    "awk: bad.awk:1: fatal: invalid FIELDWIDTHS value, for field 2,"*) ;;
    *) echo "$out"; exit 1 ;;
esac

# Untranslated messages, plural selection, and independent bindings.
"$dsh" --dialect sh -c 'awk "$1"' dsh '
BEGIN {
    TEXTDOMAIN = "one"
    bindtextdomain ("dir1")
    bindtextdomain ("dir2", "two")
    if (bindtextdomain("") != "dir1" || bindtextdomain("", "two") != "dir2")
        exit 1
    if (dcngettext (_"item", _"items", 2) != "items")
        exit 1
}'

# A bare print defaults to the current record. A bare printf cannot.
printf '{\n  print\n  printf\n}\n' >missing.awk
rc=0
out=$("$dsh" --dialect sh -c 'awk -f missing.awk data' 2>&1) || rc=$?
test "$rc" = 2
test "$out" = 'hello
awk: missing.awk:3: (FILENAME=data FNR=1) fatal: printf: no arguments'
echo 'ok awk source locations and runtime diagnostics'

# Preserve tabs on the caret line and reject a malformed program before
# executing any of its BEGIN actions.
printf 'BEGIN { print "early" }\n\tprint 2\n' >syntax.awk
rc=0
out=$("$dsh" --dialect sh -c 'awk -f syntax.awk' 2>&1) || rc=$?
test "$rc" = 1
test "$out" = "$(printf 'awk: syntax.awk:2: \tprint 2\nawk: syntax.awk:2: \t^ syntax error')"
printf '@namespace "if"\nBEGIN {print 1}\n' >ns.awk
rc=0
out=$("$dsh" --dialect sh -c 'awk -f ns.awk' 2>&1) || rc=$?
test "$rc" = 1
case "$out" in
    "awk: ns.awk:1: error: using reserved identifier "*"as a namespace is not allowed") ;;
    *) echo "$out"; exit 1 ;;
esac
echo 'ok awk source lines and invalid namespaces'

# An error after FILENAME was given a number, which leaves it no text.
for program in '{ FILENAME = 5; print 1/0 }' '{ FILENAME++; print 1/0 }'; do
    rc=0
    out=$("$dsh" --applet awk "$program" data 2>&1) || rc=$?
    test "$rc" = 2
    test "$out" = "$(printf 'awk: division by zero\n input record number 1\n source line number 1')"
done
echo 'ok awk errors with a number in FILENAME'

# Numbers in the variables that hold text, which leave them none until it is asked for, and text in those that count.
printf 'c d\n' >more
out=$("$dsh" --applet awk '
  { RS = 5; FS = ","; $0 = "x,y"; print $1, RS }
  END { RS++; x = RS ""; RS++; FS = ","; $0 = "p,q"; print $1, RS
    FS = 5; $0 = "152"; print $2; OFS = 6; $1 = $1; print; ORS = 7; print "r"; ORS = "\n"; print ""
    SUBSEP = 8; a[1, 2]; for (i in a) print i; SUBSEP++; PROCINFO["/dev/stdout", "NONFATAL"] = 1; print "s"
    print "t" > "/dev/stdout" }' data)
test "$out" = 'x 5
p 7
2
162
r7
182
s
t'
out=$("$dsh" --applet awk 'NR == 1 { NR = "10"; FNR = "20" } { print NR, FNR, FILENAME }' data more)
test "$out" = '10 20 data
11 1 more'
out=$("$dsh" --applet awk 'BEGIN { ARGC = "2" } { print FILENAME }' data more)
test "$out" = data
echo 'ok awk numbers in the variables of text, text in those of numbers'
