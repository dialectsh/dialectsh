#!/bin/sh
# SPDX-License-Identifier: MIT
# libc drift: t/drift.sh [dialectsh]. Output that could change with the C library dialectsh is built with (glibc of any
# version, musl): number formatting and parsing, time and time zones, character width and case, iconv, collation and
# globbing, option parsing, error texts, user lookup. Each case runs a script in the sh dialect (the binary linked as
# dsh) with PATH set to an empty directory, so only the bundled utilities run, under LC_ALL=C (or C.UTF-8) and TZ=UTC.
# Its output (stdout and stderr, then /STATUS) must equal the case's golden in t/drift.golden: the same on every C
# library. A case may list known drift after its golden ("== NAME known LABEL: why"): output that matches one is
# "ok NAME known LABEL", output that matches none is BAD with a diff. A case that names zone files (ZONES=...) is
# skipped where /usr/share/zoneinfo lacks one. DRIFT_OUT=DIR also keeps each case's output in DIR/NAME. The status
# is 1 when a case is BAD. t/SUITES.md says how to run it on other C libraries. MIT
D=${1:-build/dialectsh}; case $D in /*) ;; *) D=$PWD/$D;; esac
[ -x "$D" ] || { echo "drift: no executable $D" >&2; exit 2; }
G=$(cd "${0%/*}" && pwd)/drift.golden; [ -r "$G" ] || { echo "drift: no $G" >&2; exit 2; }
W=$(mktemp -d) || exit 2; trap 'rm -rf "$W"' EXIT; mkdir "$W/e" "$W/b" "$W/g" "$W/o"; ln -s "$D" "$W/b/dsh"
export LC_ALL=C TZ=UTC HOME=$W; bad=0
# the golden and the known drift of each case: $W/g/NAME.0 (golden), NAME.1... with NAME.N.label
awk -v d="$W/g" '/^== /{ n=$2; if (n in k) k[n]++; else k[n]=0; if (f != "") close(f); f=d "/" n "." k[n]; printf "" > f
  if ($3 == "known") { l=$0; sub(/^== [^ ]+ known /, "", l); print l > (f ".label") }; next } { print > f }' "$G"
# c NAME [ZONES='Z...'] [VAR=VAL...] <<code: run code, compare
c() { n=$1; shift; code=$(cat); zones=; set -- "$@"
  if [ "$n" = strerror-http ] && [ "${DSH_SKIP_SOCKETS:-0}" = 1 ]; then
    echo "skip $n: sockets unavailable"; return
  fi
  case ${1-} in ZONES=*) zones=${1#ZONES=}; shift;; esac
  for z in $zones; do [ -e "/usr/share/zoneinfo/$z" ] || { echo "skip $n: no zone file $z"; return; }; done
  mkdir "$W/$n" && cd "$W/$n" || exit 2
  { env PATH="$W/e" "$@" "$W/b/dsh" -c "$code" </dev/null 2>&1; echo "/$?"; } | sed "s,$W,W,g" > "$W/o/$n"
  [ -z "${DRIFT_OUT:-}" ] || cp "$W/o/$n" "$DRIFT_OUT/$n"
  [ -e "$W/g/$n.0" ] || { echo "BAD $n: no golden"; bad=1; return; }
  if cmp -s "$W/o/$n" "$W/g/$n.0"; then echo "ok $n"; return; fi
  i=1; while [ -e "$W/g/$n.$i" ]; do
    if cmp -s "$W/o/$n" "$W/g/$n.$i"; then echo "ok $n known $(cat "$W/g/$n.$i.label")"; return; fi; i=$((i + 1)); done
  echo "BAD $n: output differs from the golden and from every known drift"; diff "$W/g/$n.0" "$W/o/$n" | sed 's/^/  /'; bad=1; }
c pf-g <<'E'
printf '%g %g %g %g %e %.17g %G %#g %g\n' 0.1 1e300 1e-320 123456789 2.5 0.1 1e-10 1 100000
printf '%a %a %a %a %A\n' 1 0.1 4.9e-324 -0 255
E
# %a is dialectsh's own formatter (glibc's form) in sh printf, awk and dialectsh script: subnormals, rounding, flags
c pf-a <<'E'
printf '%a|%.0a|%.1a|%#.0a|%-+14.3A|%012a|%a|%A|% a|%.2a\n' 2.2250738585072014e-308 1.5 0.15625 1 -0.1 3 inf nan 1e-310 1e-320
awk 'BEGIN{x=2.2250738585072014e-308; printf "%a %a %.2A %-+12.1a|%08a|%.0a\n", x/4, x/2^52, x/2^52*3, x*1.5, 1, x/2^52*2^51}'
awk 'BEGIN{OFMT="%a"; CONVFMT="%.3A"; x=2.2250738585072014e-308/4; print x; print (x "")}'
exec "$0" --dialect dsh -c 'println("%a %.3a %A %10.1a|".format(4.9e-324.toDouble(), 2.2250738585072009e-308.toDouble(), 1.5, -0.0))'
E
c pf-infnan <<'E'
printf '%f %f %g %e %F %5.1f|%-6f|%06f\n' inf -inf nan -nan infinity inf nan -inf
printf '%d\n' inf
E
c pf-halves <<'E'
printf '%.0f %.0f %.0f %.0f %.2f %.1f %.3e %.20f\n' 0.5 1.5 2.5 -0.5 2.675 0.25 1.0005 0.1
E
c pf-int <<'E'
printf '%d %d %d %d %x %o %i\n' 0x10 010 " 12" -0 255 8 0X1f
printf '%d\n' 99999999999999999999
printf '%d\n' -99999999999999999999
printf '%d\n' 1e3
printf '%d\n' 12abc
printf '%d\n' "'é"
printf '%u\n' -1
printf '%x\n' -1
E
c pf-fparse <<'E'
printf '%f\n' 0x1p3 " 1.5" 1e400 1e-400 "1,5" .5 5. 0x 1e 1e+ nan\(12\) "+.5e1" 0x1.8 4.9406564584124654e-324 2.2250738585072011e-308
E
c pf-group LC_ALL=C <<'E'
printf "%'d %'.2f\n" 1234567 1234567.5
E
c pf-group-cutf8 LC_ALL=C.UTF-8 <<'E'
printf "%'d %'.2f\n" 1234567 1234567.5
E
c pf-width-utf8 LC_ALL=C.UTF-8 <<'E'
printf '[%5s][%-5s][%.2s][%3s]\n' é é éé 漢
E
c pf-width-c LC_ALL=C <<'E'
printf '[%5s][%-5s][%.2s]\n' é é éé
E
c pf-c <<'E'
printf '%c|%c|%5c|%b\n' A é x 'a\0101\x41é\cz'
E
c arith <<'E'
exec "$0" --dialect bash -c 'echo $((0x10 + 010 + 2#101)) $(( 9223372036854775807 + 1 )) $(( -9223372036854775807 - 1 )) $(( 7 / -2 )) $(( -7 % 2 )) $((1<<63)) $((1<<64))'
E
c arith-ovf <<'E'
echo $((99999999999999999999))
E
c len-utf8 LC_ALL=C.UTF-8 <<'E'
x=é漢😀; echo ${#x}; y=${x#?}; echo $y
E
c len-c LC_ALL=C <<'E'
x=é漢😀; echo ${#x}
E
c case-range LC_ALL=C.UTF-8 <<'E'
for c in a B é Z _ ß; do case $c in [a-z]) echo "$c:lower";; [[:upper:]]) echo "$c:upper";; [[:alpha:]]) echo "$c:alpha";; *) echo "$c:other";; esac; done
E
c glob-order LC_ALL=C.UTF-8 <<'E'
mkdir g && cd g && touch b B a A é e _x .h 1 10 2 Z ä; echo *; echo [a-z]*; echo [[:upper:]]*
E
c glob-order-c LC_ALL=C <<'E'
mkdir g && cd g && touch b B a A é e _x .h 1 10 2 Z ä; echo *; echo [a-z]*
E
c upper-bash LC_ALL=C.UTF-8 <<'E'
exec "$0" --dialect bash -c 'x="straße ıi éÉ ǅ ς"; echo "${x^^}|${x,,}|${x~~}"'
E
c upper-bash-c LC_ALL=C <<'E'
exec "$0" --dialect bash -c 'x="straße éÉ"; echo "${x^^}|${x,,}"'
E
c tr-class LC_ALL=C.UTF-8 <<'E'
echo 'straße éÉ ıİ' | tr '[:lower:]' '[:upper:]'; echo 'aé1_ ' | tr -c '[:alnum:]' '.'; echo
E
c awk-num <<'E'
awk 'BEGIN{print 0.1+0.2, 1e300*1e300, -1e300*1e300, log(-1), -log(-1), 2^53+1, 100000000000000000000, 1e6, 1e-5, 0.000001, 123456789012, 1e16, -0; OFMT="%.2f"; x=3.14159; print x; CONVFMT="%.3g"; y=3.14159 ""; print y; printf "%d %i %c %5.2e %x %o\n", 3.9, -3.9, 65, 12345.678, 255, 8; printf "%d %d\n", 2^63, -2^63-5000; printf "%d\n", "inf"+0}'
E
# Exercise string conversion here. Hex source literals are numbers (t/bash/cases/awk-script.sh).
c awk-strtod <<'E'
echo "0x1A 1e3 +5 .5 inf nan -nan infinity 0x +inf -inf 1e400 1e-400 0x1p3 nan(1) 012 1,5" | awk '{
  for(i=1;i<=NF;i++) printf "%s:%s%s", $i, $i+0, i<NF ? " " : "\n"}'
awk 'BEGIN{print ("0x10"==16), ("1e3"<2), substr("hello", "0x2"), int("0x1A"), int(" 12 ")}'
E
c awk-utf8 LC_ALL=C.UTF-8 <<'E'
echo 'héllo 漢字 straße' | awk '{print length($0), toupper($0), tolower("ÉİI"), substr($0,2,2), index($0,"l"), length($2); printf "%c|%c|%5s|%.2s\n", 233, "éx", "é", "éé"; print match($0, /é/), RSTART, RLENGTH}'
E
c awk-c LC_ALL=C <<'E'
echo 'héllo straße' | awk '{print length($0), toupper($0), substr($0,2,2); printf "%c|%5s\n", 233, "é"}'
E
c awk-rand <<'E'
awk 'BEGIN{srand(1); print rand(), rand(), rand(); srand(42); print int(rand()*1000000); print srand(7), srand()}'
E
# two awks of one pipeline (threads of one process), both seeded: each repeats its own sequence (0.75082 alone)
c awk-rand-pipe <<'E'
awk 'BEGIN{srand(1); for(i=0;i<300000;i++) x=rand(); print x}' | awk '{print} BEGIN{srand(1); for(i=0;i<300000;i++) x=rand(); print x}'; awk 'BEGIN{srand(3000000000); a=rand(); srand(0); print a, rand(); print rand(), rand()}'
E
c seq <<'E'
seq 0.1 0.1 0.5 | tr '\n' ' '; echo; seq -f '%.3e' 1 2 | tr '\n' ' '; echo; seq 1e3 1e3 3e3 | tr '\n' ' '; echo; seq -w 8 10 | tr '\n' ' '; echo; seq 0 0.1 0.3 | tr '\n' ' '; echo; seq 1 0x2 5 | tr '\n' ' '; echo; seq -s, 3; seq 1 inf | head -2 | tr '\n' ' '; echo; seq -f %g 1e15 1e15 2e15|tr '\n' ' '; echo; seq 9007199254740992 9007199254740993 | tr '\n' ' '; echo; seq -f '%a' 1 1 2 2>&1 | tr '\n' ' '; echo
E
# seq -f %a: a long double in glibc's x86-64 form (0x8p-3) on every C library (core/compat.c dsh_fmt_La)
c seq-a <<'E'
seq -f 'x%%%.2A|' 0.1 0.1 0.3; seq -f '%10.0La' 15 0.5 16; seq -f '%.0a' 31 1 32 | tr '\n' ' '; seq -f '%#-24.17a|%%' 1e300 1e300 1e300
E
c sort-c LC_ALL=C <<'E'
printf 'b\nB\na\nA\né\ne\n_x\nä\n10\n9\n' | sort | tr '\n' ' '; echo; printf 'b\nB\na\nA\né\ne\n_x\n' | sort -f | tr '\n' ' '; echo
E
c sort-cutf8 LC_ALL=C.UTF-8 <<'E'
printf 'b\nB\na\nA\né\ne\n_x\nä\n10\n9\n' | sort | tr '\n' ' '; echo; printf 'b\nB\nA\né\nÉ\nE\n' | sort -f | tr '\n' ' '; echo
E
c sort-n <<'E'
printf '1e3\n 2\n-0\n0x10\n1,5\n1.5\n-1\n+3\n\n abc\n.5\n-.5\n0\n' | sort -n | tr '\n' '|'; echo
printf 'inf\nnan\n1e3\n0x10\n-inf\n2\n-nan\n1e-400\n1E2\n' | sort -g | tr '\n' '|'; echo
printf '1K\n1M\n2k\n1G\n1T\n1.5M\n-1M\n0\n' | sort -h | tr '\n' '|'; echo
printf 'Feb\njan\nDEC\nfoo\nMar\n' | sort -M | tr '\n' '|'; echo
printf 'a10\na9\na1.2\na1.10\nb~1\nb\n' | sort -V | tr '\n' '|'; echo
E
c sort-stable <<'E'
printf 'a 3\nb 1\na 1\nb 2\na 2\nc 0\n' | sort -s -k1,1 | tr '\n' '|'; echo
printf 'x 3\ny 1\nx 1\n' | sort -k1,1 | tr '\n' '|'; echo
i=0; while [ $i -lt 40 ]; do echo "k$((i%3)) $i"; i=$((i+1)); done | sort -s -k1,1 | tr '\n' ' '; echo
i=0; while [ $i -lt 40 ]; do echo "k$((i%3)) $i"; i=$((i+1)); done | sort -s -n -k1.2,1.2 | tr '\n' ' '; echo
E
c ls-t <<'E'
mkdir l && cd l && for f in c a b D é 1; do touch -d '2001-02-03 04:05:06' $f; done; ls -t | tr '\n' ' '; echo; ls -tr | tr '\n' ' '; echo; touch -d '2001-02-03 04:05:06.5' x; ls -lt --full-time | sed 1d | awk '{print $6,$7,$8,$9}' | tr '\n' '|'; echo; ls -S | tr '\n' ' '; echo; ls -l --time-style=+%F_%T a | awk '{print $6,$7}'
E
c ls-cols LC_ALL=C.UTF-8 <<'E'
mkdir l && cd l && touch 漢字 é aaaa 😀x b c d e f g h; COLUMNS=24 ls -C; COLUMNS=24 ls -x
E
c date-fmt <<'E'
date -u -d @0 '+%c|%x|%X|%Z|%z|%s|%G-%V|%e|%k|%l|%P|%p|%a %A %b %B|%j|%U|%W|%u|%w|%C|%y|%D|%T|%R|%r|%h|%%|%E|%Q|%:z|%::z|%N|%+|%Ec|%-d|%_m|%010Y|%^a'
date -u -d @1781234567 '+%c|%x|%X'
date -u -d @-1 '+%F %T'; date -u -d @253402300800 '+%F %T'; date -u -d @-62167219200 '+%F %T %a'
E
c date-Ox <<'E'
date -u -d @0 '+%Ox|%Ex|%EY|%Od'
E
# widths, flags and E/O modifiers: musl's strftime ignores or copies them, so musl builds use dialectsh's own (compat.c)
c date-flags <<'E'
date -u -d @0 '+%6H|%10a|%#Z|%_6Y|%-z'; date -u -d @253402300800 '+%-Y|%_6Y|%^a %^b|%#a|%_z|%^P|%10Z|%Ex %OH %Oe'
awk 'BEGIN{print strftime("%6H|%10a|%Ox|%-z|%_6Y|%^b", 0, 1)}'; "$0" --dialect bash -c "printf '%(%10A|%#Z|%Ox|%-6d)T\n' 0"
E
c date-years <<'E'
date -u -d @253402300800 '+%Y|%F|%G'; date -u -d @-62167219200 '+%Y|%F|%C|%y'; date -u -d @-62104060800 '+%Y|%F'
E
c date-tz-posix <<'E'
for z in EST5EDT,M3.2.0,M11.1.0 '<+0330>-3:30' garbage UTC0 JST-9 NZST-12NZDT,M9.5.0,M4.1.0/3 'XXX-1YYY,0/0,J365/25'; do printf '%s => ' "$z"; TZ=$z date -d @1783000000 '+%F %T %Z %z|' | tr -d '\n'; TZ=$z date -d @1767225600 '+%F %T %Z %z'; done
E
c date-tz-zones ZONES='Europe/Prague Asia/Kolkata America/New_York Europe/Dublin Australia/Lord_Howe' <<'E'
for z in :Europe/Prague Asia/Kolkata America/New_York Europe/Dublin Australia/Lord_Howe; do printf '%s => ' "$z"; TZ=$z date -d @1783000000 '+%F %T %Z %z|' | tr -d '\n'; TZ=$z date -d @1767225600 '+%F %T %Z %z'; done
E
# TZ='' is UTC named "UTC" (glibc names it "Universal" without tzdata-legacy): date, bash's %(%Z)T in a job's zone and
# in the process's, and localText
c date-tz-empty <<'E'
printf '<%s>\n' "$(TZ= date -d @0 '+%F %T %Z %z')"
TZ= "$0" --dialect bash -c 'printf "%(%Z|%z)T\n" 0'; "$0" --dialect bash -c 'TZ=; export TZ; printf "%(%Z|%z)T\n" 0'
TZ= "$0" --dialect dsh -c 'println(0.localText("%Z %z"))'
E
# %s with flags or a width in a job's zone other than the process's: strftime's own %s would go through mktime in the
# process's zone (vp.strftime and tz.c's vp_tbstrftime put the instant in as text: bash's printf and awk pad it as glibc
# pads it, date as GNU date does, zeros by default)
c date-s-zone ZONES='America/New_York Europe/Prague Europe/Moscow' <<'E'
TZ=Europe/Prague "$0" --dialect bash -c 'TZ=America/New_York; export TZ; printf "%(%s|%10s|%-s|%_12s|%%s|%Z|%H)T\n" 0'
TZ=Europe/Prague "$0" -c 'TZ=America/New_York; export TZ; date -d @0 "+%s|%10s|%-s|%_12s|%%s|%Z|%H"'
TZ=Europe/Prague "$0" -c 'TZ=America/New_York; export TZ; date -d @-21600 "+%012s|%-10s|%_%%10s|%Es"; date -d @0 "+X%64sY" | wc -c'
# a clock change back without a DST flag (Moscow, 2014-10-26): mktime of the local time could give the other instant
TZ=Europe/Moscow "$0" -c 'TZ=UTC; export TZ; date -d @1414272600 "+%s|%10s"; "$0" --dialect bash -c "printf \"%(%s|%10s)T\n\" 1414272600"'
# awk's strftime(.., .., 1) in UTC: %s as glibc and gawk give it, mktime in the process's zone
TZ=Europe/Prague "$0" -c "awk 'BEGIN{print strftime(\"%s|%10s\",0,1)}'"
E
c date-parse ZONES='America/New_York Europe/Prague' <<'E'
TZ=America/New_York date -d '2015-03-08 02:30' '+%F %T %Z' 2>&1; TZ=America/New_York date -d '2015-11-01 01:30' '+%F %T %Z' 2>&1; TZ=Europe/Prague date -d '2015-07-01 12:00' +%s; date -d '2015-02-30' 2>&1; date -u -d '1970-01-01 00:00:00 +0100' +%s 2>&1
E
c date-zone-names ZONES='America/New_York Europe/Prague' <<'E'
TZ=Europe/Prague date -d "$(date -u -d @1797371178)" +%s; for z in EDT EST; do TZ=America/New_York date -d "Sun Nov  1 01:30:00 $z 2026" +%s; done; TZ=America/New_York date -d '2026-03-07 12:00 EST +1 month' +%s; TZ=America/New_York date -d '2026-03-08 02:30 EST' 2>&1; TZ=America/New_York touch -t 202611010130 f; date -r f +%s; for z in CEST CET; do TZ=Europe/Prague date -d "Sun Oct 25 02:30:00 $z 2026" +%s; done; TZ=Europe/Prague date -d 'Tue Dec 15 21:46:18 2026' +%s; date -d 'Tue Dec 15 21:46:18 EST 2026' +%s; date -d 'Tue Dec 15 21:46:18 XYZ 2026' 2>&1; echo $?; TZ=America/New_York date -d 'Tue Dec 15 21:46:18 CET 2026' 2>&1; echo $?
# date -u reads the names of the zone it replaced; EST in July under America/New_York is a local name out of season,
# refused as GNU date refuses it, and EST under UTC is RFC 5322's fixed -0500
TZ=Europe/Prague date -u -d "$(TZ=Europe/Prague date -d @1797371178)" +%s; TZ=Europe/Prague date -u -d "$(TZ=Europe/Prague date -d @1784144778)" +%s; TZ=America/New_York date -d 'Wed Jul 15 21:46:18 EST 2026' +%s 2>&1; echo $?; date -d 'Wed Jul 15 21:46:18 EST 2026' +%s
E
c stat-fmt ZONES=Asia/Kolkata <<'E'
touch -d '2001-02-03 04:05:06.123456789' f; stat -c '%y|%Y|%x|%.3Y' f 2>&1; w=$(stat -c %W f); [ "$w" = 0 ] || [ "$w" -gt 1700000000 ]; echo $?; TZ=Asia/Kolkata stat -c '%y' f; ls -l --full-time f | awk '{print $6,$7,$8}'
E
# a missing locale, C or POSIX in LC_ALL or LC_TIME alone: the C names in date (its default format too), awk's
# strftime and ls -l on every C library (a named LC_TIME is followed on glibc only: t/regress.sh date-lctime-*)
c date-locale-c <<'E'
touch -d '2026-03-05 10:00' f; unset LC_ALL
for l in xx_YY.UTF-8 C POSIX; do for v in LC_ALL LC_TIME; do
  { env $v=$l date -d @1781000000; env $v=$l date -d @1781000000 '+%a %A %b %B %p|%c|%x|%X|%r'
    env $v=$l awk 'BEGIN{print strftime("%A %b %c", 1781000000); print strftime("%a %b %e %Y", 0)}'
    env $v=$l ls -l f | awk '{print $6, $7, $8}'; } | tr '\n' '|'; echo; done; done | uniq -c
E
# date -R (--rfc-email), --rfc-3339=date|seconds|ns and -I of the bundled date: GNU date's output byte for byte (the
# golden is GNU coreutils 9.12's), C names in every locale, the zone's offset after -d, -u, -r and DST edges; the last
# of them wins, +FORMAT with one is GNU's error, a bad or ambiguous RES is GNU's message and status 1
c date-rfc ZONES='Europe/Prague America/New_York Asia/Kolkata America/St_Johns' <<'E'
touch -d '2020-02-29 12:34:56.789012345' f
for z in UTC Europe/Prague America/New_York Asia/Kolkata America/St_Johns; do
  for d in @0 '2026-03-29 01:59:59.123456789' '2026-03-29 03:00:00' '2026-10-25 02:30:00 +0100' '2027-11-07 01:30:00 -0500' '2026-03-08 02:30:00 -0500' '2027-01-19 21:04:05.000000001'; do
    for o in -R --rfc-3339=date --rfc-3339=seconds --rfc-3339=ns -Ih -Im -Is -In; do
      TZ=$z date -d "$d" $o; TZ=$z date -u -d "$d" $o; done; done | tr '\n' '|'; echo
  { TZ=$z date -r f -R; TZ=$z date -r f --rfc-3339=ns; TZ=$z date -r f --iso-8601=ns; } | tr '\n' '|'; echo; done
TZ=Asia/Kolkata LC_ALL=de_DE.UTF-8 date -d @1781000000 -R
echo "$(date -d @1.5 --rfc-email)|$(date -d @1.5 --rfc-3339=n)|$(date -d @1.5 --iso-8601=minutes)|$(date -d @1.5 --iso-8601)"
echo "$(date -d @1.5 -R -Is)|$(date -d @1.5 -Is --rfc-3339=s)|$(date -d @1.5 --rfc-822)|$(date -d @1.5 --rfc-2822)"
for o in --rfc-3339=x --rfc-3339= -Iauto -Idx; do date -d @0 $o; echo "/$?"; done 2>&1
date -d @0 -R +%s; echo "/$?"; date -d @0 --rfc-3339=ns +%s 2>&1; echo "/$?"
E
c date-huge <<'E'
date -u -d @67768036191676800 +%Y 2>&1
E
c cal <<'E'
cal 2 2026; cal 9 1752 | head -4
E
c wc-L LC_ALL=C.UTF-8 <<'E'
for c in a é 漢 'é' 😀 '​' '­' '🫨' 'ᅠ' '️' '🇦' '' 'x' '' '' 'ㅤ' '؀' '᠎' '〿' '🯰' '𛀀' '𝅥' '‍' '﻿' '⃝' '͏' 'ᄀ' 'ힰ' '' '' '' '𬺰' '' '' '󠀁' 'Ⴀ' '͸'; do printf '%s' "$c" | od -An -tx1 | tr -d ' \n'; printf '=%s ' "$(printf '%s\n' "$c" | wc -L)"; done; echo
E
c wc-m <<'E'
printf 'é漢😀\377\303x\n' > f; LC_ALL=C.UTF-8 wc -m f; LC_ALL=C wc -m f; LC_ALL=C.UTF-8 wc -c f
E
c fold LC_ALL=C.UTF-8 <<'E'
printf '漢字漢字漢字 ééééé́́́ 😀😀😀\n' | fold -w 4 | tr ' ' _; printf 'a\tb\bc\n' | fold -w 3 | tr '\t' '>'
E
c cut-c LC_ALL=C.UTF-8 <<'E'
echo 'é漢😀xyz' | cut -c 2-3; echo 'é漢😀xyz' | cut -b 1-2 | od -An -tx1
E
c expand LC_ALL=C.UTF-8 <<'E'
printf '漢\tx\né\ty\n' | expand -t 4 | od -c | head -3
E
c paste-col LC_ALL=C.UTF-8 <<'E'
printf '漢字\né\n' > a; printf '1\n2\n' > b; paste a b; paste a b | column -t
E
c ls-q LC_ALL=C.UTF-8 <<'E'
mkdir q && cd q && touch "$(printf 'a\001b')" "$(printf 'c\tx')" "$(printf '\377')" 'é' "$(printf '​')" "$(printf '\360\237\253\250')" "$(printf '͸')"; ls -q | od -c | head; ls -b
E
c ls-q-c LC_ALL=C <<'E'
mkdir q && cd q && touch "$(printf 'a\001b')" 'é' "$(printf '͸')"; ls -q; ls -b
E
c iconv <<'E'
printf 'é€漢\n' | iconv -f UTF-8 -t ISO-8859-1 2>&1 | od -c | head -2; printf 'é€\n' | iconv -f UTF-8 -t ASCII//TRANSLIT 2>&1; echo "/$?"; printf 'é\n' | iconv -f UTF-8 -t UTF-16 | od -An -tx1; printf '\377\n' | iconv -f UTF-8 -t UTF-16LE 2>&1 | od -c|head -2; iconv -l 2>&1 | grep -c "^UTF-8//$"; printf 'a\n' | iconv -f UTF-7 -t UTF-8 2>&1; printf 'é\n' | iconv -c -f UTF-8 -t ASCII; echo "/$?"; printf '\351\n' | iconv -f latin1 -t utf8
E
c iconv-subst <<'E'
{ printf 'a\303\251\342\202\254\346\274\242b\n' | iconv -f UTF-8 -t ISO-8859-1 2>&1; echo "/$?"; } | od -An -c; printf 'caf\303\251 *\n' | iconv -c -f UTF-8 -t ASCII 2>&1; echo "/$?"; printf 'x\342\202\254\n' | iconv -f UTF-8 -t LATIN1 2>&1; echo "/$?"; { printf '\303\251\342\202\254\n' | iconv -c -f UTF-8 -t ISO-8859-1 2>&1; echo "/$?"; } | od -An -c
E
# strerror: glibc's texts on every C library, through strerror and Lua's io (core/compat.c); http's errors take the text
# of the socket's errno (core/mod_http.c: this curl has no strings of its own, so its strerror_r call shows nowhere)
c strerror <<'E'
ln -s lp lp; cat lp; cat /proc/self/mem; "$0" --dialect dsh -c 'try { File("lp").readText() } catch (e) { println(e.message) }'
E
c strerror-http <<'E'
"$0" --dialect dsh -c 'try { http.get("http://127.0.0.1:1/") } catch (e) { println(e.message) }' | sed 's/after [0-9]* ms/after N ms/'
E
c errors <<'E'
cat nonexist; ls nonexist; mkdir d; mkdir d; rmdir /; touch d/x; rmdir d; cat d; cd nonexist; cd d/x; : > /proc/version; ln -s loop loop; cat loop; echo x > /nonexistdir/x; rm d; ./d; touch nx; chmod 644 nx; ./nx; mv d /proc/x; exec 3< nonexist
E
c errors2 <<'E'
x=$(printf '%0300d' 0); cat $x/$x/$x/$x/$x/$x/$x/$x/$x/$x/$x/$x/$x/$x/$x; nonexistcmd; head nonexist; wc nonexist; sort nonexist; cp nonexist y; ln nonexist y; readlink -f /nonexist/x/y; echo $?; realpath nonexist/x; touch -d garbage f; date -d garbage; sleep abc; seq a
E
c dsh-errors <<'E'
exec "$0" --dialect dsh -c 'try { File("nonexist").readText() } catch (e) { println(e.message) }
try { File("/").readText() } catch (e) { println(e.message) }
try { File("/proc/1/mem").readText() } catch (e) { println(e.message) }
try { File("/nonexistdir/x").writeText("x") } catch (e) { println(e.message) }
try { run { cat nonexist } } catch (e) { println(e.message) }'
E
c signals <<'E'
kill -l | tr '\n' ' '; echo; kill -l 11 15 2 34 64 65 2>&1 | tr '\n' ' '; echo; trap -l 2>&1 | head -3; sh -c 'kill -SEGV $$'; echo "st=$?"; sh -c 'kill -TERM $$'; echo "st=$?"; sh -c 'kill -USR1 $$'; echo "st=$?"; sh -c 'kill -RTMIN+3 $$'; echo "st=$?"; sh -c 'kill -ABRT $$'; echo "st=$?"
E
# (ulimit -c 0 and the sed: a core dump note would depend on the host, RLIMIT_CORE and a core_pattern pipe)
c signals-bash <<'E'
ulimit -c 0; "$0" --dialect bash -c 'kill -l' | head -3; D=$0 "$0" --dialect bash -c 'kill -l 34 64 65; "$D" --dialect bash -c "kill -SEGV \$\$"; echo st=$?; (kill -USR2 $BASHPID); echo st=$?; (kill -RTMAX $BASHPID); echo st=$?; x=$(kill -l RTMIN); echo $x' 2>&1 | sed -E 's/(line 1: ) *[0-9]+ /\1PID /; s/ \(core dumped\)//'
E
c getconf <<'E'
getconf PATH; getconf LONG_BIT; getconf PAGESIZE; getconf CHAR_BIT; getconf NAME_MAX /; getconf PATH_MAX /; getconf _POSIX_VERSION; getconf GNU_LIBC_VERSION 2>&1; getconf GNU_LIBPTHREAD_VERSION 2>&1; getconf INT_MAX; getconf NZERO; getconf CLK_TCK; getconf LINE_MAX; getconf _NPROCESSORS_CONF >/dev/null; echo $?
E
c env-order <<'E'
env -i B=1 A=2 C=3 env; env -i Z=1 env A=2 env
E
c sleep-parse <<'E'
sleep 0x0.1 2>&1; echo $?; sleep 1e-2 2>&1; echo $?; sleep inf & kill $!; sleep nan 2>&1; echo $?; sleep 0.01s; echo $?; sleep ' 0' 2>&1; echo $?; sleep 1e400 & kill $! 2>&1
E
c test-num <<'E'
[ ' 12 ' -eq 12 ] && echo a; [ 0x10 -eq 16 ] 2>&1; echo $?; [ 99999999999999999999 -gt 1 ] 2>&1; echo $?; [ -0 -eq 0 ] && echo b; [ +3 -eq 3 ] && echo c; [ '' -eq 0 ] 2>&1; echo $?
E
c head-n <<'E'
seq 20 > f; head -n 0x3 f 2>&1|tr '\n' ' '; echo; head -n ' 2' f 2>&1 | tr '\n' ' '; echo; tail -n +0x12 f 2>&1|tr '\n' ' '; echo; head -c 1e1 f 2>&1; echo; head -n 99999999999999999999 f 2>&1 | wc -l
E
c od-float <<'E'
printf '\232\231\231\231\231\231\271\077\000\000\000\000\000\000\360\177\001\000\000\000\000\000\000\000\000\000\000\000\000\000\370\377' | od -An -tf8; printf '\000\000\300\177\000\000\200\077' | od -An -tf4; printf 'abc' | od -An -tfL 2>&1 | head -2
E
c numfmt <<'E'
numfmt --to=si 1234567 1e3 2>&1; numfmt --to=iec 1048576 1023.5 2>&1; numfmt --from=si 1.5K 1e3 0x10 2>&1; numfmt --grouping 1234567 2>&1; numfmt --format='%.3f' 2.0005 2>&1; numfmt --format="%'f" 1234567 2>&1
E
c du-df <<'E'
mkdir d; head -c 1500000 /dev/zero > d/f; du -sb d/f | cut -f1; du -sk --apparent-size d | cut -f1; ls -lh d | awk 'NR>1{print $5}'
E
c id-users <<'E'
id -un 0 2>&1; id -gn 0 2>&1; echo ~root; id -u nonexistuser 2>&1; [ "$(ls -ld / | awk '{print $3,$4}')" = "$(stat -c '%U %G' /)" ] && echo ls=stat; [ "$(stat -c %U /)" = "$(id -un "$(stat -c %u /)" 2>&1)" ] && echo stat=id; whoami >/dev/null; echo $?; groups root 2>&1|cut -c1-4
E
c xxd-misc <<'E'
printf '%s\n' a é | xxd; printf 'é漢' | rev | od -An -tx1; printf 'b\na\nB\n' | tsort 2>&1 | paste -sd' '; printf 'abc' | strings -n 2; echo é | base64; printf 'x y\n' | xargs -n1 printf '[%s]'; echo
E
c uniq-comm LC_ALL=C.UTF-8 <<'E'
printf 'a\nA\né\nÉ\n' | uniq -i | tr '\n' ' '; echo; printf 'a\nb\n' > x; printf 'B\nb\n' > y; comm x y 2>&1 | tr '\n\t' '|.'; echo; printf 'é1\nÉ1\n' | uniq -i -c | tr '\n' ' '; echo
E
c grep-i LC_ALL=C.UTF-8 <<'E'
printf 'STRASSE\nstraße\nÉcole\nécole\nİ\ni\n' | grep -i 'école' | tr '\n' ' '; echo; printf 'é\nx\n' | grep -c '^.$'; printf '\377\n' | grep -c '^.$'
E
c sed-y LC_ALL=C.UTF-8 <<'E'
echo 'héllo' | sed 's/./X/g; y/X/Y/'; echo 'aé' | sed 's/\(.\)$/[\1]/'; echo 'ÉÀ' | sed 's/.*/\L&/' 2>&1
E
c dsh-num <<'E'
exec "$0" --dialect dsh -c 'println(0.1.toDouble() + 0.2.toDouble(), 1e300.toDouble() * 1e300.toDouble(), 0.toDouble() / 0, -(0.toDouble() / 0), 5e-324.toDouble(), 1e21.toDouble(), 1e-7.toDouble(), 123456789.0.toDouble(), -0.0.toDouble(), pow(2.0.toDouble(), 70), 1.0e15.toDouble(), 1.0e16.toDouble(), 100.0.toDouble())
println("%g %e %.3f %a %.17g %10.4f %G %.0f %.0f %#x %,d %,.2f".format(0.1, 2.5, 2.675.toDouble(), 1, 0.1.toDouble(), 3.14159, 1e-10.toDouble(), 0.5.toDouble(), 2.5.toDouble(), 255, 1234567, 1234567.5))
println("%f %e %g %s".format(0.toDouble()/0, 1e300.toDouble()*1e10.toDouble(), -1e300.toDouble()*1e10.toDouble(), 5e-324.toDouble()))
println(" 1.5 ".toDouble(), "1e400".toDouble(), "-0".toDouble(), "4.9e-324".toDouble(), "2.2250738585072011e-308".toDouble(), "0.1e1".toDouble(), "1_000".toDoubleOrNull(), "0x10".toDoubleOrNull(), "inf".toDoubleOrNull(), "NaN".toDoubleOrNull(), "Infinity".toDoubleOrNull(), "1e".toDoubleOrNull(), ".5".toDoubleOrNull(), "5.".toDoubleOrNull())
println(2.5.roundToInt(), 2.675.decimal(2), (1.0/3).toDouble(), pow(3.0.toDouble(), 0.5), pow(10.toDouble(), -5), math.PI)' 2>&1
E
c dsh-num2 <<'E'
exec "$0" --dialect dsh -c 'println(math.sqrt(2), math.exp(1), math.log10(7), math.sin(1e22.toDouble()), math.cos(1), math.tan(1.5707963267948966), math.atan2(1, -0.0.toDouble()), math.cbrt(27), math.hypot(3, 4), math.asin(2), math.log2(10), math.exp(709.78), math.exp(-745.2), math.sin(1e300.toDouble()), math.acos(-1), math.atan(1e308.toDouble()), pow(2.toDouble(), 0.5), pow(10.toDouble(), 0.1), math.exp(0.5), math.log10(2), math.sin(0.5), math.cos(1e10.toDouble()), math.tan(1e5.toDouble()))' 2>&1
E
# CORE-MATH (spec/16 §6.2): 200,000 inputs per function, linear over a range and (1+t)*2^e over an exponent range, from
# an irrational-step sequence, through dialectsh script (13 functions, its own number text) and awk (6, %.17g); one
# line per function with the count and a hash of the results: correctly rounded, so one golden for every C library
c math-hash <<'E'
P='val f = env.F
val P = []
var q = 1.0.toDouble()
for (k in 0..1074) { P.add(q); q = q / 2 }
val Q = []
q = 1.0.toDouble()
for (k in 0..1023) { Q.add(q); q = q * 2 }
fun p2(e: Int): Double { return if (e < 0) P[-e] else Q[e] }
val R = [exp: [-700, 700, -1000, 8, 1], log: [0, 4, -1074, 1023, 0], log2: [0, 4, -1074, 1023, 0], log10: [0, 4, -1074, 1023, 0],
  sin: [-8, 8, -1000, 1023, 1], cos: [-8, 8, -1000, 1023, 1], tan: [-8, 8, -1000, 1023, 1], asin: [-1, 1, -1074, -1, 1],
  acos: [-1, 1, -1074, -1, 1], atan: [-20, 20, -1074, 1023, 1], atan2: [-20, 20, -500, 500, 1], pow: [0, 4, -20, 20, 0],
  cbrt: [-30, 30, -1074, 1023, 1]]
