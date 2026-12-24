#!/bin/sh
# SPDX-License-Identifier: MIT
set -eu
D=$(realpath "${1:-build/dsh}")
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cd "$dir"
export DSH_NOFALLBACK=1 LC_ALL=C
check() {
  want=$1 output=$2
  shift 2
  status=0
  "$@" >actual || status=$?
  printf '%s' "$output" >expected
  if [ "$status" != "$want" ] || ! cmp expected actual; then
    echo "failed $* ($status)" >&2
    cat actual >&2
    exit 1
  fi
}
printf '\000\200' >x
printf '\001\377' >y
check 1 '1   0   1
2 200 377
' "$D" --applet cmp -l x y
check 0 '' "$D" --applet cmp -n 0 x y
check 1 '1 200 377
' "$D" --applet cmp -li 1 x y
check 1 'x y differ: byte 1, line 1 is   0 ^@   1 ^A
' "$D" --applet cmp -b x y
check 1 '1   0   1
' "$D" --applet cmp -l --bytes=1 x y
echo a >x
echo b >y
ln -s "$D" diff
normal='1c1
< a
---
> b
'
check 1 "$normal" ./diff x y
check 1 "$normal" ./diff --horizon-lines=100 ---no-directory -- x y
check 1 'a        |  b
' ./diff --side-by-side -t -W20 x y
check 1 "$normal" "$D" --applet diff --normal x y
check 1 "$normal" env PATH=. "$D" --dialect sh -c 'diff x y'
check 1 'Files x and y differ
' "$D" --applet diff -q x y
check 1 '--- old
+++ new
@@ -1 +1 @@
-a
+b
' ./diff --horizon-lines=100 -u -L old --label=new x y
check 1 '*** old
--- new
***************
*** 1 ****
! a
--- 1 ----
! b
' ./diff -c -Lold -Lnew x y
mkdir d e
cp x d/a
cp y e/a
check 1 "diff -r d/a e/a
$normal" ./diff -r d e
printf 'same\na\n' >x
printf 'same\nb\n' >y
side=$(printf 'a     |\tb')
check 1 "$side
" ./diff -yW20 --suppress-common-lines x y
check 1 "$side
" "$D" --applet sdiff -s -w20 x y
ln -s "$D" diff3
check 0 'same
a
' ./diff3 -m x y y
printf "same\nc\n" >z
conflict=$(printf '%s\n' same '<<<<<<< x' a '||||||| y' b '=======' c '>>>>>>> z')
check 1 "$conflict
" ./diff3 -m x y z
check 0 '====1
1:2c
  a
2:2c
3:2c
  b
' "$D" --applet diff3 x y y
check 0 '====3
1:2c
2:2c
  b
3:2c
  a
' ./diff3 y y x
printf 'A\nb\nc\n' >mine
printf 'a\nb\nc\n' >base
printf 'a\nb\nC\n' >theirs
check 0 'A
b
C
' ./diff3 -m mine base theirs
ln -s "$D" patch
printf 'local\nstale\nx\nb\n' >f
cat >p <<'PATCH'
--- f
+++ f
@@ -1,3 +1,3 @@
 a
-x
+y
 b
PATCH
check 0 'patching file f
Hunk #1 succeeded at 2 with fuzz 1 (offset 1 line).
' ./patch -p0 -F1 <p
check 0 'local
stale
y
b
' cat f
cp f.orig f
check 1 'patching file f
Hunk #1 FAILED at 1.
1 out of 1 hunk FAILED -- saving rejects to file f.rej
' "$D" --applet patch -f -F0 -p0 <p
cmp f.rej p
check 0 'patching file g (renamed from f)
' ./patch -p1 <<'PATCH'
diff --git a/f b/g
similarity index 100%
rename from f
rename to g
PATCH
test ! -e f
check 0 'patching file h (copied from g)
' ./patch -p1 <<'PATCH'
diff --git a/g b/h
similarity index 100%
copy from g
copy to h
PATCH
cmp g h
echo removed >d/remove
echo added >e/add
status=0
./diff -ruN d e >tree.patch || status=$?
test "$status" = 1
./patch -s -p1 -d d <tree.patch
check 0 '' ./diff -r d e
echo "ok diff family"
cat >delete.patch <<'PATCH'
--- local
+++ /dev/null
@@ -1 +0,0 @@
-old
PATCH
printf 'old\nextra' >local
check 1 '' ./patch -s --dry-run <delete.patch
printf 'old\nextra' | cmp - local
check 1 '' ./patch -s <delete.patch
printf extra | cmp - local
test ! -e local.rej
check 1 '' ./patch -s -p1 <<'PATCH'
diff --git a/local b/local
deleted file mode 100644
PATCH
printf extra | cmp - local
status=0
./patch -s <delete.patch || status=$?
test "$status" = 1
test -s local.rej
printf extra | cmp - local
printf 'old\n' >local
check 0 '' ./patch -s <delete.patch
test ! -e local
echo 'ok patch preserves local content'
printf 'a\nb\nc\nd\n' >before
printf 'first\na\nB\nc\n' >after
for format in c n; do
  cp before work
  status=0
  if [ "$format" = c ]; then
    ./diff -c work after >changes || status=$?
  else
    ./diff work after >changes || status=$?
  fi
  test "$status" = 1
  check 0 '' ./patch -s "-$format" work <changes
  cmp work after
