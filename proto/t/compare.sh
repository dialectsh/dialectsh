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
