-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- gzipzs.lua: the gzip companion scripts (MIT): zgrep, zegrep, zfgrep, zdiff, zcmp,
-- zless, zmore, znew, zforce and gzexe. Written for Appubox from a behaviour description of Debian 13's
-- tools. gzipcli.zscript runs each text as `sh -c TEXT PATH ARGS...` (the slot's sh), so
-- $0 is the path the command was found at. External tools (gzip, grep, diff, cmp, mv, ln, rm, ...) are found on
-- PATH: the tests put fault-injecting shims first there.
local COMMON = [==[
# shared by every z* script (MIT)
zversion() {
  printf '%s (gzip) 1.13\n' "$1"
  printf '%s\n' 'dialectsh: the gzip companion scripts, originally written for Appubox.' \
    'License MIT; provided without warranty.'
}
# zq_add WORD: append WORD, single-quoted for eval, to $zq_list (newlines and quotes kept)
zq_add() {
  zq_s=$1 zq_r=
  while :; do
    case $zq_s in
      *\'*) zq_r=$zq_r${zq_s%%\'*}\'\\\'\'; zq_s=${zq_s#*\'} ;;
      *) break ;;
    esac
  done
  zq_list="$zq_list '$zq_r$zq_s'"
}
]==]

local ZGREP = [==[
zg_usage() {
  case $0 in   # zegrep and zfgrep are zgrep -E and zgrep -F, and say zgrep
    */zegrep|*/zfgrep) zg_me=${0%/*}/zgrep ;; zegrep|zfgrep) zg_me=zgrep ;; *) zg_me=$0 ;;
  esac
  cat <<ZEOF
Usage: $zg_me [OPTION]... [-e] PATTERN [FILE]...
Run grep on the uncompressed contents of each FILE. Anything gzip -d can read
(gzip, compress, pack) is decompressed first; other files are searched as they are.
With no FILE, or when FILE is -, standard input is searched.

The OPTIONs are grep's and are passed on to it. Refused, because they walk
directories or change the line separator: -r, -R, -d, -z, -Z, --include,
--exclude, --exclude-from and --exclude-dir.

      --help     print this help and exit
      --version  print version information and exit

Exit status: 0 when a line was selected, 1 when none was, 2 on any error.
ZEOF
}
zg_nosup() { printf '%s: %s: option not supported\n' "$0" "$1" >&2; exit 2; }
zg_needarg() { printf '%s: %s option requires an argument\n' "$0" "$1" >&2; exit 2; }
# -f -: the patterns are zgrep's standard input, read once into a file of their own (grep's standard input is
# the decompressed data)
zg_stdpat() {
  if [ -z "${zg_ptmp-}" ]; then
    zg_ptmp=$(mktemp) || exit 2
    trap 'rm -f "$zg_ptmp"' EXIT; trap 'exit 2' HUP INT TERM
    cat > "$zg_ptmp" || exit 2
  fi
}
zq_list= zg_pat= zg_ptmp=
while [ $# -gt 0 ]; do
  case $1 in
    --) shift; break ;;
    --help) zg_usage; exit 0 ;;
    --version) zversion zgrep; exit 0 ;;
    --recursive|--dereference-recursive|--directories|--directories=*|--exclude|--exclude=*|--exclude-from|--exclude-from=*|--exclude-dir|--exclude-dir=*|--include|--include=*|--null|--null-data)
      zg_nosup "$1" ;;
    --file)
      [ $# -ge 2 ] || zg_needarg "$1"
      zg_v=$2; [ "x$zg_v" = x- ] && { zg_stdpat; zg_v=$zg_ptmp; }
      zq_add "$1"; zq_add "$zg_v"; zg_pat=1; shift ;;
    --file=-) zg_stdpat; zq_add "--file=$zg_ptmp"; zg_pat=1 ;;
    --regexp)
      [ $# -ge 2 ] || zg_needarg "$1"
      zq_add "$1"; zq_add "$2"; zg_pat=1; shift ;;
    --regexp=*|--file=*) zq_add "$1"; zg_pat=1 ;;
    --max-count|--label|--after-context|--before-context|--context|--binary-files|--devices|--group-separator)
      [ $# -ge 2 ] || zg_needarg "$1"
      zq_add "$1"; zq_add "$2"; shift ;;
    --*) zq_add "$1" ;;
    -?*)
      zg_rest=${1#-}
      while [ -n "$zg_rest" ]; do
        zg_c=${zg_rest%"${zg_rest#?}"}; zg_rest=${zg_rest#?}
        case $zg_c in
          [efmABC])
            if [ -z "$zg_rest" ]; then
              [ $# -ge 2 ] || zg_needarg "-$zg_c"
              zg_rest=$2; shift
            fi
            [ "$zg_c$zg_rest" = f- ] && { zg_stdpat; zg_rest=$zg_ptmp; }
            zq_add "-$zg_c"; zq_add "$zg_rest"; zg_rest=
            case $zg_c in [ef]) zg_pat=1 ;; esac ;;
          d) zg_nosup -d ;;
          [rRzZ]) zg_nosup "-$zg_c" ;;
          *) zq_add "-$zg_c" ;;
        esac
      done ;;
    *) break ;;
  esac
  shift
done
if [ -z "$zg_pat" ]; then
  [ $# -gt 0 ] || { printf "%s: missing pattern; try \`%s --help' for help\n" "$0" "$0" >&2; exit 2; }
  zq_add -e; zq_add "$1"; shift
fi
zg_opts=$zq_list
zg_pre=${zg_mode-}
[ $# -gt 0 ] || set -- -
[ $# -gt 1 ] && zg_pre="$zg_pre -H"
zg_res=1
exec 3>&1
for zg_f; do
  zq_list=
  [ "x$zg_f" = x- ] || zq_add "--label=$zg_f"
  zg_st=$( { { gzip -cdfq -- "$zg_f" 3>&- 4>&-; echo "z$?" >&4; } |
             { eval "grep $zg_pre $zq_list $zg_opts" 3>&- 4>&-; echo "g$?" >&4; }; } 4>&1 1>&3 )
  for zg_w in $zg_st; do
    case $zg_w in
      z0|z2) ;;   # done, or a warning gzip -q kept quiet
      z*) [ "${zg_w#z}" -gt 128 ] || zg_res=2 ;;   # a signal: grep stopped reading (-q, -l, -m)
      g0) [ $zg_res = 1 ] && zg_res=0 ;;
      g1) ;;
      *) zg_res=2 ;;
    esac
  done
done
exit $zg_res
]==]

local ZDIFF = [==[
# zd_prog (diff or cmp) and zd_name (zdiff or zcmp) are set before this text
zd_usage() {
  cat <<ZEOF
Usage: $0 [OPTION]... FILE1 [FILE2]
Compare two files with $zd_prog, decompressing those with a compressed-file
suffix (.gz, -gz, .z, -z, .Z, .tgz, ...) on the way. With FILE1 alone, it is
compared with its own uncompressed name (FILE1 without the suffix).
Every OPTION is handed to $zd_prog as it stands.

      --help     print this help and exit
      --version  print version information and exit

Exit status is $zd_prog's: 0 for no difference, 1 for a difference, 2 on trouble.
ZEOF
}
# messages are zdiff's, also when run as zcmp
case $0 in */*) zd_me=${0%/*}/zdiff ;; *) zd_me=zdiff ;; esac
[ "$zd_name" = zdiff ] && zd_me=$0
# zd_stem NAME: zd_s = NAME without its compressed-file suffix; false without one
zd_stem() {
  case $1 in
    *[-.]gz|*.xz|*.lz) zd_s=${1%???} ;;
    *[-.][zZ]) zd_s=${1%??} ;;
    *.bz2|*.zst|*.tgz|*.taz) zd_s=${1%????} ;;
    *.lzma) zd_s=${1%?????} ;;
    *) return 1 ;;
  esac
}
zq_list=
zd_opts= zd_ops= zd_n=0 zd_end=
for zd_a; do
  if [ -z "$zd_end" ]; then
    case $zd_a in
      --help) zd_usage; exit 0 ;;
      --version) zversion "$zd_name"; exit 0 ;;
      --) zd_end=1; continue ;;
    esac
  fi
  if [ -n "${zd_want-}" ]; then           # the argument of -C, -D, -F, -I, -S, -U, -W, -X, -x
    zq_list=$zd_opts; zq_add "$zd_a"; zd_opts=$zq_list; zd_want=; continue
  fi
  case $zd_end$zd_a in
    -[CDFISUWXx]) zq_list=$zd_opts; zq_add "$zd_a"; zd_opts=$zq_list; zd_want=1 ;;
    -?*) zq_list=$zd_opts; zq_add "$zd_a"; zd_opts=$zq_list ;;
    *) zq_list=$zd_ops; zq_add "$zd_a"; zd_ops=$zq_list; zd_n=$((zd_n + 1)) ;;
  esac
done
eval "set -- $zd_ops"
case $# in
  0) printf '%s: missing operand\n' "$zd_me" >&2; exit 2 ;;
  1|2) ;;
  *) printf "%s: extra operand '%s'\n" "$zd_me" "$3" >&2; exit 2 ;;
esac
for zd_a; do
  [ -n "$zd_a" ] || { printf '%s: empty file name\n' "$zd_me" >&2; exit 2; }
done
zd_open() {   # zd_open NAME: NAME can be read, or a message and status 2
  [ "x$1" = x- ] && return 0
  [ -r "$1" ] && return 0
  if [ -e "$1" ]; then printf '%s: %s: Permission denied\n' "$zd_me" "$1" >&2
  else printf '%s: %s: No such file or directory\n' "$zd_me" "$1" >&2; fi
  exit 2
}
zd_f1=$1
if [ $# -eq 1 ]; then
  zd_stem "$1" || { printf '%s: %s: unknown compressed file extension\n' "$zd_me" "$1" >&2; exit 2; }
  zd_open "$1"
  zd_f2=$zd_s zd_c1=1 zd_c2=
else
  zd_f2=$2 zd_c1= zd_c2=
  zd_stem "$1" && zd_c1=1
  zd_stem "$2" && zd_c2=1
  zd_open "$1"; zd_open "$2"
fi
zq_list=; zq_add "$zd_f1"; zd_q1=$zq_list
zq_list=; zq_add "$zd_f2"; zd_q2=$zq_list
exec 3>&1
if [ -n "$zd_c1" ] && [ -n "$zd_c2" ]; then   # FILE1 on /dev/fd/5, FILE2 on standard input
  zd_st=$( { { gzip -cdfq -- "$zd_f1" 3>&- 4>&-; echo "z$?" >&4; } |
             { { gzip -cdfq -- "$zd_f2" 3>&- 4>&- 5<&-; echo "z$?" >&4; } |
               { eval "$zd_prog $zd_opts /dev/fd/5 -" 3>&- 4>&-; echo "p$?" >&4; }; } 5<&0; } 4>&1 1>&3 )
elif [ -n "$zd_c1" ]; then
  zd_st=$( { { gzip -cdfq -- "$zd_f1" 3>&- 4>&-; echo "z$?" >&4; } |
             { eval "$zd_prog $zd_opts - $zd_q2" 3>&- 4>&-; echo "p$?" >&4; }; } 4>&1 1>&3 )
elif [ -n "$zd_c2" ]; then
  zd_st=$( { { gzip -cdfq -- "$zd_f2" 3>&- 4>&-; echo "z$?" >&4; } |
             { eval "$zd_prog $zd_opts $zd_q1 -" 3>&- 4>&-; echo "p$?" >&4; }; } 4>&1 1>&3 )
else
  exec 3>&-
  eval "exec $zd_prog $zd_opts $zd_q1 $zd_q2"
fi
zd_res=2
for zd_w in $zd_st; do
  case $zd_w in p*) zd_res=${zd_w#p} ;; esac
done
for zd_w in $zd_st; do
  case $zd_w in z0) ;; z*) zd_res=2 ;; esac   # a failed or killed decompression is trouble
done
exit $zd_res
]==]

local ZLESS = [==[
for zl_a; do
  case $zl_a in
    --help)
      cat <<ZEOF
Usage: $0 [OPTION]... [FILE]...
Page through FILEs with less, showing compressed ones uncompressed: less is
told to read every file through 'gzip -cdfq', so plain files show as they are.
The OPTIONs are less's own. This needs a less that honours LESSOPEN.

      --help     print this help and exit
      --version  print version information and exit
ZEOF
      exit 0 ;;
    --version) zversion zless; exit 0 ;;
    --) break ;;
    -?*) ;;
    *) break ;;
  esac
done
# open each file here first: less reads it through the host's gzip, outside any policy of this shell
# (a file that does not exist is left to less and gzip, a pipe is not opened: it would block)
zl_st=0 zl_nf=0 zl_kept=0
for zl_a; do
  shift
  case $zl_a in
    -?*) set -- "$@" "$zl_a" ;;
    *) zl_nf=$((zl_nf + 1))
       if [ -e "$zl_a" ] && [ ! -p "$zl_a" ] && ! { command : < "$zl_a"; } 2>/dev/null; then
         printf '%s: %s: cannot open: not permitted or not readable\n' "$0" "$zl_a" >&2; zl_st=1
       else set -- "$@" "$zl_a"; zl_kept=$((zl_kept + 1)); fi ;;
  esac
done
LESSOPEN='|-gzip -cdfq -- %s'
export LESSOPEN
[ $zl_nf = 0 ] || [ $zl_kept -gt 0 ] || exit 1
less "$@"; zl_rc=$?
[ $zl_st = 0 ] || exit 1
exit $zl_rc
]==]

local ZMORE = [==[
while [ $# -gt 0 ]; do
  case $1 in
    --help)
      cat <<ZEOF
Usage: $0 [OPTION]... [FILE]...
Show FILEs one screenful at a time with more, decompressing those gzip -d can
read. With no FILE, or when FILE is -, standard input is shown. When the
output is not a terminal the text is written straight through; several
FILEs then each get a three-line header with the name.

      --help     print this help and exit
      --version  print version information and exit
ZEOF
      exit 0 ;;
    --version) zversion zmore; exit 0 ;;
    --) shift; break ;;
    -?*) printf "%s: %s: unknown option; try '%s --help' for help\n" "$0" "$1" "$0" >&2; exit 1 ;;
    *) break ;;
  esac
done
[ $# -gt 0 ] || set -- -
zm_body() {
  for zm_f; do
    [ $# -gt 1 ] && printf '::::::::::::::\n%s\n::::::::::::::\n' "$zm_f"
    gzip -cdfq -- "$zm_f" 2>&1 || :
  done
}
zm_st=0
for zm_f; do
  shift
  if [ "$zm_f" = - ] || [ -p "$zm_f" ] || [ ! -e "$zm_f" ]; then set -- "$@" "$zm_f"
  elif { command : < "$zm_f"; } 2>/dev/null; then set -- "$@" "$zm_f"
  else printf '%s: %s: cannot open: not permitted or not readable\n' "$0" "$zm_f" >&2; zm_st=1; fi
done
[ $# -gt 0 ] || exit $zm_st
if [ -t 1 ]; then zm_body "$@" | more
else zm_body "$@"; fi
exit $zm_st
]==]

local ZFORCE = [==[
zf_usage() {
  cat <<ZEOF
Usage: $0 [FILE]...
Give each gzip-compressed FILE whose name lacks a gzip suffix the name FILE.gz,
so that gzip will not compress it a second time. Names already ending in .gz,
-gz, .z, -z, .tgz or .taz are left alone, and so is data gzip cannot list.
An existing FILE.gz is never replaced.

      --help     print this help and exit
      --version  print version information and exit
ZEOF
}
[ $# -gt 0 ] || { printf '%s: invalid number of operands; try `%s --help'"'"' for help\n' "$0" "$0" >&2; exit 1; }
zf_res=0
zf_exists() { printf 'zforce: %s already exists; not overwritten\n' "$1" >&2; zf_res=1; }
for zf_f; do
  case $zf_f in
    --help) zf_usage; exit 0 ;;
    --version) zversion zforce; exit 0 ;;
    *[-.]gz|*[-.]z|*.t[ag]z) continue ;;
  esac
  if [ ! -f "$zf_f" ]; then printf 'zforce: %s not a file\n' "$zf_f" >&2; zf_res=1; continue; fi
  gzip -lv -- "$zf_f" > /dev/null 2>&1 || continue
  zf_g=$zf_f.gz
  if [ -e "$zf_g" ] || [ -L "$zf_g" ]; then zf_exists "$zf_g"; continue; fi
  # publish without ever replacing: a hard link fails on an existing name (also one made after the check)
  if ln -T -- "$zf_f" "$zf_g" 2> /dev/null; then
    if ! rm -f -- "$zf_f"; then
      rm -f -- "$zf_g"
      printf 'zforce: %s: cannot rename to %s\n' "$zf_f" "$zf_g" >&2; zf_res=1; continue
    fi
  elif [ -e "$zf_g" ] || [ -L "$zf_g" ]; then
    zf_exists "$zf_g"; continue
  else   # no hard links here (Android shared storage): a rename that refuses to replace
    mv -n -T -- "$zf_f" "$zf_g" 2> /dev/null
    if [ -e "$zf_f" ] || [ -L "$zf_f" ]; then
      if [ -e "$zf_g" ] || [ -L "$zf_g" ]; then zf_exists "$zf_g"
      else printf 'zforce: %s: cannot rename to %s\n' "$zf_f" "$zf_g" >&2; zf_res=1; fi
      continue
    fi
  fi
  printf '%s -- replaced with %s\n' "$zf_f" "$zf_g"
done
exit $zf_res
]==]

local ZNEW = [==[
zn_usage() {
  cat <<ZEOF
Usage: $0 [OPTION]... [FILE]...
Turn compress(1) files (FILE.Z) into gzip files (FILE.gz). FILE may be named
with or without its .Z. The new file gets the mode and time of the old one,
and the .Z is removed only once FILE.gz is in place.

  -f   replace an existing FILE.gz
  -t   test FILE.gz before the .Z is removed
  -v   report each file and its compression ratio
  -9   compress as small as gzip can
  -P   decompress straight into gzip, with no uncompressed copy on disk
  -K   leave FILE.Z alone when it is smaller than FILE.gz in bytes
      --help     print this help and exit
      --version  print version information and exit
ZEOF
}
zn_force= zn_test= zn_verbose= zn_lvl= zn_pipe= zn_keep=
while [ $# -gt 0 ]; do
  case $1 in
    --help) zn_usage; exit 0 ;;
    --version) zversion znew; exit 0 ;;
    --*) ;;
    -*)
      zn_rest=${1#-}
      while [ -n "$zn_rest" ]; do
        case $zn_rest in
          f*) zn_force=1 ;; t*) zn_test=1 ;; v*) zn_verbose=1 ;;
          9*) zn_lvl=-9 ;; P*) zn_pipe=1 ;; K*) zn_keep=1 ;;
        esac
        zn_rest=${zn_rest#?}
      done ;;
    *) break ;;
  esac
  shift
done
[ $# -gt 0 ] || { printf '%s: invalid number of operands; try `%s --help'"'"' for help\n' "$0" "$0" >&2; exit 1; }
zn_res=0
zn_fail() { printf '%s\n' "$1"; zn_res=1; }
zn_exists() { printf 'gzip: %s already exists; not overwritten\n' "$1" >&2; }
# zn_one FILE: one .Z to .gz; the new file is made under a temporary name of its own in the same directory
zn_one() {
  zn_n=${1%.Z}; zn_z=$zn_n.Z; zn_g=$zn_n.gz
  [ -f "$zn_z" ] || { zn_fail "$zn_z not found"; return; }
  if [ -z "$zn_force" ] && { [ -e "$zn_g" ] || [ -L "$zn_g" ]; }; then
    zn_exists "$zn_g"; zn_fail "error while recompressing $zn_z"; return
  fi
  case $zn_n in */*) zn_d=${zn_n%/*}; [ -n "$zn_d" ] || zn_d=/ ;; *) zn_d=. ;; esac
  zn_t=$(mktemp "$zn_d/.znewXXXXXX") || { zn_fail "error while recompressing $zn_z"; return; }
  zn_msg=
  if [ -z "$zn_pipe" ]; then
    # the uncompressed file under its own name, so gzip records that name (and reports it with -v)
    if ! gzip -d -k -- "$zn_z"; then rm -f -- "$zn_t"; zn_fail "error while uncompressing $zn_z"; return; fi
    if [ -n "$zn_verbose" ]; then zn_msg=$(gzip $zn_lvl -v -c -- "$zn_n" 2>&1 > "$zn_t"); zn_s=$?
    else zn_msg=$(gzip $zn_lvl -c -- "$zn_n" 2>&1 > "$zn_t"); zn_s=$?; fi
    rm -f -- "$zn_n"
    if [ $zn_s -ne 0 ]; then
      [ -z "$zn_msg" ] || printf '%s\n' "$zn_msg" >&2
      rm -f -- "$zn_t"; zn_fail "error while recompressing $zn_z"; return
    fi
    [ -n "$zn_verbose" ] || [ -z "$zn_msg" ] || printf '%s\n' "$zn_msg" >&2
  else
    zn_v=; [ -z "$zn_verbose" ] || zn_v=-v
    zn_st=$( { { gzip -d -c -- "$zn_z" 4>&-; echo "d$?" >&4; } |
               { gzip $zn_lvl $zn_v -c > "$zn_t" 4>&-; echo "c$?" >&4; }; } 4>&1 )
    case $(echo $zn_st) in
      "d0 c0"|"c0 d0") ;;   # both gzip runs succeeded
      *) rm -f -- "$zn_t"; zn_fail "error while recompressing $zn_z"; return ;;
    esac
  fi
  # mode and time of the .Z (stat, not chmod --reference, which BusyBox lacks)
  if ! chmod "$(stat -c %a -- "$zn_z")" "$zn_t" || ! touch -r "$zn_z" "$zn_t"; then
    rm -f -- "$zn_t"; zn_fail "error while recompressing $zn_z"; return
  fi
  if [ -n "$zn_test" ] && ! gzip -t < "$zn_t"; then
    rm -f -- "$zn_t"; zn_fail "error while testing $zn_g, $zn_z unchanged"; return
  fi
  if [ -n "$zn_keep" ]; then
    zn_zs=$(wc -c < "$zn_z"); zn_gs=$(wc -c < "$zn_t")
    if [ "$(((zn_zs + 1023) / 1024))" -lt "$(((zn_gs + 1023) / 1024))" ]; then
      rm -f -- "$zn_t"; printf '%s smaller than %s -- unchanged\n' "$zn_z" "$zn_g"; return
    fi
  fi
  if [ -n "$zn_force" ]; then
    if ! mv -f -T -- "$zn_t" "$zn_g"; then
      rm -f -- "$zn_t"; zn_fail "error while recompressing $zn_z"; return
    fi
  elif ln -T -- "$zn_t" "$zn_g" 2> /dev/null; then   # fails on any existing name, also one made meanwhile
    rm -f -- "$zn_t"
  elif [ -e "$zn_g" ] || [ -L "$zn_g" ]; then
    rm -f -- "$zn_t"; zn_exists "$zn_g"; zn_fail "error while recompressing $zn_z"; return
  else   # no hard links here (Android shared storage): a rename that refuses to replace
    mv -n -T -- "$zn_t" "$zn_g" 2> /dev/null
    if [ -e "$zn_t" ]; then
      rm -f -- "$zn_t"
      if [ -e "$zn_g" ] || [ -L "$zn_g" ]; then zn_exists "$zn_g"; fi
      zn_fail "error while recompressing $zn_z"; return
    fi
  fi
  rm -f -- "$zn_z"
  [ -z "$zn_msg" ] || [ -z "$zn_verbose" ] || printf '%s -- replaced with %s\n' "${zn_msg% -- replaced with stdout}" "$zn_g" >&2
}
for zn_f; do zn_one "$zn_f"; done
exit $zn_res
]==]

local GZEXE = [==[
zx_usage() {
  cat <<ZEOF
Usage: $0 [OPTION] FILE...
Shrink executables: each FILE becomes a small shell script followed by the
gzip-compressed program, which it unpacks into a temporary directory and runs
with the same arguments. The untouched original is kept as FILE~.

  -d         turn such scripts back into the original programs (FILE~ then
             keeps the compressed form)
      --help     print this help and exit
      --version  print version information and exit
ZEOF
}
# The header: line 2 is skip=N, the gzip data starts after line N (the layout Debian's gzexe also uses).
zx_header() {
  cat <<'ZEOF'
#!/bin/sh
skip=11
# made by gzexe: the program follows as gzip data after line 11
zx_d=`mktemp -d "${TMPDIR:-/tmp}/gzexeXXXXXX"` || exit 1
trap 'rm -rf "$zx_d"' 0
trap 'exit 129' 1; trap 'exit 130' 2; trap 'exit 141' 13; trap 'exit 143' 15
zx_p=$zx_d/${0##*/}
tail -n +$((skip + 1)) < "$0" | gzip -cd > "$zx_p" || { echo "$0: cannot unpack the program" >&2; exit 1; }
chmod 700 "$zx_p" || exit 1
"$zx_p" "$@"
exit $?
ZEOF
}
zx_dec=
case ${1-} in
  --help) zx_usage; exit 0 ;;
  --version) zversion gzexe; exit 0 ;;
  -d) zx_dec=1; shift ;;
