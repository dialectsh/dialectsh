#!/bin/sh
# SPDX-License-Identifier: MIT
# t/fuzz/run.sh - fuzz harnesses for the memory-unsafe C that dialectsh runs on untrusted bytes (spec/06),
# built with AddressSanitizer and UBSan. MIT
# usage: sh t/fuzz/run.sh [fuzz|replay|build] [TARGET...]       (from anywhere; it works in proto/)
#   fuzz    (default) build, then fuzz each TARGET for FUZZ_SECONDS (60) from t/fuzz/corpus/TARGET, FUZZ_JOBS at a
#           time (1). New inputs go to build/fuzz/out/TARGET; a crash or timeout ends that target's run, its input in
#           build/fuzz/art/TARGET (crash-* or timeout-*), and the line says "bad"
#   replay  build, then run every corpus input once: one line per target, "ok fuzz-replay TARGET" or "bad ...";
#           t/suites.sh runs this (seconds once built; the first build takes minutes)
#   build   only build
#   min TARGET FILE   minimise a crashing input of TARGET into FILE.min
# TARGETS: zlib zstd pcre2 sqlite http (the libraries, driven through dialectsh's own modules or options) and tar
# cpio bzcat xzcat awk (the C utilities, linked from a V=-fuzz build of dialectsh: build-fuzz/), and dialectsh's
# own C: usand (core/mod_usand.c, level-3 Lua's bridge, with t/usand's stub runtime), pmatch (core/pmatch.c), tz
# (core/tz.c) and regex (third_party/freebsd-regex as core/rxport.h adapts it). Default: all.
# The compiler: gcc (FUZZ_CC) with t/fuzz/driver.c, or clang, which makes libFuzzer targets (-fsanitize=fuzzer);
# without a compiler or ASan every target prints "skip". The utilities and awk run inside bwrap (read-only root,
# private /tmp, no network, own pid namespace) and cannot execve; without bwrap they are skipped unless
# FUZZ_NOSANDBOX=1. Limits: ulimit -u 9000, no ulimit -v (ASan's shadow needs the address space): ASan's
# hard_rss_limit_mb, FUZZ_RSS_MB (2048), stands in for it.
cd "$(dirname "$0")/../.." || exit 2
P=$PWD
T=../third_party
H=$P/build/fuzz
F=$P/t/fuzz
mode=fuzz
case $1 in
  fuzz|replay|build|min) mode=$1; shift;;
esac
ALL="zlib zstd pcre2 sqlite http tar cpio bzcat xzcat awk usand pmatch tz regex"
TG=${*:-$ALL}
[ $mode = min ] && TG=$1
{ ulimit -u 9000 || ulimit -p 9000; } 2>/dev/null
ulimit -c 0
NJ=$(nproc 2>/dev/null || echo 4)
NJ=$((NJ / 2))
[ $NJ -ge 1 ] || NJ=1
skipall() {
  for t in $TG; do
    echo "skip fuzz-$mode $t: $1"
  done
  exit 0
}
CC=${FUZZ_CC:-}
[ -n "$CC" ] ||
  { command -v gcc >/dev/null 2>&1 && CC=gcc; } ||
  { command -v clang >/dev/null 2>&1 && CC=clang; } ||
  skipall "no C compiler"
case $($CC --version 2>/dev/null | head -1) in
  *clang*) LF=1;;
  *) LF=0;;
esac
SAN="-O1 -g -fno-omit-frame-pointer -fsanitize=address,undefined -fno-sanitize-recover=all"
NB="-fno-builtin-memcmp -fno-builtin-strcmp -fno-builtin-strncmp -fno-builtin-strcasecmp"
NB="$NB -fno-builtin-strncasecmp -fno-builtin-strstr -fno-builtin-memmem"
if [ $LF = 1 ]; then
  COV="-fsanitize=fuzzer-no-link $NB"
  LINK="-fsanitize=fuzzer,address,undefined"
  H=$H-lf
  V=-fuzzlf
