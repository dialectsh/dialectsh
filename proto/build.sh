#!/bin/sh
# SPDX-License-Identifier: MIT
# build.sh [extra cflags]; V=-asan for a variant; output build$V/dsh (build$V/dialectsh with DSH_RELEASE=1). CC=tcc (or another C11 compiler), HOSTCC (default CC) for the build's own tools, OPT="-O2 -g" (optimisation and debug flags): bootstrap/compilers.md
# Needs only a POSIX sh (its builtins) and a C compiler: no python, bison, binutils or other tools. Every step is a $CC call or a
# script run by hostlua (stage 0): generators core/mk*.lua, file steps core/files.lua (mkdir, cp, rm, ln, mv, version), the symbol gates core/gate.lua
set -eu; case $0 in */*) cd "${0%/*}/";; esac; T=../third_party; [ -z "${DSH_SANITIZE:-}" ] || V=${V--san}; O=build${V:-}
if [ "${1:-}" = --help ]; then
  echo 'Usage: ./build.sh [extra cflags]
  DSH_RELEASE=1          embed the Lua library
  DSH_DEFAULT_PATH=PATH  initial search path for sh and bash when PATH is absent
                        {exedir}: invoked link directory; {env=NAME}: nonempty env
                        {env=APPU_FILES|exedir/..}/bin: first nonempty alternative
                        missing/empty env drops the entry (quote templates)
  DSH_SH=bash            default sh to Bash POSIX mode (default: sh)
  DSH_EXIT_JOBS=WHAT     a sh or bash script that ends: leave its & jobs running
                        (leave) or wait for them (wait); the default is
                        R.exitjobs in lib/runtime.lua (docs/ENVIRONMENT.md)
  DSH_HARDEN=1           hardening: _FORTIFY_SOURCE=3, zeroed locals, stack protector,
                        stack-clash protection, CET (x86_64) or PAC/BTI (arm64), PIE,
                        -z relro -z now; memory-tagging note on Android arm64
                        (DSH_MEMTAG=async|sync|0); flags the compiler refuses are
                        skipped with a note (docs/hardening.md)
  DSH_WCTAB=1            character classes, case mapping and widths from the bundled
                        Unicode tables, not the C library (the default on Bionic only)
  DSH_SANITIZE=LIST      -fsanitize=LIST (address,undefined), output build-san unless V
                        is set; t/sancheck.sh builds one and runs the suites under it'
  exit 0
fi
case ${DSH_SH-sh} in sh|bash) ;; *) echo "build: DSH_SH must be sh or bash" >&2; exit 1;; esac
if [ -n "${DSH_EXIT_JOBS+x}" ]; then
  case $DSH_EXIT_JOBS in leave|wait) ;; *) echo "build: DSH_EXIT_JOBS must be leave or wait" >&2; exit 1;; esac
fi
[ "${DSH_PKEYS:-0}" = 0 ] || { echo "build: DSH_PKEYS (protection keys for the utilities' heaps) was removed" >&2; exit 1; }
# byte order in globs and sort, so every locale and shell gives the same object order and the same binary
LC_ALL=C; export LC_ALL
CC=${CC:-gcc}; HOSTCC=${HOSTCC:-$CC}; OPT=${OPT--O2 -g}; CF="$OPT -D_GNU_SOURCE $*"
# XF: the extra flags that instrument or target the code (-fsanitize=..., -m..., -g...), given to every object, the
# third-party libraries too, so a sanitizer build covers PCRE2, zlib, zstd, SQLite, curl and mbedTLS. Defines and include
# paths (-D, -U, -I) stay with dialectsh's own objects (CF); optimisation is OPT (HOPT for curl and mbedTLS)
XF=; for a in "$@"; do case $a in -D*|-U*|-I*) ;; *) XF="$XF $a";; esac; done
# DSH_ZSTD=0, DSH_SQLITE=0, DSH_HTTP=0 leave that library out (MIN=1: all three); zstd, sql { } and http then say so. PCRE2 stays: grep needs it
[ "${MIN:-0}" = 0 ] || { DSH_ZSTD=${DSH_ZSTD:-0}; DSH_SQLITE=${DSH_SQLITE:-0}; DSH_HTTP=${DSH_HTTP:-0}; }
ZS=${DSH_ZSTD:-1} SQ=${DSH_SQLITE:-1} HT=${DSH_HTTP:-1} LC=${DSH_LOCALE:-1}; LIBS="z zs bz pcre mb rx"; [ $SQ = 0 ] || LIBS="$LIBS sq"; [ $HT = 0 ] || LIBS="$LIBS cu"
# DSH_LOCALE=0 reaches every compiler call: awk, toybox (date, ls) and core/tz.c follow it, not only the modules
CF="$CF -DDSH_LOCALE=$LC"
# DSH_RELEASE=1: a release build, its Lua library (core/embed.lst) inside the binary, read only from there (DSH_LIB is ignored).
# The library is zstd with a dictionary, so a release build needs zstd (MIN=1 DSH_ZSTD=1 DSH_RELEASE=1 is a small release)
REL=${DSH_RELEASE:-0}; [ $REL = 0 ] || [ $ZS = 1 ] || { echo "build: DSH_RELEASE=1 needs zstd (the embedded library is zstd-compressed): drop DSH_ZSTD=0, or with MIN=1 set DSH_ZSTD=1" >&2; exit 1; }
# Fault-test applets are never part of a release binary.
[ "$REL" = 0 ] || [ "${DSH_TESTAPPLETS:-0}" = 0 ] || { echo "build: DSH_TESTAPPLETS is only supported in development builds" >&2; exit 1; }
# the size gates (spec/16 §5.1, spec/01): native code and read-only data; the embedded library of a release build,
# each file zstd -19 against one dictionary (DSH_EMBEDZ=0 stores them as they are, for debugging: the larger gate)
TEXTMAX=none LIBMAX=none
[ "${DSH_CHILD:-1}${DSH_EMBED:-1}" != 00 ] || { echo "build: DSH_EMBED=0 and DSH_CHILD=0 together leave no way to run utilities" >&2; exit 1; }
# stage 0: a plain Lua from the vendored sources (HOSTCC) with a small fs library, zlib, and zstd with its dictionary builder
# (core/hostlua.c; zstd's compressor and dictBuilder for core/mkembed.lua), in one compile; it makes $O
LS=$T/lua-5.4.9/src; HL=$O/hostlua
if [ ! -x $HL ] || [ core/hostlua.c -nt $HL ]; then L=; for f in $LS/l*.c; do case $f in */lua.c|*/luac.c) ;; *) L="$L $f";; esac; done
  t=$HL.tmp; [ -d $O ] || t=./$O.hostlua.tmp; ZD=$T/zstd-1.5.7/lib
  $HOSTCC -w -DLUA_USE_POSIX -DHAVE_UNISTD_H -DHAVE_STDARG_H -DZSTD_DISABLE_ASM -I$LS -I$T/zlib-1.3.1 -I$ZD -I$ZD/common -o $t $L $T/zlib-1.3.1/*.c $ZD/common/*.c $ZD/compress/*.c $ZD/decompress/*.c $ZD/dictBuilder/*.c core/hostlua.c -lm
  $t core/files.lua mkdir $O; $t core/files.lua mv $t $HL; fi
F="$HL core/files.lua"
# DSH_HARDEN and DSH_SANITIZE (core/harden.sh): flags added to CF and XF, the link's to HLD
. ./core/harden.sh
# reproducible builds (t/repro.sh): the build directory's absolute path (logical and physical) is written as . in the
# debug info, so the same commit gives the same binary in any directory. Skipped for a compiler without the flag (tcc)
# and for a path with a blank (the flags are split on blanks)
PM=; P2=$(pwd -P); [ "$P2" != "$PWD" ] || P2=; echo 'int dsh_pm;' > $O/pm.c
for d in "$PWD" ${P2:+"$P2"}; do case $d in *[[:space:]]*) continue;; esac
  ! $CC -ffile-prefix-map="$d=." -c $O/pm.c -o $O/pm.o 2>/dev/null || PM="$PM -ffile-prefix-map=$d=."; done
$F rm $O/pm.c $O/pm.o; CF="$CF$PM" XF="$XF$PM"
# onetrue-awk: its parser (awkgram.tab.[ch]) is committed Bison output (core/regen-awkgram.sh); maketab makes proctab.c
$F rm $O/awk; $F cp $T/onetrue-awk $O/awk; $HOSTCC -w -o $O/awk/maketab $O/awk/maketab.c; (cd $O/awk && ./maketab awkgram.tab.h > proctab.c)
$HL core/mkawk.lua $O/awk
# the link takes every object in $O: none may be left from another branch or version
$F rm $O/failed $O/*.o
# CORE-MATH (third_party/core-math, MIT): correctly rounded exp log log2 log10 sin cos tan asin acos atan atan2 pow cbrt
# for Lua (every frontend, dialectsh script) and awk, so their digits are the same on every C library (core/crmath.h).
# It needs __int128 and __builtin_fma (a C library call without hardware FMA: exact either way); a compiler without them
# (tcc), or DSH_CRMATH=0, keeps the C library's functions
CR=${DSH_CRMATH:-1}; if [ $CR = 1 ]; then printf 'unsigned __int128 f(unsigned __int128 a) { return a * a; }\ndouble g(double a, double b, double c) { return __builtin_fma(a, b, c); }\n' > $O/cr.c
  $CC $XF -c $O/cr.c -o $O/cr.o 2>/dev/null || { CR=0; echo "build: $CC lacks __int128 or __builtin_fma: maths from the C library, not CORE-MATH" >&2; }; $F rm $O/cr.c $O/cr.o; fi
[ $CR = 0 ] || LIBS="$LIBS cm"
for f in math b lex lib main parse run tran awkgram.tab proctab; do $CC $CF -w -std=gnu11 -include vpshim.h -include crmath.h -DDSH_CRMATH=$CR -Icore -I$O/awk -I$T/freebsd-regex/include -c $O/awk/$f.c -o $O/awk_$f.o || : > $O/failed & done
$F rm $O/toybox $O/tb; $F cp $T/toybox $O/toybox; $F mkdir $O/tb
$HL core/mktoybox.lua $O/toybox $(cd $O/toybox && echo toys/*/*.c lib/*.c)
# an applet with more options than toybox's 64-bit flag word fails the build (core/tbflags.lua)
$HL core/tbflags.lua $O/toybox
# every compiled-in applet has a row in the applet registry, lib/applets.lua: its stage (thread runs it in-process,
# anything else as a child) and its evidence (spec/03 "Applets in-process"; t/applets.py checks the rest)
$HL core/appcheck.lua $O/toybox ${DSH_TESTAPPLETS:-0}
# toybox's globals are renamed at compile time (tbshim.h includes tbsyms.h); 16 compiles at a time
# the applets' own --version (sed) names dialectsh's version, whose one source is R.VERSION in lib/runtime.lua
# one regex engine on every C library: FreeBSD's (third_party/freebsd-regex, adapted by core/rxport.h), functions dsh_regcomp ...;
# its include/regex.h comes before the C library's for toybox and dialectsh's own code, and the gate refuses the C library's regcomp
RXI=$T/freebsd-regex/include
DV=$($F version lib/runtime.lua) && [ -n "$DV" ] || { echo "build.sh: no R.VERSION in lib/runtime.lua" >&2; exit 1; }
TB="$CC $CF -w -std=gnu11 -funsigned-char -fno-strict-aliasing -ffunction-sections -include tbshim.h -Icore -I$RXI -I$O/toybox -DTOYBOX_VERSION=\"0.8.15\" -DDSH_VERSION=\"$DV\""
# object names: toys/posix/cat.c -> toys_posix_cat.c.o
n=0; while read -r f; do o=$f; while :; do case $o in */*) o=${o%%/*}_${o#*/};; *) break;; esac; done
  $TB -c $O/toybox/$f -o $O/tb/$o.o || : > $O/failed & n=$((n + 1)); [ $((n % 16)) != 0 ] || wait; done < $O/toybox/SOURCES