esac
if [ $# -eq 0 ]; then
  printf '%s: missing operand\n' "$0" >&2
  printf "Try \`%s --help' for more information.\n" "$0" >&2
  exit 1
fi
# zx_skip FILE: zx_n = the line count before the data when FILE has the gzexe layout
zx_skip() {
  zx_n=
  { IFS= read -r zx_l1 && IFS= read -r zx_l2; } < "$1" 2> /dev/null || return 1
  case $zx_l1 in '#!/bin/sh'*) ;; *) return 1 ;; esac
  case ${zx_l2#skip=} in ''|*[!0-9]*) return 1 ;; esac
  case $zx_l2 in skip=*) zx_n=${zx_l2#skip=} ;; *) return 1 ;; esac
}
zx_res=0
for zx_f; do
  if [ -z "$zx_dec" ]; then
    case ${zx_f##*/} in
      sh|gzip|mktemp|rm|tail|chmod)
        printf '%s: %s might depend on itself\n' "$0" "$zx_f" >&2; continue ;;
    esac
  fi
  if [ ! -f "$zx_f" ] || [ ! -r "$zx_f" ]; then
    printf '%s: %s is not a readable regular file\n' "$0" "$zx_f" >&2; continue
  fi
  case $zx_f in */*) zx_dir=${zx_f%/*}; [ -n "$zx_dir" ] || zx_dir=/ ;; *) zx_dir=. ;; esac
  if [ -z "$zx_dec" ]; then
    if zx_skip "$zx_f"; then printf "%s: %s is already gzexe'd\n" "$0" "$zx_f" >&2; continue; fi
    zx_t=$(mktemp "$zx_dir/.gzexeXXXXXX") || { zx_res=1; continue; }
    if ! { zx_header && gzip -9 -v -c -- "$zx_f"; } > "$zx_t"; then
      rm -f -- "$zx_t"; zx_res=1; continue
    fi
  else
    zx_t=$(mktemp "$zx_dir/.gzexeXXXXXX") || { zx_res=1; continue; }
    if zx_skip "$zx_f"; then
      tail -n +$((zx_n + 1)) < "$zx_f" | gzip -cd > "$zx_t"
    else
      gzip -cd < /dev/null > "$zx_t"
    fi
    if [ $? -ne 0 ]; then
      rm -f -- "$zx_t"
      printf '%s: %s does not appear to be a gzexe wrapper; keeping the original file.\n' "$0" "$zx_f" >&2; zx_res=1; continue
    fi
  fi
  # FILE keeps its mode; the previous form stays as FILE~
  if ! chmod "$(stat -c %a -- "$zx_f")" "$zx_t" || ! cp -p -- "$zx_f" "$zx_f~" || ! mv -f -- "$zx_t" "$zx_f"; then
    rm -f -- "$zx_t"; zx_res=1; continue
  fi
done
exit $zx_res
]==]

local function script(pre, body) return pre .. "\n" .. COMMON .. body end
return {
  zgrep = script("zg_mode=", ZGREP),
  zegrep = script("zg_mode=-E", ZGREP),
  zfgrep = script("zg_mode=-F", ZGREP),
  zdiff = script("zd_prog=diff zd_name=zdiff", ZDIFF),
  zcmp = script("zd_prog=cmp zd_name=zcmp", ZDIFF),
  zless = script("", ZLESS),
  zmore = script("", ZMORE),
  znew = script("", ZNEW),
  zforce = script("", ZFORCE),
  gzexe = script("", GZEXE),
}
