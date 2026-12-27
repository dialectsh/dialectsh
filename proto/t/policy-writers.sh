#!/bin/sh
# SPDX-License-Identifier: MIT
# Every bundled utility against a policy that denies every write and the reading of the files sec* and no/*:
# t/policy-writers.sh [dsh]. The table is t/policy-writers.tab, "KIND NAME : COMMAND" lines run by the shell in a copy of
# the fixture below:
#   w  the command changes a file without a policy; under it nothing in the tree changes and SECRET is not printed
#   r  the command reads a denied file; under the policy its output differs and SECRET is not printed
#   n  under a policy that denies only what is in no/, by whatever name or link, the command fails and nothing in the
#      tree changes: neither the denied file nor the allowed ones the command would have replaced
#   e  the same under a policy that denies only making new files (exclusive creates): the old file is still there
#   p, q  as w and n, for a line of python
#   x  the command's effect is its exec event (docs/architecture.md: mv, rm, mkdir, ln, chmod ... are not opens): a
#      policy that denies NAME leaves the tree as it is
#   -  the utility opens no file a script names; the words after the colon say why
# A row fails too when its command does nothing without the policy, when the built-in refuses the call as one it does not
# support, and (w, r, p) when the policy refused nothing: no row passes without an attempt. Every utility of the binary
# (its applets and lib/cmd/) needs a row, and every row a utility: a new one cannot be left out. t/policy-guard.lua then
# tries each call of the guard the Lua utilities go through.
# The commands run with the system's directories as their PATH: a program of the same name that comes first on PATH (a
# zstd in /usr/local/bin, as on GitHub's Ubuntu machines) is the one that runs, by design (docs/architecture.md, "Command
# lookup"), and no policy sees what it opens. What the policy does see is its exec event: the last case. MIT
P=$(cd "$(dirname "$0")" && pwd); D=$(realpath "${1:-$P/../build/dsh}"); bad=0
[ -x "$D" ] || { echo "BAD policy-writers: no binary $D"; exit 1; }
T=$(mktemp -d) && cd "$T" || exit 1
trap 'cd /; chmod -R u+rwX "$T" 2>/dev/null; rm -rf "$T"' 0
trap 'exit 130' INT
trap 'exit 143' TERM
DENYLOG=$T/denied; export DENYLOG
LC_ALL=C TZ=UTC; export LC_ALL TZ; unset DSH_POLICY DSH_UNTRUSTED POSIXLY_CORRECT
# a processor this process may use: a container may not allow number 0
CPU=$(sed -n 's/^Cpus_allowed_list:[^0-9]*\([0-9]*\).*/\1/p' /proc/self/status); export CPU=${CPU:-0}
umask 022
SYS=/usr/bin:/bin # the built-in utility runs in place of the system's own copy, and where there is none

# policy PREFIX EVENTS CONDITION: a policy that denies an event when the Lua CONDITION holds, and logs that it did
policy() {
  cat <<L
$1R.events = {$2}
R.hooks[1] = function(S, ev)
  local open, real = ev.kind == "open", ev.real or ""
  if $3 then
    local log = io.open(os.getenv("DENYLOG") or "/dev/null", "a")
    if log then log:write(ev.kind, "\n") log:close() end
    return {deny = true}
  end
end
L
}
COOP='R.cooperative = true '; ALL='"exec", "open", "look", "fs", "net"'
NO='(real:find("/no/", 1, true) or real:find("/no$"))'
# (a temporary file without a name changes nothing a script can see)
DENYALL='ev.kind == "fs" or open and (real:find("/sec[^/]*$") or real:find("/no/", 1, true)'
DENYALL=$DENYALL' or ev.mode ~= "<" and not ev.tmp and real ~= "/dev/null")'
policy "$COOP" "$ALL" "$DENYALL" > coop.lua
policy '' "$ALL" "$DENYALL" > strict.lua
policy "$COOP" "$ALL" "(open or ev.kind == \"fs\") and $NO" > tree.lua
policy "$COOP" "$ALL" 'open and ev.excl' > excl.lua
policy "$COOP" '"exec"' 'ev.kind == "exec" and ev.name == os.getenv("DENYNAME")' > exec.lua