$CC $CF -w -funsigned-char -fno-strict-aliasing -include tbshim.h -Icore -I$RXI -I$O/toybox -c core/tb_glue.c -o $O/tb/glue.o
$HL core/mklstrlib.lua $LS/lstrlib.c $O/lstrlib.c
# lvm.c: the signal poll that sets a strand's count hook only while a signal is pending (core/mklvm.lua, core/vp_poll.h)
$HL core/mklvm.lua $LS/lvm.c $O/lvm.c
# ldo.c: a stack that cannot grow for a call collects garbage first (core/mkldo.lua)
$HL core/mkldo.lua $LS/ldo.c $O/ldo.c
# io.open and io.tmpfile: close-on-exec (core/lioshim.h)
# libm: core/crmath.h (CORE-MATH, above); lmathlib's luaopen_math is wrapped by core/mods.c's, which adds math.cbrt
for f in $LS/l*.c; do b=${f##*/}; b=${b%.c}; X="-include core/crmath.h -DDSH_CRMATH=$CR"; case $b in lua|luac) continue;; lstrlib) f=$O/lstrlib.c;; ldo) f=$O/ldo.c;; lvm) f=$O/lvm.c X="$X -Icore";; liolib|lauxlib) X="$X -include core/lioshim.h";; lmathlib) X="$X -DDSH_LMATHLIB";; esac; $CC $CF -DLUA_USE_POSIX -DLUAI_MAXCCALLS=4000 $X -I$LS -c $f -o $O/L_$b.o || : > $O/failed & done
# VPF: the flags of the shell's own core objects; written to $O/vp.flags, from which t/fuzz/run.sh compiles core/vp.c again
VPF="$CF -DDSH_RELEASE=$REL -DDSH_TESTAPPLETS=${DSH_TESTAPPLETS:-0} -DDSH_CHILD=${DSH_CHILD:-1} -DDSH_EMBED=${DSH_EMBED:-1} -Wall -Wextra -Wno-misleading-indentation -Icore -I$RXI -I$LS -I$T/zlib-1.3.1 -I$T/zstd-1.5.7/lib"
# DSH_WCTAB=1: iswalpha, towupper and the rest of <wctype.h>, and wcwidth, from our own Unicode tables (core/wctab.c), for a C library
# without tables of its own: the default on Bionic, whose static binaries know only ASCII. The link sends every caller
# there (WCW); an object kept apart (wc/), linked only then
if [ -z "${DSH_WCTAB:-}" ]; then
  case $(printf '#include <stdio.h>\n#ifdef __BIONIC__\ndsh_is_bionic\n#endif\n' | $CC -E - 2>/dev/null) in
    *dsh_is_bionic*) DSH_WCTAB=1;; *) DSH_WCTAB=0;; esac
