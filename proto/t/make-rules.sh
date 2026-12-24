# SPDX-License-Identifier: MIT
# Exercise prerequisite ordering with observable expansion and recipe effects.
set -eu
binary=$(realpath "${1:-build/dsh}")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
make=./dialectsh-make
ln -s "$binary" "$make"
unset MAKEFLAGS GNUMAKEFLAGS MAKEFILES MAKE_TMPDIR MAKE_RESTARTS
check() {
  "$make" -rR -f Makefile "$1" > actual
  diff -u expected actual
}

cat > Makefile <<'MAKE'
.SECONDEXPANSION:
job: first | stage
job: later
j%b: direct ; @echo built $^
first stage later direct: ; @echo $@
MAKE
cat > expected <<'OUT'
direct
first
stage
later
built direct first later
OUT
check job

cat > Makefile <<'MAKE'
.SECONDEXPANSION:
first second &: common $$(info visiting $$@) ; @echo pair $@
second: extra
common extra: ; @echo $@
MAKE
cat > expected <<'OUT'
visiting first
common
visiting second
extra
pair first
OUT
check first

cat > Makefile <<'MAKE'
.SECONDEXPANSION:
unit.log:: %.log: $$(info opening $$*) ; @echo first
unit.log:: %.log: $$(info closing $$*) ; @echo second
MAKE
cat > expected <<'OUT'
opening unit
first
closing unit
second
OUT
check unit.log

cat > Makefile <<'MAKE'
.SECONDEXPANSION:
%.done: %.absent $$(error unreachable) ; @echo wrong
%.done: %.mid $$(info choosing $$@) ; @echo build $@
%.mid: $$(info choosing $$@) ; @echo build $@
MAKE
cat > expected <<'OUT'
choosing pack.mid
choosing pack.done
build pack.mid
build pack.done
OUT
check pack.done

cat > Makefile <<'MAKE'
before := left  \
    right
include options.mk
after := left  \
    right
define multiple
left\
\
right
endef
define list
$(foreach
  item,foo bar,$(item))
endef
show: ; @echo '$(before)|$(after)|$(multiple)|$(list)'
MAKE
echo '.POSIX:' > options.mk
echo 'left right|left   right|left  right|foo bar' > expected
check show

cat > Makefile <<'MAKE'
missing := $(shell ./missing-program)
show: ; @echo status=$(.SHELLSTATUS)
MAKE
echo 'status=127' > expected
check show 2>errors
grep -F 'missing-program: No such file or directory' errors >/dev/null

# An explicit stop-on-error flag outranks a file's keep-going request
# in both the current make and a recursive child.
cat > Makefile <<'MAKE'
MAKEFLAGS += -k
MAKEOVERRIDES =
all: ; @echo '[$(MAKEFLAGS)]'; $(MAKE) child
child: ; @echo '[$(MAKEFLAGS)]'
MAKE
cat > expected <<'OUT'
[rRS -j1 -Onone --no-print-directory]
[rRS -j1 -Onone --no-print-directory]
OUT
"$make" -rR -S -j1 --output-sync=none --no-print-directory VAR=1 > actual
diff -u expected actual
# A rule introduced too late should name the recipe only when the
# eval came from a recipe. Deferred prerequisites lack that location.
cat > Makefile <<'MAKE'
.SECONDEXPANSION:
direct: ; $(eval forbidden: new)
rule = forbidden: new
deferred: $$(eval $$(rule))
MAKE
for goal in direct deferred; do
  status=0
  "$make" -f Makefile "$goal" 2>errors || status=$?
  test "$status" = 2
  prefix=dialectsh-make
  if test "$goal" = direct; then prefix=Makefile:2; fi
  grep -Fx "$prefix: *** prerequisites cannot be defined in recipes.  Stop." errors >/dev/null