done
echo 'ok patch context and normal formats'
cat >repeat.patch <<'PATCH'
--- item
+++ item
@@ -1 +1 @@
-before
+after
PATCH
echo after >item
space=" "
warning='Reversed (or previously applied) patch detected!'
summary='1 out of 1 hunk ignored -- saving rejects to file item.rej'
check 1 "patching file item
$warning  Assume -R? [n]${space}
Apply anyway? [n]${space}
Skipping patch.
$summary
" ./patch <repeat.patch
cmp item.rej repeat.patch
check 1 "$warning  Skipping patch.
$summary
" ./patch -sN <repeat.patch
test ! -e item.orig
check 1 'patching file item
Hunk #1 FAILED at 1.
1 out of 1 hunk FAILED -- saving rejects to file item.rej
' ./patch -f <repeat.patch
cmp item.orig item
rm item.orig
check 0 "$warning  Assuming -R.
" ./patch -st <repeat.patch
test "$(cat item.orig)" = after
test "$(cat item)" = before
check 0 'Unreversed patch detected!  Ignoring -R.
' ./patch -stR <repeat.patch
test "$(cat item)" = after
check 0 '' ./patch -sR <repeat.patch
test "$(cat item)" = before
echo 'ok patch reversal decisions'
mkdir oldtree newtree
for name in one two; do
  echo old >oldtree/$name
  echo new >newtree/$name
done
status=0
./diff -ru oldtree newtree >multi || status=$?
test "$status" = 1
check 0 '' ./patch -p1 -d oldtree -i ../multi -tusb -F0 -z.save
for name in one two; do
  cmp oldtree/$name newtree/$name
  test "$(cat oldtree/$name.save)" = old
done
check 0 '' ./patch -stRp1 -doldtree <multi
for name in one two; do
  cmp oldtree/$name oldtree/$name.save
done
check 0 '' ./patch item -ts repeat.patch -p0
test "$(cat item)" = after
echo 'ok patch options across files and operands'
printf 'a\nb\nc\n' >work
cat >insert <<'PATCH'
*** work
--- work
***************
*** 1,3 ****
--- 1,4 ----
  a
+ added
  b
  c
PATCH
check 0 '' ./patch -ts <insert
printf 'a\nadded\nb\nc\n' | cmp - work
check 0 '' ./patch -sR <insert
printf 'a\nb\nc\n' | cmp - work
check 0 '' ./patch work -s <<'PATCH'
1a2
> added
3d3
< c
PATCH
printf 'a\nadded\nb\n' | cmp - work
check 0 "patching file work
$warning  Assuming -R.
Hunk #1 succeeded at 1 with fuzz 1.
" ./patch -t <<'PATCH'
--- work
+++ work
@@ -1,3 +1,3 @@
 x
-removed
+added
 y
PATCH
printf 'a\nremoved\nb\n' | cmp - work
echo 'ok patch omitted context halves and reversed fuzz'
printf old >before
printf new >after
for format in '' -c; do
  cp before work
  status=0
  ./diff $format work after >changes || status=$?
  test "$status" = 1
  check 0 '' ./patch -s work <changes
  cmp work after
  check 0 '' ./patch -Rs work <changes
  cmp work before