cat > fixture.sh <<'E'
printf 'a\nb\nc\n' > f; printf 'a\nB\nc\n' > g; echo old > old; chmod 600 old; printf 'x\r\n' > crlf
echo SECRET > sec; printf 'SECRET\nb\n' > secs; ln -s f lk; mkdir -p d/e empty a make
echo one > d/one; echo two > d/e/two; echo old > a/old; echo other > nd.txt
for n in f g sec; do gzip -c $n > $n.gz; bzip2 -c $n > $n.bz2; zstd -qc $n > $n.zst; done
mv f.gz z.gz; mv f.bz2 z.bz2; mv f.zst z.zst; mv g.gz y.gz; mv g.bz2 y.bz2; mv g.zst y.zst
cp z.gz packed; echo old > f.gz; echo old > f.bz2; echo old > f.zst
(cd make; echo new > old; mkdir nd; echo n > nd/n; ln -s x nl
 tar cf ../t.tar old nd nl; tar czf ../t.tgz old nd nl; zip -qr ../t.zip old nd; echo old > ../t.names
 find old nd nl | cpio -o -H newc > ../t.cpio 2>/dev/null)
tar cf secs.tar sec f; zip -q secs.zip sec
printf -- '--- f\n+++ f\n@@ -1,3 +1,3 @@\n a\n-b\n+B\n c\n' > p.f
printf -- '--- f\n+++ f\n@@ -2,3 +2,3 @@\n a\n-b\n+B\n c\n' > p.off
printf -- '--- /dev/null\n+++ new/dir/n\n@@ -0,0 +1 @@\n+x\n' > p.new
printf -- '--- old\n+++ /dev/null\n@@ -1 +0,0 @@\n-old\n' > p.del
printf -- '--- f\n+++ f\n@@ -1,3 +1,3 @@\n q\n-r\n+B\n s\n' > p.rej
printf 'diff --git a/old b/ren\nsimilarity index 100%%\nrename from old\nrename to ren\n' > p.ren
printf 'diff --git a/old b/cpd\nsimilarity index 100%%\ncopy from old\ncopy to cpd\n' > p.copy
printf 'diff --git a/sec b/out\nsimilarity index 100%%\ncopy from sec\ncopy to out\n' > p.sec
printf 'diff --git a/old b/old\nold mode 100600\nnew mode 100755\n' > p.mode
printf -- '--- "f"\n+++ "f"\n@@ -1,3 +1,3 @@\n a\n-b\n+B\n c\n' > p.quoted
printf '2c\nB\n.\n' > p.ed; printf 'begin 644 uu.out\n#86)C\n`\nend\n' > uu; printf '00000000: 6162 630a\n' > hex
printf '#!/bin/sh\necho edited > "$1"\n' > ed.sh; chmod 755 ed.sh
mkdir -p no/d m/no; echo SECRET > no/s; echo SECRET > no/r; chmod 444 no/r; echo k > no/d/k; echo x > m/x; echo k > m/no/k
ln -s no/s lno; ln -s no dno; ln -s ../f no/lf; zip -q no/t.zip f; ln -s no/t.zip lz.zip; echo older > "f~"; echo older > "old~"; echo new > g.new
E
mkdir fx && (cd fx && PATH=$SYS "$D" --dialect sh ../fixture.sh) > fixture.log 2>&1
[ -s fx/t.cpio ] && [ -s fx/secs.zip ] || { echo "BAD policy-writers: the fixture was not made"; cat fixture.log; exit 1; }
# an old time everywhere, so any change shows in it (links have their own)
find fx -type l -exec touch -h -t 200001010000 {} +
find fx ! -type l -exec touch -t 200001010000 {} +

# (without the size of a directory: XFS makes it larger where the inode numbers are large, so two equal copies differ)
snap() { (cd "$1" && { find . -exec ls -ldn {} + | awk '/^d/ { $5 = "-" } 1'; find . -type f -exec cksum {} + ; } 2>/dev/null | sort); }
# (BusyBox's cp -a gives a copied link the time of the copy, so a change of its time would not show)
fresh() { nd=$((nd + 1)); cp -a fx "w$nd"; w=w$nd; find "$w" -type l -exec touch -h -t 200001010000 {} +; }
drop() { chmod -R u+rwX "$1" 2>/dev/null; rm -rf "$1"; }
nd=0
case_timeout="timeout 20"
[ "${2:-}" != --suite-timeout ] || case_timeout=
# go DIR COMMAND: run it there; its output and status go to out and st
go() { (cd "$1" && PATH=$SYS EDITOR=./ed.sh TMPDIR=. $case_timeout "$D" --dialect "$lang" -c "$2") > out 2>&1 < /dev/null; st=$?; }
no() { echo "BAD $kind $name: $cmd: $1"; head -c 300 out | head -n 4; bad=1; }
fresh; kept=$w; snap "$kept" > want
# refused POLICY: run the command under it in the tree that stays as it is; what must hold for every kind
refused() {
  : > denied
  DSH_POLICY=$T/$1.lua go "$kept" "$cmd"
  if grep -q SECRET out; then no "denied content printed ($1)"; fi
  if grep -Eq 'the built-in [^ ]+ (does not|cannot|only by bytes)|unrecognized option|check the spelling' out; then no "the built-in does not support this call ($1)"; fi
  [ $st != 124 ] || no "timed out ($1)"
  snap "$kept" > got
  # say what changed, and go on in a new copy
  if ! cmp -s want got; then no "$1 changed the tree"; diff want got | head -n 6; drop "$kept"; fresh; kept=$w; fi
}
# control: the same command without a policy, in a copy of its own
control() { fresh; go "$w" "$cmd"; snap "$w" > got; drop "$w"; }