done
# An ar header with an empty member. No compiler or archiver is needed.
{
  printf '!<arch>\n'
  for name in beta.o alpha.o; do
    printf '%-16s%-12s%-6s%-6s%-8s%-10s`\n' "$name/" 1 0 0 100644 0
  done
} > lib.a
cat > Makefile <<'MAKE'
all: lib.a(*.o) ; @echo "$^"
other: next.a(one.o two.o) ; @echo "$+"
(%): % ; @echo "$@ $% $* $<"
MAKE
echo 'alpha.o beta.o' >expected
check all
touch one.o two.o
cat >expected <<'OUT'
next.a one.o one.o one.o
next.a two.o two.o two.o
one.o two.o
OUT
check other
# Cleanup prints short and long names in file table order.
cat > Makefile <<'MAKE'
intermediates = abc.o bar-01 long-object-name.tmp original.b z a x y b
.INTERMEDIATE: $(intermediates)
check: $(intermediates)
$(intermediates): ; @touch $@
MAKE
echo 'rm y long-object-name.tmp a b abc.o original.b z x bar-01' > expected
check check
test ! -e abc.o
test ! -e long-object-name.tmp
# A missing first makefile must not leak the copy of the second.
mkdir tmp
status=0
TMPDIR=$PWD/tmp "$make" -f missing.mk -f- </dev/null 2>errors || status=$?
test "$status" = 2
test -z "$(ls -A tmp)"
# Reading a directory fails on Linux and must not be mistaken for EOF.
status=0
TMPDIR=$PWD/tmp "$make" -f- <. 2>errors || status=$?
test "$status" = 2
grep -F 'cannot store makefile from stdin' errors >/dev/null
test -z "$(ls -A tmp)"
# Only a genuine restart may claim the temporary file for cleanup.
echo 'all:' > caller.mk
status=0
"$make" --temp-stdin=caller.mk -f- </dev/null 2>errors || status=$?
test "$status" = 2
test -f caller.mk
# Preserve both stdin and a goal after -- when a makefile is rebuilt.
MAKE_TMPDIR=$PWD/tmp TMPDIR=$PWD/absent "$make" -f - -- final > actual <<'MAKE'
include refreshed.mk
refreshed.mk: ; @echo FROM_INCLUDE=ok > $@
final: ; @echo $(FROM_INCLUDE) $(MAKE_RESTARTS)
MAKE
echo 'ok 1' > expected
diff -u expected actual
test -z "$(ls -A tmp)"
# Replacing the copy does not give make ownership of the new file.
TMPDIR=$PWD/tmp "$make" -f - <<'MAKE'
all: ; @echo kept > replacement && mv replacement "$(firstword $(MAKEFILE_LIST))"
MAKE
test "$(cat tmp/Gm*)" = kept
echo "ok make rules"

# A touch that fails is a failed recipe, also with -i: what depends on it is not touched (GNU make).
cat > touch.mk <<'MAKE'
all: out other
out: absent/part ; echo x > $@
absent/part: ; echo x
other: ; echo x > $@
MAKE
for flags in -t -ti -tk '-tk -j3'; do
  status=0
  # shellcheck disable=SC2086
  "$make" $flags -f touch.mk > actual 2>errors || status=$?
  test "$status" = 2
  grep -F "absent/part': No such file or directory" errors >/dev/null
  test ! -e out
  case $flags in
    *k*) test -f other ;;
    *) test ! -e other ;;
  esac
done
"$make" -t -f touch.mk other >/dev/null
printf -- '-d: ; echo x\n' > dash.mk
"$make" -t -f dash.mk -- -d >/dev/null
test -f ./-d
printf 'l.a(m): ; echo x\n' > member.mk
status=0
"$make" -t -f member.mk 'l.a(m)' >/dev/null 2>errors || status=$?
test "$status" = 2
grep -F "touch: Archive 'l.a' does not exist" errors >/dev/null
printf '!<arch>\n%-16s%-12s%-6s%-6s%-8s%-10s`\nhi' m/ 0 0 0 100644 2 > l.a
"$make" -t -f member.mk 'l.a(m)' >/dev/null
"$make" -q -f member.mk 'l.a(m)'
test "$(wc -c < l.a)" = 70
test ! -e 'l.a(m)'
# -t leaves alone what a recipe of + lines only has made or not, and keeps the intermediate files it touched.
cat > plus.mk <<'MAKE'
all: x.c3 ran
%.c2: %.c1 ; +@echo two; cp $< $@
%.c3: %.c2 ; @cp $< $@
ran: ; +@echo ran
MAKE
echo 1 > x.c1
"$make" -t -f plus.mk > actual
printf 'two\ntouch x.c3\nran\n' > expected
diff -u expected actual
test "$(cat x.c2)" = 1
test -f x.c3
test ! -e ran
# It looks for the + in the makefile's own line: one that a variable brings does not run under -t, as with GNU make.
printf 'run = +@echo ran\nv: ; $(run)\nw: ; +$(run)\nx: ; $(run)\n\t+@echo own\n' > value.mk
"$make" -t -f value.mk v w x > actual
printf 'touch v\nran\nran\nown\n' > expected
diff -u expected actual
test -f v
test ! -e w
test ! -e x
echo "ok make -t fails with its touch"