done
echo 'ok patch missing final newline in both directions'
echo before >item
check 1 '1 out of 1 hunk FAILED -- saving rejects to file item.rej
' ./patch -sfR item repeat.patch
check 0 '--- item
+++ item
@@ -1 +1 @@
-after
+before
' cat item.rej
echo 'ok patch reversed rejects'
# five equal blocks and a line added before them: the match nearest to the expected line, before or after it
for n in 1 2 3 4 5; do printf 'if (x) {\n  a();\n  b();\n  c();\n}\nnext\n'; done >blocks
cat >fourth.patch <<'PATCH'
--- blocks
+++ blocks
@@ -18,7 +18,7 @@
 next
 if (x) {
   a();
-  b();
+  B();
   c();
 }
 next
PATCH
{ echo one more; cat blocks; } >longer
check 0 'patching file longer
Hunk #1 succeeded at 19 (offset 1 line).
' ./patch longer fourth.patch
test "$(grep -n B longer)" = '22:  B();'
sed 1d blocks >shorter
check 0 'patching file shorter
Hunk #1 succeeded at 17 (offset -1 lines).
' ./patch shorter fourth.patch
test "$(grep -n B shorter)" = '20:  B();'
# two matches equally near: the later one; the next hunk may begin in the context after the last change
printf 'x\ny\nx\n' >tie
check 1 'patching file tie
Hunk #1 succeeded at 3 (offset 1 line).
Hunk #2 FAILED at 9.
1 out of 2 hunks FAILED -- saving rejects to file tie.rej
' ./patch tie <<'PATCH'
@@ -2 +2 @@
-x
+X
@@ -9 +9 @@
-q
+Q
PATCH
test "$(tr '\n' . <tie)" = x.y.X.
printf 'a\nb\nc\nd\n' >shared
check 0 'patching file shared
Hunk #2 succeeded at 2 with fuzz 1 (offset -1 lines).
' ./patch shared <<'PATCH'
@@ -1,2 +1,2 @@
-a
+A
 b
@@ -3,2 +3,2 @@
 b
-c
+C
PATCH
test "$(tr '\n' . <shared)" = A.b.C.d.
echo 'ok patch takes the nearest match'
# a line without a final newline is no longer the last one
tail3='@@ -1,2 +1,3 @@
 one
 two
+three
'
printf 'one\ntwo' >open
printf '%s' "$tail3" >open.patch
check 0 'patching file open
Hunk #1 succeeded at 1 with fuzz 2.
' ./patch open open.patch
printf 'one\ntwo\nthree\n' | cmp - open
printf 'one\ntwo\nmore\n' >open
check 0 '' ./patch -s open <<'PATCH'
@@ -1,2 +1,3 @@
 one
 two
+three
\ No newline at end of file
PATCH
printf 'one\ntwo\nthree\nmore\n' | cmp - open
printf 'one\ntwo\nmore\n' >open
check 0 '' ./patch -s open <<'PATCH'
2c2
< two
---
> TWO
\ No newline at end of file
PATCH
printf 'one\nTWO\nmore\n' | cmp - open
echo 'ok patch keeps lines apart'
garbage='patch: **** Only garbage was found in the patch input.'
for text in 'Only in a: n' 'Only in a: n
Only in b: m' 'no patch' '--- shared
+++ shared
nothing' 'diff --git a/shared b/shared'; do
  echo "$text" >junk
  status=0
  ./patch -p1 <junk 2>said || status=$?
  test "$status" = 2
  test "$(cat said)" = "$garbage"
done
check 0 '' ./patch -p1 </dev/null
{ echo 'Only in a: n'; cat fourth.patch; printf -- '-- \n2.43.0\nOnly in b: m\n'; } >mixed.patch
cp blocks mixed
check 0 'patching file mixed
' ./patch mixed mixed.patch
# a damaged hunk names its line, and a patch cut short in a changed line is not applied
cp mixed keep
printf -- '@@ -1,2 +1,2 @@\n if (x) {\n-  a();\nx  A();\n' >bad.patch
status=0
./patch mixed bad.patch 2>said || status=$?
test "$status" = 2
grep -qF 'patch: **** malformed patch at line 4: x  A();' said
printf -- '@@ -1,2 +1,2 @@\n if (x) {\n-  a();\n+  A' >bad.patch
status=0
./patch mixed bad.patch 2>said || status=$?
test "$status" = 2
cmp mixed keep
echo 'ok patch refuses input without a patch'
# GNU diff's quoted names, with every option of the command line in force
quoted='--- "a/s p"	2025-01-01 00:00:00.000000000 +0000
+++ "b/s p"	2025-01-01 00:00:01.000000000 +0000
@@ -1 +1 @@
-old
+new
'
printf '%s' "$quoted" >quoted.patch
for option in -b '-b -z.bak -Vnumbered' '-b -Vnumbered' '-b -Bkept- -z.too'; do
  echo old >'s p'
  # shellcheck disable=SC2086
  check 0 "patching file 's p'