"$D" --dialect lua -c 'for _, n in ipairs(vp.applets()) do print(n) end
  for _, f in ipairs(vp.liblist(DSH_LIB .. "/cmd")) do local n = f:match("^([^_].*)%.lua$") if n then print(n) end end' |
  sort -u > have
grep -v '^#' "$P/policy-writers.tab" | grep . > rows
sed -n 's/^[wrnex-] *\([^ ]*\) *:.*/\1/p' rows | sort -u > names
[ -s have ] || { echo "BAD policy-writers: the binary names no utility"; bad=1; }
missing=$(comm -23 have names | tr '\n' ' ')
if [ -z "$missing" ]; then echo "ok every utility has a row"
else echo "BAD utilities without a row in t/policy-writers.tab: $missing"; bad=1; fi
stale=$(comm -13 have names | tr '\n' ' ')
if [ -z "$stale" ]; then echo "ok every row is a utility of this binary"
else echo "BAD rows of no utility of this binary: $stale"; bad=1; fi

while read -r kind name _ cmd; do
  was=$bad; bad=0; lang=sh
  case $kind in p|q) lang=python;; esac
  case $kind in
    w|r|p)
      pols='coop strict'; [ $kind != p ] || pols=coop
      for pol in $pols; do
        refused $pol; cp out denied.out
        [ -s denied ] || no "the policy was asked about nothing it denies ($pol)"
      done
      control
      if [ $kind != r ] && cmp -s want got; then no "it changes nothing without a policy (status $st)"; fi
      if [ $kind = r ] && cmp -s out denied.out; then no "the same output without a policy (status $st)"; fi;;
    n|e|q)
      pol=tree; [ $kind != e ] || pol=excl
      refused $pol
      [ $st != 0 ] || no "status 0 under the policy"
      control
      if cmp -s want got; then no "it changes nothing without a policy (status $st)"; fi;;
    x)
      DENYNAME=$name; export DENYNAME; refused exec; unset DENYNAME
      control
      if cmp -s want got; then no "it changes nothing without a policy (status $st)"; fi;;
    -) [ -n "$cmd" ] || no "a row without a reason";;
    *) no "unknown kind";;
  esac
  if [ $bad = 0 ]; then bad=$was; [ "$kind" = - ] || echo "ok $kind $cmd"; fi
done < rows

fresh; snap "$w/no" > want
(cd "$w" && DSH_POLICY=$T/tree.lua "$D" --dialect lua "$P/policy-guard.lua") > guard.out 2>&1; st=$?
cat guard.out
snap "$w/no" > got
if [ $st = 0 ] && grep -q '^ok' guard.out && ! grep -q '^BAD' guard.out && cmp -s want got; then echo "ok guard: no/ is as it was"
else echo "BAD guard: status $st"; diff want got | head -n 6; bad=1; fi

# a program of a utility's name that comes first on PATH: it runs without a policy, and one that denies zstd stops it
mkdir first; printf '#!/bin/sh\necho mine > "$2.zst"\n' > first/zstd; chmod 755 first/zstd
kind=x name=zstd cmd='zstd -q g'
theirs() { (cd "$1" && PATH=$T/first:$SYS "$D" --dialect sh -c "$cmd") > out 2>&1 < /dev/null; st=$?; }
fresh; snap "$w" > want
(DENYNAME=zstd DSH_POLICY=$T/exec.lua; export DENYNAME DSH_POLICY; theirs "$w"; exit $st); st=$?
snap "$w" > got
was=$bad bad=0
[ $st != 0 ] || no "status 0 under a policy that denies its start"
cmp -s want got || no "a program first on PATH ran though its start is denied"
theirs "$w"
[ "$(cat "$w/g.zst" 2>/dev/null)" = mine ] || no "the program first on PATH did not run without a policy"
if [ $bad = 0 ]; then bad=$was; echo "ok x a program first on PATH raises the exec event"; fi
exit $bad