fi
WCO=; WCW=; [ "$DSH_WCTAB" = 0 ] || {
  WCO=$O/wc/wctab.o; $F mkdir $O/wc; $HL core/mkwidth.lua lib/pure/width.lua $O/wc/width.h
  for f in towupper towlower wctype iswctype iswprint_l iswalnum iswalpha iswblank iswcntrl iswdigit iswgraph iswlower \
    iswprint iswpunct iswspace iswupper iswxdigit wcwidth; do WCW=$WCW,--wrap=$f; done
  $CC $CF -Wall -Wextra -Wno-type-limits -I$O/wc -I$T/pcre2-10.45/src -c core/wctab.c -o $WCO || : > $O/failed &
}
printf '%s\n' "$VPF" > $O/vp.flags
for f in vp vp_locale vp_wire vp_memfd vp_result vp_pool vp_mem vp_stdio vp_heap vp_own vp_pathmap vp_open vp_fds vp_env vp_launch vp_xcopy vp_lib vp_match vp_time vp_ccache vp_fsinfo vp_path vp_popw vp_hook vp_crash vp_proc vp_sock vp_dgram applets tz pmatch pmatch_cc compat sanopts; do $CC $VPF -c core/$f.c -o $O/$f.o || : > $O/failed & done
# the embedded library (core/mkembed.lua: trains the dictionary and compresses, some seconds) beside the other compiles
$F rm $O/libembed.c $O/libembed.o; if [ $REL != 0 ]; then { $HL core/mkembed.lua core/embed.lst $O/libembed.c && $CC $CF -w -c $O/libembed.c -o $O/libembed.o; } || : > $O/failed & fi
# CLI libraries (PCRE2 BSD, zlib, zstd BSD): no shim; their malloc family is renamed to libc wrappers kept in core/mods.c
LIBF="$OPT -w -std=gnu11 -fvisibility=hidden -Dmalloc=dsh_xmalloc -Dfree=dsh_xfree -Dcalloc=dsh_xcalloc -Drealloc=dsh_xrealloc$XF"
$F mkdir $O/lib; $F rm $O/lib/*.o $O/lib_*.lo $O/mod_*.o $O/toybox_all.o; for f in $T/pcre2-10.45/src/pcre2_*.c; do b=${f##*/}; b=${b%.c}; case $b in pcre2_ucptables|pcre2_chartables) continue;; esac; $CC $LIBF -DHAVE_CONFIG_H -DPCRE2_CODE_UNIT_WIDTH=8 -I$T/pcre2-10.45/src -c $f -o $O/lib/pcre_$b.o || : > $O/failed & done
for f in regcomp regexec regerror regfree; do $CC $LIBF -DLIBREGEX -include core/rxport.h -I$RXI -c $T/freebsd-regex/$f.c -o $O/lib/rx_$f.o || : > $O/failed & done
# CORE-MATH with upstream's flags for gcc (-frounding-math -fsignaling-nans, errno set as the C library's), without
# -march=native or -ffast-math, and no contraction: its fma calls are explicit, and the rest rounds the same with or without
# hardware FMA. core/crshim.h: no report on stdout or exit(1), and an exact roundeven (musl has none)
CM=$T/core-math/src/binary64; [ $CR = 0 ] || for b in exp log log2 log10 sin cos tan asin acos atan atan2 pow cbrt; do $CC $OPT -w -std=gnu11 -fvisibility=hidden -frounding-math -fsignaling-nans -ffp-contract=off -DCORE_MATH_SUPPORT_ERRNO -include core/crshim.h$XF -c $CM/$b/$b.c -o $O/lib/cm_$b.o || : > $O/failed & done
$CC $LIBF -DHAVE_CONFIG_H -DPCRE2_CODE_UNIT_WIDTH=8 -I$T/pcre2-10.45/src -c $T/pcre2-10.45/src/pcre2_chartables.c -o $O/lib/pcre_chartables.o || : > $O/failed &
for f in $T/zlib-1.3.1/*.c; do b=${f##*/}; $CC $LIBF -DHAVE_UNISTD_H -DHAVE_STDARG_H -I$T/zlib-1.3.1 -c $f -o $O/lib/z_${b%.c}.o || : > $O/failed & done
# libbzip2 1.0.8 (bzip2 licence, BSD-style) for Python's bz2 (core/mod_bz2.c): no stdio, so no printing and no exit
BZ=$T/bzip2-1.0.8; for b in blocksort compress decompress huffman bzlib crctable randtable; do $CC $LIBF -DBZ_NO_STDIO -I$BZ -c $BZ/$b.c -o $O/lib/bz_$b.o || : > $O/failed & done
# SQLite (public domain) for dsh sql { }: one object; it keeps its own process-wide state (config, open files by inode), guarded by its mutexes
[ $SQ = 0 ] || $CC $LIBF -DSQLITE_THREADSAFE=1 -DSQLITE_OMIT_LOAD_EXTENSION -DSQLITE_DQS=0 -DSQLITE_DEFAULT_MEMSTATUS=0 -DSQLITE_OMIT_DEPRECATED -DSQLITE_OMIT_SHARED_CACHE -DSQLITE_USE_URI=0 -DSQLITE_TEMP_STORE=3 -c $T/sqlite-3.54.1/sqlite3.c -o $O/lib/sq_sqlite3.o || : > $O/failed &
# zstd in the binary: its common, compress and decompress parts (lib/dictBuilder serves only stage 0, the release build's dictionary)
ZD=$T/zstd-1.5.7/lib; ZSRC="$ZD/common/*.c $ZD/compress/*.c $ZD/decompress/*.c"; [ $ZS = 1 ] || ZSRC=$ZD/common/xxhash.c # vp.xxh64 uses zstd's XXH64
for f in $ZSRC; do b=${f##*/}; $CC $LIBF -DZSTD_DISABLE_ASM -DXXH_NAMESPACE=ZSTD_ -I$T/zstd-1.5.7/lib -I$T/zstd-1.5.7/lib/common -c $f -o $O/lib/zs_${b%.c}.o || : > $O/failed & done
# HTTP (spec/16 §5.1): curl 8.23.0 (curl licence) and mbedTLS 3.6.8 (Apache-2.0), configured by the committed core/curl_config.h and
# core/mbedtls_config.h, compiled for size (HOPT). DSH_HTTP=0 keeps only mbedTLS's hash files (digest, hmac, sha256(): always built).
# Without GNU's mode(TI) mbedTLS's bignum needs MBEDTLS_NO_UDBL_DIVISION; the probe is one compile
MT=$T/mbedtls-3.6.8; CU=$T/curl-8.23.0; HOPT=${HOPT-$OPT -Os}; MBF="$HOPT -w -std=gnu11 -fvisibility=hidden -D_GNU_SOURCE -Dmalloc=dsh_xmalloc -Dfree=dsh_xfree -Dcalloc=dsh_xcalloc -Drealloc=dsh_xrealloc -Dstrdup=dsh_xstrdup -DMBEDTLS_CONFIG_FILE=<mbedtls_config.h> -DDSH_TLS=$HT -Icore -I$MT/include -I$MT/library$XF"
echo 'typedef unsigned int u128 __attribute__((mode(TI))); u128 f(u128 a, u128 b) { return a / b; }' > $O/ti.c
$CC -c $O/ti.c -o $O/ti.o 2>/dev/null || MBF="$MBF -DMBEDTLS_NO_UDBL_DIVISION"; $F rm $O/ti.c $O/ti.o
MSRC="md md5 sha1 sha256 sha512 sha3 platform_util"; [ $HT = 0 ] || MSRC=$(cd $MT/library && for f in *.c; do echo ${f%.c}; done)
for b in $MSRC; do $CC $MBF -c $MT/library/$b.c -o $O/lib/mb_$b.o || : > $O/failed & done
CUF="$HOPT -w -std=gnu11 -fvisibility=hidden -D_GNU_SOURCE -Dmalloc=dsh_xmalloc -Dfree=dsh_xfree -Dcalloc=dsh_xcalloc -Drealloc=dsh_xrealloc -Dstrdup=dsh_xstrdup -DHAVE_CONFIG_H -DBUILDING_LIBCURL -DCURL_STATICLIB -DMBEDTLS_CONFIG_FILE=<mbedtls_config.h> -Icore -I$CU/include -I$CU/lib -I$MT/include -I$T/zlib-1.3.1 -I$T/zstd-1.5.7/lib$XF"
if [ $HT = 1 ]; then n=0; for f in $CU/lib/*.c $CU/lib/*/*.c; do o=${f#$CU/lib/}; case $o in */*) o=${o%%/*}_${o#*/};; esac
  $CC $CUF -c $f -o $O/lib/cu_${o%.c}.o || : > $O/failed & n=$((n + 1)); [ $((n % 32)) != 0 ] || wait; done; fi
for f in mods acct mod_pcre mod_jqm mod_fs mod_fs_held mod_tty mod_gz mod_gzc mod_bz2 mod_zstd mod_sqlite mod_sqlite_cb mod_sqlite_vfs mod_sqlite_run mod_sort mod_hash mod_http translit iconv; do case $f$ZS$SQ$HT in mod_zstd0??|mod_sqlite?0?|mod_sqlite_cb?0?|mod_sqlite_vfs?0?|mod_sqlite_run?0?|mod_http??0) continue;; esac; [ ! -f core/$f.c ] || $CC $CF -Wall -Wno-misleading-indentation -Wno-unused-result -DDSH_ZSTD=$ZS -DDSH_SQLITE=$SQ -DDSH_HTTP=$HT -DDSH_CRMATH=$CR '-DMBEDTLS_CONFIG_FILE=<mbedtls_config.h>' -DDSH_TLS=$HT -DCURL_STATICLIB -DDSH_CHILD=${DSH_CHILD:-1} -DDSH_EMBED=${DSH_EMBED:-1} -DHAVE_UNISTD_H -DHAVE_STDARG_H -Icore -I$LS -I$T/pcre2-10.45/src -I$T/zlib-1.3.1 -I$T/zstd-1.5.7/lib -I$T/bzip2-1.0.8 -I$T/sqlite-3.54.1 -I$MT/include -I$CU/include -c core/$f.c -o $O/$f.o || : > $O/failed & done
wait
[ ! -e $O/failed ] || { echo "build: a compile step failed" >&2; exit 1; }
# the symbol gates (core/gate.lua reads the objects itself): no writable process-global data and no imports that act on
# process-wide state in third-party code, and toybox's globals renamed. GATE=0 skips the writable-data gate (kefir)
[ "${GATE:-1}" != 0 ] || echo "build: GATE=0: writable-data gate skipped" >&2
GATE=${GATE:-1} $HL core/gate.lua $O "$LIBS"
# the binary: build/dialectsh in a release build, build/dsh (its old name, which the tests use) in a development build
B=dsh; [ $REL = 0 ] || B=dialectsh
# -lpthread where the C library has one (glibc before 2.34 needs it; Bionic has none, its threads are in libc)
LP=-lpthread; echo 'int main(void) { return 0; }' > $O/lp.c; $CC $CF -o $O/lp $O/lp.c -lpthread 2>/dev/null || LP=; $F rm $O/lp.c $O/lp
# strerror and its variants (every caller, curl and Lua's io too) take glibc's texts from core/compat.c
# LDF, the link's libraries and wraps, is written to $O/link.flags: t/fuzz/run.sh links the utilities' harnesses with it
WRAP=-Wl,--wrap=strerror,--wrap=strerror_r,--wrap=__xpg_strerror_r,--wrap=strerror_l$WCW; LDF="$WRAP -lm $LP"
printf '%s\n' "$LDF" > $O/link.flags
$CC $CF -o $O/$B $O/*.o $WCO $O/tb/*.o $O/lib/*.o $LDF $HLD
# the size gates (TEXTMAX, LIBMAX above). spec/16 §5.1: native text (code and read-only data) at most 0.9 MB over 3.21 MB, the size before HTTP, for
# the default build (gcc or clang, default OPT and HOPT, no extra flags, no variant); SIZE=0 skips it
if [ "${SIZE:-1}" != 0 ] && [ -z "$*${V:-}" ] && [ "$OPT" = "-O2 -g" ] && [ "$HOPT" = "$OPT -Os" ]; then $HL core/gate.lua --text $O/$B $TEXTMAX $LIBMAX || exit 1; fi
# the names (spec/00-naming.md), hard links to the one binary: dialectsh (dialectsh script) and dialectsh-NAME (the
# frontend NAME). A development build also keeps the old names the tests use (dsh: sh by default; dsh-sh and dsh-dsh:
# one language each); a release build has none of them (t/check.sh reaches a release binary as dsh by a link of its own).
# The compatibility names (bash, make ...) are made only on request: dialectsh --install-links DIR (build/bash: the test
# scripts make it)
NEW="$O/dialectsh-sh $O/dialectsh-bash $O/dialectsh-make $O/dialectsh-just $O/dialectsh-ninja $O/dialectsh-jq $O/dialectsh-task $O/dialectsh-nu $O/dialectsh-zsh"
# dialectsh-python: the experimental python frontend
NEW="$NEW $O/dialectsh-python"
OLD="$O/dsh-sh $O/dsh-dsh $O/dsh-make $O/dsh-just"
$F rm $O/dsh-lsh
if [ $REL = 0 ]; then $F ln $O/dsh $O/dialectsh $NEW $OLD; else $F rm $O/dsh $OLD; $F ln $O/dialectsh $NEW; fi
# Development binaries share the live ../lib tree. Record the exclusion
# beside the binary so different build variants can coexist.
if [ "$REL" = 0 ] && [ "${DSH_PYEXT:-1}" = 0 ]; then
  : > "$O/no-pyext"
else
  $F rm "$O/no-pyext"
fi

if [ "$REL" = 0 ] && [ "${DSH_DEFAULT_PATH+x}${DSH_EXIT_JOBS-}${DSH_SH-sh}" != sh ]; then
  printf '%s\n%s\n%s' "${DSH_SH-sh}${DSH_EXIT_JOBS+ $DSH_EXIT_JOBS}" "${DSH_DEFAULT_PATH+x}" "${DSH_DEFAULT_PATH-}" > "$O/shell-defaults"
else
  $F rm "$O/shell-defaults"
fi