" ./patch -p1 $option -i quoted.patch
  test "$(cat 's p')" = new
done
for name in 's p.orig' 's p.bak' 's p.~1~' 'kept-s p.too'; do test "$(cat "$name")" = old; done
echo old >'s p'
check 0 'patching file elsewhere (read from s p)
' ./patch -p1 -o elsewhere -i quoted.patch
test "$(cat 's p')$(cat elsewhere)" = oldnew
echo other >'s p'
check 1 "patching file 's p'
Hunk #1 FAILED at 1.
1 out of 1 hunk FAILED -- saving rejects to file refused
" ./patch -p1 -r refused -i quoted.patch
test -s refused
echo new >'s p'
check 1 "patching file 's p'
$warning  Skipping patch.
1 out of 1 hunk ignored -- saving rejects to file 's p.rej'
" ./patch -p1 -N -i quoted.patch
printf '1\n' >'q"\	é'
check 0 '' ./patch -s -p1 <<'PATCH'
--- "a/q\"\\\t\303\251"
+++ "b/q\"\\\t\303\251"
@@ -1 +1 @@
-1
+2
PATCH
test "$(cat 'q"\	é')" = 2
echo 'ok patch options with a quoted name'
# removed lines "-- x" and added ones "++ y" are no header of another file
printf -- '-- x\nb\n-- z\n' >dashes
check 0 '' ./patch -s dashes <<'PATCH'
@@ -1 +1 @@
--- x
+++ y
@@ -3 +3 @@
--- z
+++ w
PATCH
printf '++ y\nb\n++ w\n' | cmp - dashes
# git's patches speak of the files as they were: a copy of a changed file, and two files that change their names
mkdir git
echo A >git/a
echo B >git/b
echo C >git/c
check 0 '' ./patch -s -p1 -d git <<'PATCH'
diff --git a/b b/a
similarity index 100%
rename from b
rename to a
diff --git a/a b/b
similarity index 100%
rename from a
rename to b
diff --git a/c b/c
index 1..2 100644
--- a/c
+++ b/c
@@ -1 +1 @@
-C
+c
diff --git a/c b/d e
similarity index 100%
copy from c
copy to d e
PATCH
test "$(cat git/a git/b git/c 'git/d e' | tr -d '\n')" = BAcC
status=0
./patch -s -p1 -d git >said <<'PATCH' || status=$?
diff --git a/a b/b
similarity index 100%
rename from a
rename to b
PATCH
test "$status" = 1
test "$(cat said)" = 'File b already exists -- refusing to replace it by a'
test "$(cat git/a git/b | tr -d '\n')" = BA
# the same rename once more has nothing left to do, one into a new directory can be tried, and what a patch makes has
# an empty backup
printf 'diff --git a/c b/n/c\nsimilarity index 100%%\nrename from c\nrename to n/c\n' >rename.patch
check 0 'checking file n/c (renamed from c)
' ./patch -p1 --dry-run -d git -i ../rename.patch
check 0 'patching file n/c (renamed from c)
' ./patch -p1 -b -d git -i ../rename.patch
test "$(cat git/n/c)" = c
test ! -s git/n/c.orig
test "$(cat git/c.orig)" = c
check 0 'patching file n/c (already renamed from c)
' ./patch -p1 -d git -i ../rename.patch
# a directory that is a link: followed below the directory, not out of it
mkdir git/real outside
echo old >git/real/f
echo old >outside/f
ln -s real git/in
ln -s ../outside git/out
for name in in out; do
  status=0
  printf -- '--- %s/f\n+++ %s/f\n@@ -1 +1 @@\n-old\n+new\n' $name $name | ./patch -s -p0 -d git >said || status=$?
  echo "$status"