val r = R[f]
fun gen(i: Int, t: Double): Double {
  if (i % 2 == 0) return r[0] + (r[1] - r[0]) * t
  val x = (1 + t) * p2(r[2] + (i * 7919) % (r[3] - r[2] + 1))
  return if (r[4] == 1 && i % 4 == 3) -x else x
}
val phi = 0.6180339887498949.toDouble()
val rho = 0.4142135623730951.toDouble()
var t = 0.0.toDouble()
var u = 0.0.toDouble()
for (i in 0 until 200000) {
  t += phi; if (t >= 1) t -= 1
  u += rho; if (u >= 1) u -= 1
  val x = gen(i, t)
  val y = when (f) {
    "exp" -> math.exp(x); "log" -> ln(x); "log2" -> math.log2(x); "log10" -> math.log10(x); "sin" -> math.sin(x)
    "cos" -> math.cos(x); "tan" -> math.tan(x); "asin" -> math.asin(x); "acos" -> math.acos(x); "atan" -> math.atan(x)
    "atan2" -> math.atan2(x, gen(i + 1, u)); "pow" -> pow(x, -40 + 80 * u); else -> math.cbrt(x)
  }
  println(y)
}'
A='function gen(i, t,   x) { if (i % 2 == 0) return lo + (hi - lo) * t
  x = (1 + t) * P[emin + (i * 7919) % (emax - emin + 1)]; return (sg && i % 4 == 3) ? -x : x }
