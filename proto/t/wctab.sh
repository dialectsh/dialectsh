#!/bin/sh
# SPDX-License-Identifier: MIT
# Character classes and case outside ASCII: t/wctab.sh [dsh]. First core/wctab.c by itself (dialectsh's own tables, which
# a Bionic build uses in place of the C library's; t/wctab.c), every character against t/wctab.golden, which is
# glibc's answer; that part is skipped without a C compiler or a C.UTF-8 locale. Then the binary, whichever tables it was
# built with: grep, sed, awk, sort and the shell's patterns and ${x^^}.
# To record the golden again, in Debian 13 from this directory: cc -DLIBC -o /tmp/w wctab.c && /tmp/w > wctab.golden. MIT
H=$(cd "$(dirname "$0")" && pwd); D=$(realpath "${1:-$H/../build/dsh}"); bad=0
P=$H/../../third_party/pcre2-10.45/src
T=$(mktemp -d) && cd "$T" || exit 1
trap 'cd /; rm -rf "$T"' 0
ln -s "$D" dsh # (its Lua dialect, which a release build refuses without DSH_TEST_LUA)
DSH_TEST_LUA=1 GEN=$H/../core/mkwidth.lua WIDTHS=$H/../lib/pure/width.lua ./dsh --dialect lua -c '
  arg = {os.getenv("WIDTHS"), "width.h"} dofile(os.getenv("GEN"))'
if ! ${CC:-cc} -O1 -w -D_GNU_SOURCE -DHAVE_CONFIG_H -DPCRE2_CODE_UNIT_WIDTH=8 -I"$P" -I"$T" -o tab "$H/wctab.c" "$H/../core/wctab.c" \
  "$P/pcre2_ucd.c" "$P/pcre2_tables.c" 2> cc.err; then
  if ${CC:-cc} --version > /dev/null 2>&1; then echo "BAD tables: they do not compile"; cat cc.err; bad=1
  else echo "skip tables: no C compiler"; fi
else
  ./tab > got; st=$?
  if [ $st = 3 ]; then echo "skip tables: no C.UTF-8 locale"
  elif [ $st = 0 ] && cmp -s got "$H/wctab.golden"; then echo "ok tables: every character as glibc 2.41"
  else echo "BAD tables: status $st"; diff got "$H/wctab.golden"; bad=1; fi
fi
# c LOCALE NAME WANT SCRIPT
c() {
  got=$(LC_ALL=$1 "$D" --dialect bash -c "$4" 2>&1); r="$2 ($1)"
  if [ "$got" = "$3" ]; then echo "ok $r"; else echo "BAD $r: got '$got', want '$3'"; bad=1; fi
}
u=C.UTF-8
c $u 'grep -i' 'aé' "printf 'aé\n' | grep -i AÉ"
c $u 'grep -Fi' 'aé' "printf 'aé\n' | grep -Fi AÉ"
c $u 'grep class' 1 "printf 'é\n1\n' | grep -c '^[[:alpha:]]\$'"
c $u 'grep -w' '' "printf 'añb\n' | grep -w a"
c $u 'sed case' 'ÜNÏ ÑANDÚ ünï' "echo 'Ünï ñandú Ünï' | sed -E 's/(.*) (.*)/\U\1\E \L\2/'"
c $u 'sed \w' 'wörld Hello 12' "echo 'Hello wörld 12' | sed -E 's/(\w+) (\w+)/\2 \1/'"
c $u 'awk' 'ÀΣЖ 1' "echo àσж | awk '{print toupper(\$0), /^[[:lower:]]+\$/}'"
c $u 'sort -fu' 1 "printf 'É\né\n' | sort -fu | wc -l"
c $u 'wc -L' '6 5' "echo \$(printf '日本né\n' | wc -L) \$(printf 'ne\xcc\x81日n\n' | wc -L)"
c $u 'ls -C' 'ab  é  日本  日本é' "mkdir ls && cd ls && touch ab é 日本 日本é && ls -C -w 30"
c $u 'expansion' 'ÉA Éa éa' 'x=éa y=ÉA; echo ${x^^} ${x^} ${y,,}'
c $u 'patterns' 'alpha upper regex nocase' 'case é in [[:alpha:]]) echo -n "alpha ";; esac
[[ É == [[:upper:]] ]] && echo -n "upper "; [[ é =~ ^[[:alpha:]]$ ]] && echo -n "regex "
shopt -s nocasematch; [[ É == é ]] && echo nocase'
c C 'grep class' 0 "printf 'é\n' | grep -c '[[:alpha:]]'"
c C 'expansion' 'éA' 'x=éa; echo ${x^^}'
exit $bad