# A shell starts background commands with INT and QUIT ignored, and whoever runs this may ignore HUP or TERM: env undoes
# that. Without such an env the signals that would be ignored are not tested.
default='env --default-signal=HUP,INT,QUIT,PIPE,TERM'
signals='TERM:143 HUP:129 INT:130 QUIT:131'
closed=141 # the status of a build whose reader has gone
int=yes    # whether a make that this shell waits for gets INT
if ! $default true 2>/dev/null; then
  default='' signals=
  ignored=$(sh -c 'while read -r name value; do case $name in SigIgn:) echo "$value" ;; esac; done </proc/self/status')
  if test "$((0x$ignored & 0x4000))" = 0; then signals=TERM:143; fi
  if test "$((0x$ignored & 1))" = 0; then signals="$signals HUP:129"; fi
  if test "$((0x$ignored & 0x1000))" != 0; then closed=1; fi
  if test "$((0x$ignored & 2))" != 0; then int=; fi
  echo "skip make-rules: signals ignored from the start, which the env of this machine cannot undo (sent:" \
    "$(echo "$signals" | sed 's/:[0-9]*//g'))"
fi
# A line that a signal ends leaves no target; one that only fails does (without .DELETE_ON_ERROR).
printf 'part: ; echo half > $@; kill -TERM $$$$\nfails: ; echo half > $@; exit 143\n' > killed.mk
for jobs in -j1 -j2; do
  status=0
  $default "$make" $jobs -k -f killed.mk part fails > actual 2>errors || status=$?
  test "$status" = 2
  grep -F "*** Deleting file 'part'" errors >/dev/null
  test ! -e part
  test -f fails
done
echo "ok make deletes the target of a killed line"

# interrupt SIGNAL COMMAND...: sends it once the recipe has made the file "ready" -> the status in $status.
interrupt() {
  signal=$1
  shift
  test ! -e ready || mv ready was-ready
  $default "$@" > "${out:-actual}" 2>errors &
  pid=$!
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    test -e ready && break
    sleep 0.2
  done
  sleep 0.1
  kill -"$signal" "$pid"
  status=0
  wait "$pid" 2>/dev/null || status=$?
}
ulimit -c 0
# (what a make keeps in TMPDIR is gone when it ends: seen at the end of the file)
mkdir notes
TMPDIR=$work/notes
export TMPDIR
cat > stop.mk <<'MAKE'
.PRECIOUS: precious %.keep
.PHONY: phony
wait = : > ready; sleep 2; echo more >> $@
single kept precious phony: ; @echo half > $@; $(wait)
unchanged: ; @$(wait)
changed: ; @echo half >> $@; $(wait)
%.keep: ; @echo half > $@; $(wait)
one two three &: ; @echo half > one; echo half > three; $(wait)
twice:: ; @echo half > $@
twice:: ; @$(wait)
busy: ; @: > ready; while :; do echo half >> $@; done
all: ja jb jc jd
ja jb: ; @echo half > $@; sleep 2; echo more >> $@
jc: ; @echo half > $@; sleep 0.3; $(wait)
jd: ; @echo whole > $@
outer: ; @echo half > $@; $(MAKE) -f stop.mk inner; echo more >> $@
inner: ; @echo half > $@; $(wait)
%.fin: %.mid ; @echo half > $@; $(wait)
%.mid: %.src ; @echo mid > $@
MAKE
for pair in $signals; do
  for jobs in -j1 -j4; do
    interrupt "${pair%:*}" "$make" $jobs -f stop.mk single
    test "$status" = "${pair#*:}"
    grep -F "*** Deleting file 'single'" errors >/dev/null
    test ! -e single
  done