BEGIN { q = 1; for (k = 0; k <= 1074; k++) { P[-k] = q; q /= 2 }; q = 1; for (k = 0; k <= 1023; k++) { P[k] = q; q *= 2 }
  if (f == "exp") { lo = -700; hi = 700; emin = -1000; emax = 8; sg = 1 }
  else if (f == "log") { lo = 0; hi = 4; emin = -1074; emax = 1023; sg = 0 }
  else if (f == "sin" || f == "cos") { lo = -8; hi = 8; emin = -1000; emax = 1023; sg = 1 }
  else if (f == "atan2") { lo = -20; hi = 20; emin = -500; emax = 500; sg = 1 }
  else { lo = 0; hi = 4; emin = -20; emax = 20; sg = 0 }
  phi = 0.6180339887498949; rho = 0.4142135623730951
  for (i = 0; i < 200000; i++) { t += phi; if (t >= 1) t -= 1; u += rho; if (u >= 1) u -= 1; x = gen(i, t)
    if (f == "exp") y = exp(x); else if (f == "log") y = log(x); else if (f == "sin") y = sin(x); else if (f == "cos") y = cos(x)
    else if (f == "atan2") y = atan2(x, gen(i + 1, u)); else y = x ^ (-40 + 80 * u)
    printf "%.17g\n", y } }'