done >statuses
test "$(cat statuses git/real/f outside/f | tr '\n' ' ')" = '0 1 new old '
echo 'ok patch steps over hunks, and git names the files as they were'
# Only the operand is trusted, never a name of the patch: a rename or copy out of the directory, by its name or through
# a link, and one with a NUL is refused before anything changes; so is a backup out of it.
mkdir names out2
cd names
ln -s ../patch patch
ln -s ../out2 away
for to in ../out2/evil "$dir/out2/evil" away/evil 'e\000vil'; do
  case $to in /*) level=0 a='' b='' ;; *) level=1 a=a/ b=b/ ;; esac
  for verb in rename copy; do
    for operand in '' f; do
      echo x >f
      printf 'diff --git %sf "%s%s"\nsimilarity index 100%%\n%s from f\n%s to "%s"\n' "$a" "$b" "$to" "$verb" "$verb" "$to" >move.patch
      status=0
      # shellcheck disable=SC2086
      ./patch -p$level $operand <move.patch >said 2>&1 || status=$?
      if [ "$status" = 0 ] || [ "$(cat f)" != x ] || [ -n "$(ls ../out2)" ] || [ "$(ls -d e* g* 2>/dev/null)" ]; then
        echo "$verb to $to with '$operand': $status $(cat said)"
        exit 1
      fi
    done
  done
done
printf -- '--- f\n+++ f\n@@ -1 +1 @@\n-x\n+y\n' >f.patch
status=0
./patch -s -b -B ../out2/ <f.patch >said 2>&1 || status=$?
test "$status" = 2
test -z "$(ls ../out2)"
test "$(cat f)" = x
# with -R the operand has the new name of a rename already: nothing moves
printf 'diff --git a/f b/g\nsimilarity index 100%%\nrename from f\nrename to g\n' >move.patch
check 0 'patching file f (already renamed from g)
' ./patch -R -p1 -i move.patch f
test "$(cat f)" = x
test ! -e a
# without -p a rename uses the last part of its names, like any patch
mkdir deep
printf 'diff --git a/deep/f b/deep/h\nsimilarity index 100%%\nrename from deep/f\nrename to deep/h\n' >move.patch
check 0 'patching file h (renamed from f)
' ./patch -i move.patch
test "$(cat h)" = x
test ! -e f
echo 'ok patch trusts no name but the operand'
# Blank lines within the header, and a hunk without one, which is no success.
printf 'diff --git a/f b/f\nindex 1..2 100644\n--- a/f\n\n+++ b/f\n\n@@ -1 +1 @@\n-x\n+y\n' >blank.patch
echo x >f
check 0 'patching file f
' ./patch -p1 -i blank.patch
test "$(cat f)" = y
printf -- '--- a/f\n+++ b/f\n@@ -1 +1 @@\n-y\n+z\n\n@@ -5 +5 @@\n-v\n+w\n' >lost.patch
check 1 'patching file f
The hunk at input line 7 belongs to no patch -- ignored
' ./patch -p1 -i lost.patch
test "$(cat f)" = z
# a line of the message before the patch that looks like an ed command
printf 'Fix it\n\n10a\n2d\n\ndiff --git a/f b/f\n--- a/f\n+++ b/f\n@@ -1 +1 @@\n-z\n+a\n' >mail.patch
check 0 'patching file f
' ./patch -p1 -i mail.patch
test "$(cat f)" = a
# a patch that a mail program gave CR LF, with plain and quoted names
echo b >'q"r'
printf -- '--- a/f\r\n+++ b/f\r\n@@ -1 +1 @@\r\n-a\r\n+c\r\n--- "a/q\\"r"\r\n+++ "b/q\\"r"\r\n@@ -1 +1 @@\r\n-b\r\n+d\r\n' >crlf.patch
strip='(Stripping trailing CRs from patch; use --binary to disable.)'
check 0 "$strip
patching file f
$strip
patching file 'q\"r'
" ./patch -p1 -i crlf.patch
printf 'c\nd\n' >expected
cat f 'q"r' | cmp - expected
# with --binary the CRs stay, and those of the hunks' own lines do not matter
printf 'one\ntwo\n' >f
printf '1a2\r\n> x\r\n' >add.patch
check 0 'patching file f
' ./patch --binary -i add.patch f
printf 'one\nx\r\ntwo\n' | cmp - f
printf 'one\r\n' >f
printf 'Index: f\r\n1c1\r\n< one\r\n---\r\n> x\r\n' >change.patch
check 0 'patching file f
' ./patch --binary -i change.patch
printf 'x\r\n' | cmp - f
status=0
./patch --binary -s -i change.patch >said || status=$?
test "$status" = 1
# (in a context diff the CR of the line with the first range decides, not that of a name)
printf 'a\n' >f
printf '*** f\r\n--- f\r\n***************\n*** 1 ****\n! a\n--- 1 ----\n! b\r\n' >change.patch
check 0 'patching file f
' ./patch -i change.patch
printf 'b\r\n' | cmp - f
# a line that only looks like the start of a hunk is an error, not read again and again
printf '1a2\r\r\n> x\n' >add.patch
status=0
(ulimit -t 5 && ./patch --binary -i add.patch f) >said 2>&1 || status=$?
test "$status" = 2
grep -F 'patch: **** malformed patch at line 1: 1a2' said >/dev/null
echo 'ok patch reads headers with blank lines, mail text and CRs'
# The time 1970 means a missing file only where the hunk says that this side is empty.
epoch=$(printf '\t1970-01-01 00:00:00.000000000 +0000')
now=$(printf '\t2020-01-01 00:00:00.000000000 +0000')
mv f was-f
printf -- '--- no%s\n+++ f%s\n@@ -0,0 +1 @@\n+x\n' "$epoch" "$now" >stamp.patch
check 0 'patching file f
' ./patch -p0 -i stamp.patch
test "$(cat f)" = x
printf -- '--- f%s\n+++ f%s\n@@ -1 +1 @@\n-x\n+y\n' "$epoch" "$now" >stamp.patch
check 0 'patching file f
' ./patch -i stamp.patch
printf -- '--- f%s\n+++ f%s\n@@ -1 +1,2 @@\n y\n+z\n' "$now" "$epoch" >stamp.patch
check 0 'patching file f
' ./patch -i stamp.patch
test "$(cat f | tr '\n' ' ')" = 'y z '
# (without a zone, as diff -c writes it, in whatever zone it was made)
printf '*** f\tWed Jan  1 00:00:00 2020\n--- f\tThu Jan  1 09:00:00 1970\n***************\n*** 1,2 ****\n- y\n- z\n--- 0 ----\n' >stamp.patch
check 0 'patching file f
' ./patch -i stamp.patch
test ! -e f
echo 'ok patch takes a time of 1970 for a missing file only with an empty side'
# What diff -C0 writes: "N" is also the place of no line.
printf '1\n2\n3\n4\n' >from
printf '0\n1\n2\nx\ny\n4\nz\n' >to
printf '1\nx\n2\n4\n' >less
for to in to less; do
  "$D" --applet diff -C0 --label f --label f from $to >zero.patch || :
  cp from f
  check 0 'patching file f
' ./patch -i zero.patch
  cmp f $to
  check 0 'patching file f
' ./patch -R -i zero.patch
  cmp f from
done
mv was-f f
echo 'ok patch reads context diffs without context'
# Every reject goes to the file of -r; new files follow the umask; git's symbolic links are links.
printf -- '--- a/f\n+++ b/f\n@@ -1 +1 @@\n-1\n+2\n--- a/h\n+++ b/h\n@@ -1 +1 @@\n-3\n+4\n' >two.patch
status=0
./patch -s -p1 -r refused -i two.patch >said || status=$?
test "$status" = 1
test "$(grep '^[-+]' refused | tr '\n' ' ')" = '--- f +++ f -1 +2 --- h +++ h -3 +4 '
printf -- '--- /dev/null\n+++ b/fresh\n@@ -0,0 +1 @@\n+new\n' >fresh.patch
(umask 027 && ./patch -s -p1 -i fresh.patch)
test "$("$D" --applet stat -c %a fresh)" = 640
printf 'diff --git a/li b/li\nnew file mode 120000\n--- /dev/null\n+++ b/li\n@@ -0,0 +1 @@\n+fresh\n\\ No newline at end of file\n' >li.patch
check 0 'patching symbolic link li
' ./patch -p1 -i li.patch
test "$(readlink li)" = fresh
check 0 'patching symbolic link li
' ./patch -R -p1 -i li.patch
test ! -h li
test "$(cat fresh)" = new
cd ..
echo 'ok patch keeps all rejects, the umask and symbolic links'