done
interrupt TERM "$make" -f stop.mk twice
grep -F "*** Deleting file 'twice'" errors >/dev/null
test ! -e twice
# (every job is ended before its target is deleted)
for jobs in -j1 -j2; do
  interrupt TERM "$make" $jobs -f stop.mk busy
  test "$status" = 143
  test ! -e busy
done
interrupt TERM "$make" -f stop.mk precious
test "$(cat precious)" = half
interrupt TERM "$make" -f stop.mk phony
test "$(cat phony)" = half
interrupt TERM "$make" -f stop.mk a.keep
test "$(cat a.keep)" = half
echo old > unchanged
echo old > changed
echo old > two
touch -d '2020-01-01 00:00:00' unchanged changed two
interrupt TERM "$make" -B -f stop.mk unchanged
test "$status" = 143
test "$(cat unchanged)" = old
interrupt TERM "$make" -B -f stop.mk changed
test ! -e changed
interrupt TERM "$make" -B -f stop.mk one
test ! -e one
test ! -e three
test "$(cat two)" = old
interrupt TERM "$make" -j4 -f stop.mk all
test "$status" = 143
test "$(cat jd)" = whole
for name in ja jb jc; do grep -F "*** Deleting file '$name'" errors >/dev/null; done
echo > x.src
interrupt TERM "$make" -f stop.mk x.fin
grep -F "*** Deleting intermediate file 'x.mid'" errors >/dev/null
for jobs in -j1 -j3; do
  interrupt TERM "$make" $jobs -f stop.mk outer
  test "$status" = 143
  grep -F "[1]: *** Deleting file 'inner'" errors >/dev/null
  grep -F "*** Deleting file 'outer'" errors >/dev/null
done
# signals close after one another: the clean-up that the first one begins is not cut short
for _ in 1 2 3 4 5 6; do
  test ! -e ready || mv ready was-ready
  $default "$make" -j4 -f stop.mk all > actual 2>errors &
  pid=$!
  until test -e ready; do sleep 0.05; done
  kill -TERM "$pid"
  kill -HUP "$pid" 2>/dev/null || :
  kill -TERM "$pid" 2>/dev/null || :
  wait "$pid" 2>/dev/null || :
  for name in ja jb jc; do test ! -e "$name"; done
done
# the recipes have ended: none of them writes its target again
sleep 2
for name in single changed one three ja jb jc x.fin x.mid outer inner; do test ! -e "$name"; done
interrupt HUP sh -c 'trap "" HUP; exec "$@"' sh "$make" -f stop.mk single
test "$status" = 0
test "$(tr '\n' . < single)" = half.more.
test -z "$(ls notes)"
echo "ok an interrupted make deletes its unfinished targets"

# It gives the job server above it back the tokens of the jobs that it ends; none is left out, none is given twice.
mkfifo tokens
exec 9<>tokens
printf abc >&9
for signal in TERM HUP INT TERM; do
  case " $signals " in *" $signal:"*) ;; *) continue ;; esac # (ignored from the start)
  for goals in all 'all busy'; do
    # shellcheck disable=SC2086
    MAKEFLAGS=" -j4 --jobserver-auth=fifo:$work/tokens" interrupt "$signal" "$make" -f stop.mk $goals
    grep -F "*** Deleting file 'ja'" errors >/dev/null
    grep -F "*** Deleting file 'jb'" errors >/dev/null
    echo >&9
    read -r left <&9
    test "${#left}" = 3
    printf %s "$left" >&9
  done
done
exec 9>&-
echo "ok an interrupted make gives its job tokens back"

# A signal between two lines of a recipe, here as make waits to print the second, is none of its failures.
long=$(printf '%070000d' 0)
cat > between.mk <<MAKE
all: a b
a:
	@echo half > a; : > ready
	: $long
	@echo rest >> a