D="exp log log2 log10 sin cos tan asin acos atan atan2 pow cbrt"; W="exp log sin cos atan2 pow"
for f in $D; do F=$f "$0" --dialect dsh -c "$P" > d.$f 2>&1 & done; for f in $W; do awk -v f=$f "$A" > a.$f 2>&1 & done; wait
for f in $D; do echo "dsh $f $(wc -l < d.$f) $(sha256sum < d.$f | cut -c1-32)"; done
for f in $W; do echo "awk $f $(wc -l < a.$f) $(sha256sum < a.$f | cut -c1-32)"; done
E
# CORE-MATH's edges: Lua folds a constant x ^ y when it compiles, and that pow must be CORE-MATH's too (glibc rounds
# 2334 ^ 0.1 the other way); math.atan(y) is atan's, equal to atan2(y, 1); a NaN keeps its payload and sign (sin too);
# awk's 2 ^ -1074 is exact (no underflow, so no "out of range"), the inexact 2 ^ -1075 and exp(-745.2) still are
c math-edges DSH_TEST_LUA=1 DL="$W/b/dsh" <<'E'
"$DL" --dialect lua -c 'local a, b, c, d = 2334, 0.1, 0x1.bb948f5c28f5dp+14, 0x1.6666666666666p-1
local function x(...) local t = {} for i, v in ipairs({...}) do t[i] = string.format("%016x", string.unpack("<i8", string.pack("<d", v))) end print(table.concat(t, " ")) end
x(2334 ^ 0.1, a ^ b, 0x1.bb948f5c28f5dp+14 ^ 0x1.6666666666666p-1, c ^ d)
x(math.atan(0x1.8p-3), math.atan(0x1.8p-3, 1), math.atan(-3, -4))
local p = string.unpack("<d", string.pack("<i8", 0x7ff8000000000123))
x(math.sin(p), math.cos(p), math.exp(p), p ^ 2, math.atan(p))'
awk 'BEGIN { print 2 ^ -1074; print 2 ^ -1075; print exp(-745.2); print 2 ^ -1022 }'
echo -nan | awk '{ print sin($1), cos($1), exp($1) }'
E
c dsh-time <<'E'
exec "$0" --dialect dsh -c 'println(0.utcText(), 1781234567.utcText("%a %A %b %B|%e|%Z|%z|%:z|%j|%s"), (-62135596800).utcText(), 253402300799.utcText())
println(1781234567.localText("%F %T %Z %z"), "2026-06-12T03:22:47Z".toEpoch(), "12/Jun/2026:03:22:47 +0000".toEpoch("%d/%b/%Y:%H:%M:%S %z"))' 2>&1
E
c dsh-time-tz TZ=EST5EDT,M3.2.0,M11.1.0 <<'E'
exec "$0" --dialect dsh -c 'println(1783000000.localText("%F %T %Z %z"), 1767225600.localText("%F %T %Z %z"))' 2>&1
E
c dsh-time-tz2 ZONES=Europe/Prague TZ=:Europe/Prague <<'E'
exec "$0" --dialect dsh -c 'println(1783000000.localText("%F %T %Z %z"), 1767225600.localText("%F %T %Z %z"))' 2>&1; date -d @1783000000 '+%F %T %Z %z'
E
c dsh-str LC_ALL=C.UTF-8 <<'E'
exec "$0" --dialect dsh -c 'println("straße".uppercase(), "İI".lowercase(), "ΣΑΣ".lowercase(), "ǅ".uppercase(), "é漢😀".length, "%-5s|%5s|".format("漢", "é"), "é".padStart(3, "."), ["b", "B", "a", "é", "e", "Z"].sorted(), ["b", "B", "é", "e"].sortedBy { it.lowercase() })' 2>&1
E
c dsh-str-c LC_ALL=C <<'E'
exec "$0" --dialect dsh -c 'println("straße".uppercase(), "é漢😀".length, ["b", "B", "a", "é", "e", "Z"].sorted())' 2>&1
E
c dsh-glob <<'E'
mkdir g && cd g && touch b B a A é e _x 1 10 2 Z; exec "$0" --dialect dsh -c 'println(glob("*"), File(".").listFiles(), run { ls }.lines())' 2>&1
E
c bash-printf <<'E'
exec "$0" --dialect bash -c 'printf "%g %a %q %(%F %T)T %s\n" 0.1 1 "a b" 0 x; printf -v v "%5.2f" 2.675; echo "$v"; echo $(( 2**63 )) $(( 10/3 )); x=é漢; echo ${#x}; printf "%q\n" "$(printf "\xff\x01é")"; LC_ALL=C.UTF-8; printf "%q\n" "$(printf "é​")"'
E
c bash-time <<'E'
exec "$0" --dialect bash -c 'TZ=UTC; printf "%(%c|%x|%X|%Z|%z|%P|%k|%l|%Y|%F)T\n" 1781234567; export TZ=EST5EDT,M3.2.0,M11.1.0; printf "%(%F %T %Z %z)T\n" 1783000000'
E
c bash-time-zone ZONES=Europe/Prague <<'E'
exec "$0" --dialect bash -c 'TZ=:Europe/Prague; printf "%(%F %T %Z %z)T\n" 1783000000'
E
c ps1 <<'E'
exec "$0" --dialect bash -c 'TZ=UTC; PS1="\\D{%P %k %l %%}"; echo "${PS1@P}"' | sed 's/^[ap]m /xm /; s/ *[0-9][0-9]*/ N/g'
E
c nu-num <<'E'
exec "$0" --dialect nu -c 'print (0.1 + 0.2); print (1e300 * 1e300); print (2 ** 0.5); print ("1e3" | into float); print (1.5 | into string); print (0.000001); print (1e21); print (123456789.123456789)' 2>&1
E
c jq-num <<'E'
echo '[0.1, 1e1000, -0, 1.5e-7, 100000000000000000000, 3.0, 1e17, 0.30000000000000004, 5e-324]' | jq -c '., (.[0]+0.2), (1/3), (.[] | tostring)' 2>&1 | tr '\n' ' '; echo; echo '"1.5e3"' | jq 'tonumber' ; jq -n '"\(1e1000) \(nan) \(-1e1000)", (infinite|tostring), ([nan]|tostring), (now|type), (0|todate), (1781234567|strftime("%c|%x|%a %b|%Z")), ("2026-06-12T03:22:47Z"|fromdate), (1781234567|gmtime|mktime), (1781234567.5|todate), ("10:15 2026" | strptime("%H:%M %Y") | mktime)' 2>&1 | tr '\n' ' '; echo
E
c make-num <<'E'
printf 'all:\n\t@echo $(words a b) $(shell printf "%%g" 0.1)\n' > Makefile; exec "$0" --dialect make -f Makefile 2>&1
E
c getopt <<'E'
mkdir d; touch d/b d/a; ls d -1 | tr '\n' ' '; echo; printf 'b\na\n' > f; sort f -r | tr '\n' ' '; echo; head f -n 1; ls -- -x 2>&1; ls -Z9 2>&1 | head -1; echo $?
E
# cat's GNU -A -E -T -v -e -t (M- and ^ notation, ^M$ for a CR before a newline, also across files), grep --label and
# a bad context length under -P, date's refusal of -D (GNU date has none): the bundled utilities' own, not the host's
c fallback-gaps <<'E'
printf 'a\tb\001\177\200\211\212\237\240\377\r\nc\rd\r\n\r' > in; printf '\r' > cr
for o in -A -E -T -v -e -t; do cat $o in cr in | od -An -c; done
printf 'a\n' | grep --label=L -H a; printf 'a\n' | grep --label=L -Pc a - in; echo a | grep -P -A .5 a; echo $?
date -D '%Y' -d 2023; echo $?
E
exit $bad
