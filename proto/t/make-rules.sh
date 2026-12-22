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