b: ; @sleep 3
MAKE
mkfifo slow
for flags in -j2 '-j4 -k'; do
  sleep 2 < slow &
  # shellcheck disable=SC2086
  out=slow interrupt TERM "$make" $flags -f between.mk
  test "$status" = 143
  grep -F "*** Deleting file 'a'" errors >/dev/null
  test ! -e a
done
echo "ok a signal between the lines of a recipe"

ninja=./dialectsh-ninja
ln -s "$binary" "$ninja"
cat > build.ninja <<'NINJA'
rule write
  command = echo half > $out; : > ready; sleep 2; echo more >> $out
rule wait
  command = sleep 2; echo more >> $out
rule busy
  command = : > ready; while :; do echo half >> $out; done
build nc: busy
build na: write
build nb: wait
NINJA
echo old > nb
interrupt TERM "$ninja" -j2 na nb
test "$status" = 130
grep -F 'ninja: build stopped: interrupted by user.' actual >/dev/null
test ! -e na
test "$(cat nb)" = old
interrupt TERM "$ninja" nc
test ! -e nc
# (timeout sends INT to the group, like a terminal: a command that ignores it does not hide it)
printf 'all: ia ib\nia ib: ; @trap "" INT; echo half > $@; sleep 3; echo more >> $@\n' > ignore.mk
printf 'rule r\n  command = trap "" INT; echo half > $out; sleep 3; echo more >> $out\nbuild ic: r\n' > ignore.ninja
if test -n "$int"; then $default timeout -s INT 1 "$make" -j2 -f ignore.mk 2>/dev/null || :; fi
$default timeout -s INT 1 "$ninja" -f ignore.ninja >/dev/null || :
sleep 0.5
for name in ia ib ic; do test ! -e "$name"; done
# ninja takes the signals also when they were ignored as it started
for signal in HUP INT TERM; do
  interrupt "$signal" sh -c 'trap "" HUP INT TERM; exec "$@"' sh "$ninja" na
  test "$status" = 130
  test ! -e na
done
test -z "$(ls notes)"
echo "ok an interrupted ninja deletes its unfinished outputs"

# just takes them too, QUIT as well
ln -s "$binary" dialectsh-just
printf 'wait:\n  @: > ready; sleep 2\n  @echo more\n' > justfile
for pair in HUP:129 INT:130 QUIT:131 TERM:143; do
  interrupt "${pair%:*}" sh -c 'trap "" HUP INT QUIT TERM; exec "$@"' sh ./dialectsh-just wait
  test "$status" = "${pair#*:}"
  test ! -s actual
done
echo "ok just ends by a signal that was ignored as it started"

# What cannot be printed does not stop a build, and is told at its end; a closed pipe ends it by its signal.
printf 'all: la lb\nla lb: ; echo x > $@\n' > lost.mk
printf 'rule r\n  command = echo x > $out\nbuild lc: r\nbuild ld: r lc\nbuild le: r ld\n' > lost.ninja
if [ -c /dev/full ]; then
  status=0
  "$make" -f lost.mk >/dev/full 2>errors || status=$?
  test "$status" = 1
  test -f lb
  test "$(cat errors)" = 'dialectsh-make: write error: No space left on device'
  status=0
  "$ninja" -f lost.ninja >/dev/full 2>errors || status=$?
  test "$status" = 1
  test -f le
  test "$(cat errors)" = 'ninja: write error: No space left on device'
fi
mv la was-la
mv lc was-lc
for command in "$make -B -f lost.mk" "$ninja -f lost.ninja"; do
  "$binary" --dialect bash -c 'trap "" PIPE; { sleep 0.2; '"$command"'; } 2>/dev/null | true; echo ${PIPESTATUS[0]}' > actual
  test "$(cat actual)" = 1
done
rm -f lc
$default "$binary" --dialect bash -c '{ sleep 0.2; '"$ninja -f lost.ninja"'; } 2>/dev/null | true; echo ${PIPESTATUS[0]}' > actual
test "$(cat actual)" = "$closed"
echo "ok make and ninja tell a lost line and go on"