else
  COV="-fsanitize-coverage=trace-pc,trace-cmp $NB"
  LINK="-fsanitize=address,undefined"
  V=-fuzz
fi
O=$H/o
mkdir -p $O || exit 2
echo 'int main(void) { return 0; }' > $H/probe.c
$CC $SAN -c $H/probe.c -o $H/probe.o 2>/dev/null && $CC $SAN $H/probe.o -o $H/probe 2>/dev/null ||
  [ $LF = 1 ] || skipall "$CC cannot build with ASan and UBSan"
# flags changed: every object again
echo "$CC $SAN $COV" > $H/flags.new
cmp -s $H/flags.new $H/flags || { rm -rf $O; mkdir -p $O; cp $H/flags.new $H/flags; }
rm -f $H/flags.new

# cc OUT SRC FLAGS...: compile when OUT is missing, or older than SRC or than a header it included (the compiler's
# -MMD list beside it, OUT.d; an object without one is compiled again)
stale() {
  [ -f "$1" ] && [ "$1" -nt "$2" ] && [ -f "${1%.o}.d" ] || return 0
  for h in $(sed -e 's/^[^:]*://' -e 's/\\$//' "${1%.o}.d"); do
    [ "$h" -nt "$1" ] && return 0
  done
  return 1
}
n=0
cc() {
  o=$1 s=$2
  shift 2
  stale "$o" "$s" || return 0
  mkdir -p "${o%/*}"
  {
    $CC "$@" -MMD -MP -c "$s" -o "$o" 2>"$o.log" || {
      echo "fuzz: compiling $s failed:" >&2
      tail -5 "$o.log" >&2
      : > $H/failed
    }
  } &
  n=$((n + 1))
  [ $((n % NJ)) != 0 ] || wait
}
ok() {
  wait
  [ ! -e $H/failed ] || { rm -f $H/failed; return 1; }
}
LS=$T/lua-5.4.9/src
ZD=$T/zstd-1.5.7/lib
PC=$T/pcre2-10.45/src
MT=$T/mbedtls-3.6.8
CU=$T/curl-8.23.0
GL="-D_GNU_SOURCE -DDSH_ZSTD=1 -DDSH_SQLITE=1 -DDSH_HTTP=1 -DDSH_TLS=1 -DDSH_CHILD=1 -DDSH_EMBED=1"
GL="$GL -DHAVE_UNISTD_H -DHAVE_STDARG_H -Icore -I$LS -I$PC -I$T/zlib-1.3.1 -I$ZD -I$T/sqlite-3.54.1"
# the flags build.sh gives each library (SQLite's, curl's and mbedTLS's configuration as in the binary)
SQF="-DSQLITE_THREADSAFE=1 -DSQLITE_OMIT_LOAD_EXTENSION -DSQLITE_DQS=0 -DSQLITE_DEFAULT_MEMSTATUS=0"
SQF="$SQF -DSQLITE_OMIT_DEPRECATED -DSQLITE_OMIT_SHARED_CACHE -DSQLITE_USE_URI=0 -DSQLITE_TEMP_STORE=3"
MBF="-D_GNU_SOURCE -DMBEDTLS_CONFIG_FILE=<mbedtls_config.h> -DDSH_TLS=1 -Icore -I$MT/include -I$MT/library"
CUF="-D_GNU_SOURCE -DHAVE_CONFIG_H -DBUILDING_LIBCURL -DCURL_STATICLIB -DMBEDTLS_CONFIG_FILE=<mbedtls_config.h>"
CUF="$CUF -Icore -I$CU/include -I$CU/lib -I$MT/include -I$T/zlib-1.3.1 -I$ZD"
has() {
  case " $TG " in
    *" $1 "*) return 0;;
  esac
  return 1
}
lib() { has zlib || has zstd || has pcre2 || has sqlite || has usand; }
# the libraries and dialectsh's own C that the library and module harnesses link
build_libs() {
  if lib; then
    for f in $LS/l*.c; do
      case $f in
        */lua.c|*/luac.c) continue;;
      esac
      b=${f##*/}
      cc $O/lua/${b%.c}.o $f $SAN -w -DLUA_USE_POSIX -DLUAI_MAXCCALLS=4000
    done
    cc $O/fz_lua.o $F/fz_lua.c $SAN -Wall -I$LS -I$F -Icore
    cc $O/acct.o core/acct.c $SAN $COV -Wall -I$LS
  fi
  [ $LF = 1 ] || cc $O/driver.o $F/driver.c $SAN -Wall -Wno-unused-result
  if has zlib || has http; then
    for f in $T/zlib-1.3.1/*.c; do
      b=${f##*/}
      cc $O/z/${b%.c}.o $f $SAN $COV -w -DHAVE_UNISTD_H -DHAVE_STDARG_H
    done
  fi
  if has zstd || has http; then
    ZF="-w -DZSTD_DISABLE_ASM -DXXH_NAMESPACE=ZSTD_ -I$ZD -I$ZD/common"
    for f in $ZD/common/*.c $ZD/decompress/*.c; do
      b=${f##*/}
      cc $O/zs/${b%.c}.o $f $SAN $COV $ZF
    done
    for f in $ZD/compress/*.c; do
      b=${f##*/}
      cc $O/zs/${b%.c}.o $f $SAN $ZF
    done
  fi
  if has pcre2; then
    for f in $PC/pcre2_*.c; do
      b=${f##*/}
      case $b in
        pcre2_ucptables.c) continue;;
      esac
      cc $O/pcre/${b%.c}.o $f $SAN $COV -w -DHAVE_CONFIG_H -DPCRE2_CODE_UNIT_WIDTH=8 -I$PC
    done
  fi
  has sqlite && cc $O/sq/sqlite3.o $T/sqlite-3.54.1/sqlite3.c $SAN $COV -w $SQF
  if has http; then
    for f in $MT/library/*.c; do
      b=${f##*/}
      cc $O/mb/${b%.c}.o $f $SAN $COV -fsanitize-recover=nonnull-attribute -w -std=gnu11 $MBF
    done
    for f in $CU/lib/*.c $CU/lib/*/*.c; do
      o=${f#$CU/lib/}
      case $o in
        */*) o=${o%%/*}_${o#*/};;
      esac
      cc $O/cu/${o%.c}.o $f $SAN $COV -w -std=gnu11 $CUF
    done
  fi
  for m in gz gzc zstd pcre sqlite sqlite_cb; do
    cc $O/mod_$m.o core/mod_$m.c $SAN $COV -Wall -Wno-misleading-indentation -Wno-unused-result $GL
  done
}
# the harnesses of the libraries and of dialectsh's own C
build_harnesses() {
  for t in zlib zstd pcre2 sqlite; do
    has $t && cc $O/fuzz_$t.o $F/fuzz_$t.c $SAN $COV -Wall -I$LS -I$F
  done
  if has usand; then
    cc $O/mod_usand.o core/mod_usand.c $SAN $COV -w -I$LS
    cc $O/usand_stub.o t/usand/stub.c $SAN -w -DUSAND_ASAN -I$LS -Icore
    cc $O/fuzz_usand.o $F/fuzz_usand.c $SAN $COV -Wall -I$LS -I$F
  fi
  has pmatch && {
    cc $O/pmatch.o core/pmatch.c $SAN $COV -Wall
    cc $O/pmatch_cc.o core/pmatch_cc.c $SAN $COV -Wall
    cc $O/fuzz_pmatch.o $F/fuzz_pmatch.c $SAN $COV -Wall -Icore -I$F
  }
  # regex: a back-reference's budget a hundredth of the shell's and at most 2^12 states (a matcher's step is linear
  # in them; the shell's 2^20), the same paths in a time the sanitizers allow
  if has regex; then
    RXI=$T/freebsd-regex/include
    for f in regcomp regexec regerror regfree; do
      cc $O/rx/$f.o $T/freebsd-regex/$f.c $SAN $COV -w -DLIBREGEX -DRX_BACKREF_BUDGET=1000000ul \
        '-DRX_MAXSTATES=((sopno)1<<12)' -include core/rxport.h -I$RXI
    done
    cc $O/fuzz_regex.o $F/fuzz_regex.c $SAN $COV -Wall -I$RXI -I$F
  fi
  # fuzz_tz.c includes core/tz.c (its static functions): a newer tz.c compiles it again
  if has tz; then
    [ core/tz.c -nt $O/fuzz_tz.o ] && rm -f $O/fuzz_tz.o
    cc $O/fuzz_tz.o $F/fuzz_tz.c $SAN $COV -Wall -Wno-misleading-indentation -Icore -I$F
  fi
  has http && cc $O/fuzz_http.o $F/fuzz_http.c $SAN $COV -Wall -std=gnu11 -I$F -I$CU/include -I$MT/include \
    -DMBEDTLS_CONFIG_FILE='<mbedtls_config.h>' -Icore
}
# lk OUT OBJ...: link OUT when it is missing or older than an object
lk() {
  out=$1
  shift
  [ -f $out ] && [ -z "$(find "$@" $D -newer $out 2>/dev/null | head -1)" ] && return 0
  $CC $LINK -o $out "$@" $D $XL -lm -lpthread || return 1
}
link_libs() {
  has zlib && { lk ${L}zlib $O/fuzz_zlib.o $O/fz_lua.o $O/acct.o $O/mod_gz.o $O/mod_gzc.o $O/z/*.o $O/lua/*.o ||
    return 1; }
  has zstd && { lk ${L}zstd $O/fuzz_zstd.o $O/fz_lua.o $O/acct.o $O/mod_zstd.o $O/zs/*.o $O/lua/*.o || return 1; }
  has pcre2 && { lk ${L}pcre2 $O/fuzz_pcre2.o $O/fz_lua.o $O/acct.o $O/mod_pcre.o $O/pcre/*.o $O/lua/*.o ||
    return 1; }
  has usand && { lk ${L}usand $O/fuzz_usand.o $O/mod_usand.o $O/usand_stub.o $O/acct.o $O/lua/*.o || return 1; }
  has pmatch && { lk ${L}pmatch $O/fuzz_pmatch.o $O/pmatch.o $O/pmatch_cc.o || return 1; }
  has regex && { lk ${L}regex $O/fuzz_regex.o $O/rx/*.o || return 1; }
  has tz && { lk ${L}tz $O/fuzz_tz.o || return 1; }
  has sqlite && { lk ${L}sqlite $O/fuzz_sqlite.o $O/fz_lua.o $O/acct.o $O/mod_sqlite.o $O/mod_sqlite_cb.o \
    $O/sq/*.o $O/lua/*.o || return 1; }
  has http && { lk ${L}http $O/fuzz_http.o $O/cu/*.o $O/mb/*.o $O/z/*.o $O/zs/*.o || return 1; }
  return 0
}
# the utilities: dialectsh's own objects, built by build.sh as build$V/ with these flags (again when build.sh or a
# source under core/ or the vendored toybox, awk, regex or Lua is newer than its binary, or the flags changed).
# gcc: the build's own link needs __sanitizer_cov_trace_pc, from a stub library; the harness links
# t/fuzz/driver.c's instead
build_utils() {
  B=build$V AF="$SAN $COV -fno-sanitize=shift-base -fsanitize-recover=signed-integer-overflow" EX=
  if [ $LF = 0 ]; then
    mkdir -p $H/fcov
    FC='void __sanitizer_cov_trace_pc(void) {}'
    FC="$FC void __sanitizer_cov_trace_cmpf(float a, float b) {} void __sanitizer_cov_trace_cmpd(double a, double b) {}"
    echo "$FC" > $H/fcov/c.c
    [ $H/fcov/libfcov.so -nt $H/fcov/c.c ] || $CC -shared -fPIC -o $H/fcov/libfcov.so $H/fcov/c.c || return 1
    EX="-L$H/fcov -Wl,--no-as-needed -lfcov -Wl,-rpath,$H/fcov"
  fi
  echo "$AF $EX" > $H/dsh.flags.new
  NW=$(find build.sh core $T/toybox $T/onetrue-awk $T/freebsd-regex $LS -type f -newer $B/dsh 2>/dev/null | head -1)
  # build.sh's flag files ($B/vp.flags, link.flags) are inputs too: a build without either is built again
  if [ ! -x $B/dsh ] || [ ! -s $B/vp.flags ] || [ ! -s $B/link.flags ] || ! cmp -s $H/dsh.flags.new $H/dsh.flags ||
    [ -n "$NW" ]; then
    echo "fuzz: building $B/ (dialectsh with ASan, UBSan and coverage; some minutes)" >&2
    ( ulimit -v unlimited 2>/dev/null; V=$V OPT="$AF" GATE=0 SIZE=0 CC=$CC ./build.sh $EX ) > $H/dsh.log 2>&1 || {
      echo "fuzz: build.sh failed, see $H/dsh.log" >&2
      tail -5 $H/dsh.log >&2
      return 1
    }
    mv $H/dsh.flags.new $H/dsh.flags
    rm -f $O/vpmain.o
  fi
  # core/vp.c again with build.sh's own flags ($B/vp.flags), its main as dsh_main, the harness's entry; build.sh
  # writes the flag files on every run, so their contents decide: other flags than the object's compile it again
  cmp -s $B/vp.flags $O/vpmain.flags || { rm -f $O/vpmain.o; cp $B/vp.flags $O/vpmain.flags || return 1; }
  cc $O/vpmain.o core/vp.c $(cat $B/vp.flags) -Dmain=dsh_main -w
  for t in $APL; do
    cc $O/fuzz_$t.o $F/fuzz_applet.c $SAN $COV -Wall -DAPPLET="\"$t\"" -I$F $([ $LF = 1 ] && echo -DFZ_LIBFUZZER)
  done
  ok || return 1
  # build.sh's objects but its vp.o, linked as build.sh links them ($B/link.flags: libraries, strerror's wraps)
  DO=$(ls $B/*.o | grep -v "/vp\.o$")
  XL=$(cat $B/link.flags)
  # other link flags than the harnesses' link them again, whatever the objects' times: every utility's harness, not
  # only this run's targets, since the one copy of the flags then says they are current
  cmp -s $B/link.flags $H/link.flags || {
    for t in $UT; do
      rm -f ${L}$t
    done
    cp $B/link.flags $H/link.flags || return 1
  }
  for t in $APL; do
    lk ${L}$t $O/fuzz_$t.o $O/vpmain.o $DO $B/tb/*.o $B/lib/*.o || return 1
  done
}
build() {
  build_libs
  build_harnesses
  ok || return 1
  D= XL=
  [ $LF = 1 ] || D=$O/driver.o
  L=$H/fuzz_
  link_libs || return 1
  UT="tar cpio bzcat xzcat awk" APL=
  for t in $UT; do
    has $t && APL="$APL $t"
  done
  [ -z "$APL" ] && return 0
  build_utils
}
build || {
  for t in $TG; do
    echo "bad fuzz-$mode $t: the build failed"
  done
  exit 1
}
[ $mode = build ] && exit 0

# one input's time limit: a PCRE2 match runs to its match limit (10,000,000), some seconds under the sanitizers
tlim() {
  case $1 in
    pcre2) echo 40;;
    usand) echo 20;;
    pmatch) echo 2;;
    *) echo 10;;
  esac
}
maxlen() {
  case $1 in
    pcre2|pmatch|regex) echo 2048;;
    sqlite|awk|usand) echo 4096;;
    *) echo 65536;;
  esac
}
applet() {
  case $1 in
    tar|cpio|bzcat|xzcat|awk) return 0;;
  esac
  return 1
}
export ASAN_OPTIONS="hard_rss_limit_mb=${FUZZ_RSS_MB:-2048}${ASAN_OPTIONS:+:$ASAN_OPTIONS}"
# t/ubsan.supp names upstream findings that are harmless: their checks are built recoverable here (mbedTLS's
# nonnull-attribute, the utilities' signed-integer-overflow), so a suppression applies; every other report halts
export UBSAN_OPTIONS="suppressions=$P/t/ubsan.supp${UBSAN_OPTIONS:+:$UBSAN_OPTIONS}"
# run TARGET ARGS...: the harness, in bwrap for the utilities (the corpus and output directories bound in)
run() {
  t=$1
  shift
  if applet $t; then
    if command -v bwrap >/dev/null 2>&1; then
      bwrap --ro-bind / / --dev /dev --proc /proc --tmpfs /tmp --ro-bind "$PWD" "$PWD" \
        --bind $H/out $H/out --bind $H/art $H/art --unshare-all --die-with-parent --chdir /tmp "$@"
      return
    fi
    [ "${FUZZ_NOSANDBOX:-0}" = 1 ] || {
      echo "skip fuzz-$mode $t: no bwrap (FUZZ_NOSANDBOX=1 runs it unconfined)"
      return 77
    }
    mkdir -p $H/work/$t
    ( cd $H/work/$t && "$@" )
    return
  fi
  "$@"
}
mkdir -p $H/out $H/art
if [ $mode = min ]; then
  [ -f "$2" ] || { echo "usage: run.sh min TARGET FILE" >&2; exit 2; }
  [ $LF = 1 ] && exec $H/fuzz_$1 -minimize_crash=1 -runs=10000 "$2"
  cp "$2" $H/art/min.in && run $1 $H/fuzz_$1 -M $H/art/min.in
  cp $H/art/min.in.min "$2.min" 2>/dev/null && echo "fuzz: $2.min"
  exit
fi
one() {
  t=$1
  c=$F/corpus/$t
  d=
  [ -f $F/dict/$t.dict ] && d=$F/dict/$t.dict
  mkdir -p $H/out/$t $H/art/$t
  RSS=-rss_limit_mb=${FUZZ_RSS_MB:-2048}
  if [ $mode = replay ]; then
    if [ $LF = 1 ]; then
      r=$(run $t $H/fuzz_$t -runs=0 $RSS $c 2>&1)
    else
      r=$(run $t timeout 300 $H/fuzz_$t -T $(tlim $t) -a $H/art/$t $c 2>&1)
    fi
    s=$?
  else
    S=${FUZZ_SECONDS:-60}
    if [ $LF = 1 ]; then
      r=$(run $t $H/fuzz_$t -max_total_time=$S -max_len=$(maxlen $t) $RSS -malloc_limit_mb=1024 \
        -timeout=$(tlim $t) -artifact_prefix=$H/art/$t/ ${d:+-dict=$d} -print_final_stats=1 $H/out/$t $c 2>&1)
    else
      r=$(run $t timeout $((S + 120)) $H/fuzz_$t -t $S -m $(maxlen $t) -T $(tlim $t) -o $H/out/$t -a $H/art/$t \
        ${d:+-d $d} $c $H/out/$t 2>&1)
    fi
    s=$?
  fi
  [ $s = 77 ] && { echo "$r"; return; }
  printf '%s\n' "$r" > $H/art/$t.log
  if [ $s = 0 ]; then
    sum=$(printf '%s\n' "$r" |
      grep -E '^fuzz: [0-9]+ s,|inputs replayed|^Done|stat::number_of_executed_units' | tail -1)
    echo "ok fuzz-$mode $t: $sum"
  else
    sum=$(printf '%s\n' "$r" |
      grep -E 'ERROR|runtime error|SUMMARY|input written|crash|timeout' | head -3 | tr '\n' ' ')
    echo "bad fuzz-$mode $t (status $s): $sum log $H/art/$t.log"
  fi
}
J=${FUZZ_JOBS:-1}
k=0
for t in $TG; do
  case " $ALL " in
    *" $t "*) ;;
    *) echo "bad fuzz-$mode $t: no such target"; continue;;
  esac
  if [ $J -le 1 ] || [ $mode = replay ]; then
    one $t
  else
    one $t &
    k=$((k + 1))
    [ $((k % J)) != 0 ] || wait
  fi
done
wait
