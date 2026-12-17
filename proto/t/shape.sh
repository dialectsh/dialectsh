#!/bin/sh
# SPDX-License-Identifier: MIT
# shape.sh: the code-shape gate (CODE-SHAPE.md at the top of the tree). POSIX sh and awk; git when there is one.
# Usage, from anywhere (usage() below has the details):
#   sh proto/t/shape.sh                  check every .c .h .lua .sh file under proto/core, proto/lib and proto/t
#   sh proto/t/shape.sh --update         lower the numbers in proto/t/shape.baseline; drop files now within the limits
#   sh proto/t/shape.sh --against REF    also fail when the baseline at HEAD or in the work tree is looser than REF's
#   sh proto/t/shape.sh --init           write proto/t/shape.baseline when there is none
#   sh proto/t/shape.sh --public [RANGE] [--tree DIR] [--strict]
#                                        publication checks: private-path references in what the release exports,
#                                        and assistant trailers in the commits of RANGE (this repository, or DIR)
# Exit status: 0 pass, 1 a rule broke, 2 a usage or setup error.
set -u
LC_ALL=C
export LC_ALL

# The limits. Change one only in a commit of its own that says why (CODE-SHAPE.md).
MAX_LINES=1500        # lines in a file under proto/core and proto/lib
MAX_LINES_T=3000      # lines in a file under proto/t
WIDE=160              # a line longer than this is wide
WIDE_PCT=1            # wide lines allowed, percent of the file's lines ...
WIDE_MIN=2            # ... and at least this many
MAX_LONGEST=300       # the longest line
DENSE=3               # a C line with this many statements is dense (so is a function defined on one line)
DENSE_PCT=1           # dense lines allowed, percent of the file's lines ...
DENSE_MIN=2           # ... and at least this many
SLACK_PCT=2           # a baselined file may have this many percent more lines than its baseline ...
SLACK_MAX=40          # ... but at most this many more ...
SLACK_ADD=2           # ... and this many more wide or dense lines
SPDX_LINES=5          # the SPDX-License-Identifier line is within this many lines of the top
# Paths that exist only in the private tree (--public). The brackets keep this line from matching itself.
PRIVATE_RE='(spec/[0-9]+|experiment[s]/|note[s]/|tod[o]/|review[s]/)'

usage() {
  cat <<'EOF'
usage: sh proto/t/shape.sh [--update | --init] [--against REF] [--verbose]
       sh proto/t/shape.sh --public [RANGE] [--tree DIR] [--strict]

Checks every .c, .h, .lua and .sh file under proto/core, proto/lib and proto/t: the files git tracks and the new ones
it does not ignore in a git work tree, every such file otherwise (or when git refuses the work tree). third_party/ is
never checked. The files listed in proto/t/shape.generated are generator output: they are skipped, and each one's
first lines must name its generator.

  --update        lower the numbers of proto/t/shape.baseline to the files' current ones and drop the files that
                  now meet the plain limits; it never raises a number or adds a file, and writes nothing unless the
                  check passes
  --init          write proto/t/shape.baseline from the files as they are; only when there is none
  --against REF   also fail when the baseline at HEAD or in the work tree adds a file or raises a number compared
                  with the baseline at REF, or is missing while REF has one (none at REF: nothing to compare)
  --verbose       also list the generated files skipped
  --public RANGE  report private-path references in the files the release export ships (tools/release/MANIFEST and
                  the files as committed at HEAD), and fail on assistant trailers in the commits of RANGE; only this
                  repository or the --tree: another repository (dialectsh-tests) checks its own commits
  --tree DIR      with --public: scan the export directory DIR instead; RANGE, if given, is read from DIR's git
  --strict        with --public: private-path references fail too
EOF
}

die() { echo "shape: $*" >&2; exit 2; }

here=${0%/*}
[ "$here" = "$0" ] && here=.
ROOT=$(cd "$here/../.." && pwd -P) || exit 2
BASE=proto/t/shape.baseline
GENLIST=proto/t/shape.generated
mode=check against= public=0 range= tree= strict=0 verbose=0
while [ $# -gt 0 ]; do
  case $1 in
    --update) [ "$mode" = check ] || { usage >&2; exit 2; }; mode=update;;
    --init) [ "$mode" = check ] || { usage >&2; exit 2; }; mode=init;;
    --against) [ $# -ge 2 ] || { usage >&2; exit 2; }; against=$2; shift;;
    --verbose) verbose=1;;
    --public) public=1
      case ${2-} in ''|--*) ;; *) range=$2; shift;; esac;;
    --tree) [ $# -ge 2 ] || { usage >&2; exit 2; }; tree=$2; shift;;
    --strict) strict=1;;
    -h|--help) usage; exit 0;;
    *) usage >&2; exit 2;;
  esac
  shift
done
tmp=$(mktemp -d "${TMPDIR:-/tmp}/shape.XXXXXX") || exit 2
trap 'rm -rf "$tmp"' 0
trap 'exit 130' INT
trap 'exit 143' TERM

# is_git DIR: DIR is the top of a git work tree (a parent directory's repository does not count)
is_git() {
  top=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null) || return 1
  [ "$(cd "$top" && pwd -P)" = "$(cd "$1" && pwd -P)" ]
}

# Awk helpers shared by the check and --against. A baseline row is a path and 4 decimal numbers (lines, wide lines,
# longest line, dense lines), or 7 with the hygiene numbers (trailing-space lines, tab-indented lines, 1 when the
# SPDX line is missing); a 4-number row has 0 for those. Every comparison forces numbers with +0: some awks (BusyBox)
# compare two fields as strings, where "92" is more than "1500".
AWKLIB='
  function pct(n, p, m,   v) { v = int(n * p / 100); return v < m + 0 ? m + 0 : v }
  function max2(a, b) { a += 0; b += 0; return a > b ? a : b }
  function min2(a, b) { a += 0; b += 0; return a < b ? a : b }
  # baserow(which, line): one row of a baseline into B*[path]; 0 for a comment, 1 for a row, -1 for a bad line
  function baserow(which, s,   n, a, i) {
    if (s ~ /^#/) { if (s == "# format 2") bfmt = 2; return 0 }
    n = split(s, a, " ")
    if ((n != 5 && n != 8) || s != a[1] " " a[2] " " a[3] " " a[4] " " a[5] (n == 8 ? " " a[6] " " a[7] " " a[8] : ""))
      return badrow(which, s, "a row is a path and 4 (or 7) numbers, one space apart")
    for (i = 2; i <= n; i++) if (a[i] !~ /^[0-9]+$/ || length(a[i]) > 9)
      return badrow(which, s, "\"" a[i] "\" is not a decimal number")
    if (n == 8 && a[8] + 0 > 1) return badrow(which, s, "the last number (SPDX line missing) is 0 or 1")
    if (a[1] in Bl) return badrow(which, s, a[1] " has two rows")
    Bl[a[1]] = a[2] + 0; Bw[a[1]] = a[3] + 0; Bm[a[1]] = a[4] + 0; Bd[a[1]] = a[5] + 0
    Bt[a[1]] = n == 8 ? a[6] + 0 : 0; Bi[a[1]] = n == 8 ? a[7] + 0 : 0; Bs[a[1]] = n == 8 ? a[8] + 0 : 0
    Border[++Bn] = a[1]
    return 1
  }
  function badrow(which, s, why) {
    printf "shape: %s line %d is not a baseline row (%s): %s\n", which, FNR, why, s > "/dev/stderr"
    fatal = 1
    return -1
  }
  # the plain limits of a file with n lines
  function plain_lines(f) { return f ~ /^proto\/t\// ? maxlt + 0 : maxl + 0 }
'

# ---------------------------------------------------------------------------------------------------------------
# --public: publication checks
# ---------------------------------------------------------------------------------------------------------------
public_check() {
  status=0
  # 1. trailers in the commits of RANGE: only in a message's trailer block (its last paragraph, never the subject)
  # and the paragraph before it, where a "Generated with" line stands
  if [ -n "$range" ]; then
    gitdir=$ROOT
    [ -n "$tree" ] && gitdir=$tree
    is_git "$gitdir" || { echo "shape: --public $range: $gitdir is not a git work tree" >&2; return 2; }
    git -C "$gitdir" log --format='%x01%H %s%n%B' "$range" > "$tmp/log" ||
      { echo "shape: --public: git log $range failed in $gitdir" >&2; return 2; }
    awk -v range="$range" '
      function flush(   i, p, last, prev, l, v) {
        if (c == "") return
        while (nl > 0 && body[nl] ~ /^[ \t]*$/) nl--
        # the paragraphs: last starts the trailer block, prev the paragraph before it
        last = 1; prev = 0
        for (i = 2; i <= nl; i++) if (body[i] !~ /^[ \t]*$/ && body[i - 1] ~ /^[ \t]*$/) { prev = last; last = i }
        if (last > 1)
          for (i = (prev ? prev : last); i <= nl; i++) {
            # (a bracket in each name keeps the release scrubber, tools/release/check-export.py, off these lines)
            l = tolower(body[i]); sub(/^[ \t]+/, "", l)
            if (i >= last && l ~ /^cl[a]ude-session:/) hit(body[i])
            else if (i >= last && l ~ /^co-authored[-]by:/) {
              v = l; sub(/^co-authored[-]by:/, "", v)
              if (v ~ /(^|[^a-z0-9])(cl[a]ude|copilot|cod[e]x|chatgpt|openai|gem[i]ni|cursor|aider)([^a-z0-9]|$)/) hit(body[i])
            } else if (l ~ /^[^a-z]*generated with \[cl[a]ude code\]/) hit(body[i])
          }
        nl = 0
      }
      function hit(s) {
        printf "FAIL trailer %s (%s): %s\n", c, subj, s; bad++
        if (!(c in seen)) { seen[c] = 1; nc++ }
      }
      substr($0, 1, 1) == "\001" { flush(); c = substr($0, 2, 12); subj = substr($0, 43, 50); n++; nl = 0; next }
      { body[++nl] = $0 }
      END {
        flush()
        if (bad) printf "FAIL public: %d assistant trailers in %d of the %d commits of %s; %s\n", bad, nc, n, range,
          "publish new commits without them (never rewrite published history)"
        else printf "ok public: no assistant trailers in %d commits of %s\n", n, range
        exit bad > 0 }' "$tmp/log" || status=1
  fi
  # 2. private-path references in what the release ships
  if [ -n "$tree" ]; then
    [ -d "$tree" ] || { echo "shape: --tree $tree: no such directory" >&2; return 2; }
    scan=$(cd "$tree" && pwd -P)
    (cd "$scan" && find . -type f ! -path './.git/*' ! -path './third_party/*') > "$tmp/found" ||
      { echo "shape: --public: find failed in $scan" >&2; return 2; }
    awk '{ sub(/^\.\//, ""); print }' "$tmp/found" > "$tmp/ship"
  else
    is_git "$ROOT" || { echo "shape: --public without --tree needs a git work tree at $ROOT" >&2; return 2; }
    git -C "$ROOT" show HEAD:tools/release/MANIFEST > "$tmp/manifest" 2>/dev/null ||
      { echo "shape: --public: no tools/release/MANIFEST at HEAD; use --tree EXPORT" >&2; return 2; }
    git -C "$ROOT" -c core.quotepath=off ls-tree -r --name-only HEAD > "$tmp/head" ||
      { echo "shape: --public: git ls-tree HEAD failed" >&2; return 2; }
    # the MANIFEST's fnmatchcase globs (* matches / too) as awk regular expressions; exclude rows win
    awk '
      function re(g,   r, i, c) {
        r = "^"
        for (i = 1; i <= length(g); i++) {
          c = substr(g, i, 1)
          if (c == "*") r = r ".*"
          else if (c == "?") r = r "."
          else if (c == "[") { if (substr(g, i + 1, 1) == "!") { r = r "[^"; i++ } else r = r "[" }
          else if (c == "]") r = r "]"
          else if (index(".^$+(){}|\\/", c)) r = r "\\" c
          else r = r c
        }
        return r "$"
      }
      FILENAME == ARGV[1] {
        if ($1 == "include" && NF == 2) inc[++ni] = re($2)
        else if ($1 == "exclude" && NF == 2) exc[++ne] = re($2)
        else if ($1 == "as" && NF == 3) as[$2] = 1
        next
      }
      {
        ok = ($0 in as)
        for (i = 1; i <= ni && !ok; i++) if ($0 ~ inc[i]) ok = 1
        if (ok && !($0 in as)) for (i = 1; i <= ne; i++) if ($0 ~ exc[i]) { ok = 0; break }
        if (ok && $0 !~ /^third_party\//) print
      }' "$tmp/manifest" "$tmp/head" > "$tmp/ship"
    # the files as committed, not as they are in the work tree
    mkdir "$tmp/snap" || return 2
    if [ -s "$tmp/ship" ]; then
      set --
      while IFS= read -r f; do set -- "$@" "$f"; done < "$tmp/ship"
      git -C "$ROOT" --literal-pathspecs archive --format=tar -o "$tmp/snap.tar" HEAD -- "$@" &&
        (cd "$tmp/snap" && tar -xf ../snap.tar) ||
        { echo "shape: --public: could not read the committed files (git archive HEAD)" >&2; return 2; }
    fi
    scan=$tmp/snap
  fi
  (cd "$scan" && awk -v re="$PRIVATE_RE" -v strict="$strict" '
    {
      f = $0; files++
      while ((r = (getline line < f)) > 0) {
        ln++
        rest = line
        while (match(rest, re)) {
          m = substr(rest, RSTART, RLENGTH)
          # a private path starts a word: "spec/NN" with digits, not "myspec/NN"
          pre = RSTART > 1 ? substr(rest, RSTART - 1, 1) : ""
          if (pre !~ /[A-Za-z0-9_.-]/) { hits++; if (!(f in seen)) { seen[f] = 1; nf++ }; kind[m]++
            printf "private-ref %s:%d: %s\n", f, ln, m }
          rest = substr(rest, RSTART + RLENGTH)
        }
      }
      if (r < 0) { printf "shape: --public: cannot read %s\n", f > "/dev/stderr"; unreadable = 1 }
      close(f); ln = 0
    }
    END {
      if (unreadable) exit 2
      for (k in kind) printf "  %5d %s\n", kind[k], k | "sort -k1,1nr"
      close("sort -k1,1nr")
      msg = sprintf("%d private-path references in %d of %d shipped files", hits, nf, files)
      if (hits && strict == 1) { printf "FAIL public: %s (--strict)\n", msg; exit 1 }
      printf "ok public: %s%s\n", msg, hits ? " (reported only; --strict fails on them)" : ""
    }' "$tmp/ship")
  r=$?
  [ $r = 0 ] || status=$r
  return $status
}

if [ "$public" = 1 ]; then
  [ "$mode$against" = check ] || die "--public goes without --update, --init and --against"
  public_check
  exit $?
fi
[ -z "$tree$range" ] || die "--tree and a RANGE go with --public"

# ---------------------------------------------------------------------------------------------------------------
# The files: listed by git, or by find where there is no git work tree. A file name may hold spaces, never a
# tab, a newline or another control character.
# ---------------------------------------------------------------------------------------------------------------
cd "$ROOT" || exit 2
src=find
if is_git "$ROOT"; then
  src=git
elif [ -e .git ]; then
  if command -v git > /dev/null 2>&1; then
    why=$(git rev-parse --show-toplevel 2>&1 > /dev/null | sed -n '1s/^fatal: //p')
  else
    why="git is not installed"
  fi
  echo "note: git cannot use this work tree (${why:-no reason given}); checking every file that find lists instead"
fi
if [ $src = git ]; then
  # -z: names as they are, unquoted; a newline inside one becomes \001, which the filter below refuses
  git -c core.quotepath=off ls-files -z -co --exclude-standard -- proto/core proto/lib proto/t > "$tmp/ls0" ||
    die "git ls-files failed"
  git -c core.quotepath=off ls-files -z -d -- proto/core proto/lib proto/t > "$tmp/del0" ||
    die "git ls-files -d failed"
  tr '\n\000' '\001\n' < "$tmp/ls0" > "$tmp/ls" && tr '\n\000' '\001\n' < "$tmp/del0" > "$tmp/del" ||
    die "tr failed"
else
  find proto/core proto/lib proto/t -type f > "$tmp/ls" || die "find failed"
  find proto/core proto/lib proto/t -name '*[[:cntrl:]]*' > "$tmp/cntrl" || die "find failed"
  [ ! -s "$tmp/cntrl" ] || die "a file name under proto/ has a tab, a newline or another control character; rename it"
  : > "$tmp/del"
fi
awk '
  FILENAME == ARGV[1] { del[$0] = 1; next }
  !/\.(c|h|lua|sh)$/ || /(^|\/)third_party\// || ($0 in del) || seen[$0]++ { next }
  /[[:cntrl:]]/ {
    gsub(/[[:cntrl:]]/, "?"); bad = 1
    printf "shape: refusing the file name %s: it has a tab, a newline or another control character; rename it\n",
      $0 > "/dev/stderr"
    next
  }
  { print }
  END { exit bad ? 2 : 0 }' "$tmp/del" "$tmp/ls" > "$tmp/files" || exit 2
[ -f "$GENLIST" ] || die "$GENLIST is missing (the list of generated files; CODE-SHAPE.md)"

# ---------------------------------------------------------------------------------------------------------------
# The numbers of each file, one tab-separated line: path, lines, wide lines and the first, longest line and its
# line, dense lines and the first, trailing-space lines and the first, tab-indented lines and the first, SPDX line
# missing, generated, its generator named. Dense counts C files only; trailing space and tabs .c, .h and .lua.
# ---------------------------------------------------------------------------------------------------------------
awk -v wide="$WIDE" -v dense="$DENSE" -v spdxn="$SPDX_LINES" -v genlist="$GENLIST" '
  BEGIN {
    while ((r = (getline g < genlist)) > 0) {
      gl++
      if (g ~ /^#/ || g ~ /^[ \t]*$/) continue
      p = g; sub(/[ \t].*/, "", p); who = g; sub(/^[^ \t]*[ \t]+/, "", who)
      if (who == g || who == "") {
        printf "shape: %s line %d: a row is a path and the generator its header names: %s\n", genlist, gl, g > "/dev/stderr"
        fatal = 1; exit 2
      }
      if (p in gen) { fatal = 1; printf "shape: %s lists %s twice\n", genlist, p > "/dev/stderr"; exit 2 }
      gsub(/\t/, " ", who); gen[p] = who
    }
    if (r < 0) { fatal = 1; printf "shape: cannot read %s\n", genlist > "/dev/stderr"; exit 2 }
  }
  # scan(s): the statements on a C line, the semicolons outside comments, strings, character constants and
  # parentheses (a for header), so "for (i = 0; i < n; i++) x++;" is one. A block comment carries over to the
  # next line in incom; a string or // comment does when the line ends with a backslash. code is the line
  # without its comments and with the insides of strings left out.
  function scan(s,   n, i, c, d, len) {
    n = 0; d = 0; len = length(s); code = ""
    for (i = 1; i <= len; i++) {
      c = substr(s, i, 1)
      if (lcom) break
      if (incom) { if (c == "*" && substr(s, i + 1, 1) == "/") { incom = 0; i++ }; continue }
      if (q != "") { if (c == "\\") i++; else if (c == q) { q = ""; code = code c }; continue }
      if (c == "\"" || c == "\047") q = c
      else if (c == "/" && substr(s, i + 1, 1) == "/") { lcom = 1; break }
      else if (c == "/" && substr(s, i + 1, 1) == "*") { incom = 1; i++; continue }
      else if (c == "(") d++
      else if (c == ")") { if (d > 0) d-- }
      else if (c == ";" && d == 0) n++
      code = code c
    }
    return n
  }
  # a function defined on one line, its body with a statement: "int f(int a) { return a; }", not in a macro
  function onelinefn(s) {
    return s ~ /^[A-Za-z_][^=;{}]*\)[ \t]*\{.*;.*\}/ && s !~ /^(if|for|while|switch|return|else|do|case)[^A-Za-z0-9_]/
  }
  {
    f = $0; isc = f ~ /\.[ch]$/; hyg = f ~ /\.(c|h|lua)$/; isgen = f in gen
    n = w = w1 = mx = mxl = dn = d1 = tr = tr1 = tb = tb1 = 0; spdx = 0; named = 0
    incom = 0; q = ""; lcom = 0; macro = 0
    while ((r = (getline line < f)) > 0) {
      n++
      len = length(line)
      if (n <= spdxn && index(line, "SPDX-License-Identifier:")) spdx = 1
      if (isgen) { if (n <= 5 && index(line, gen[f])) named = 1; continue }
      if (len > wide) { w++; if (!w1) w1 = n }
      if (len > mx) { mx = len; mxl = n }
      if (hyg && line ~ /[ \t]$/) { tr++; if (!tr1) tr1 = n }
      if (hyg && line ~ /^ *\t/) { tb++; if (!tb1) tb1 = n }
      if (!isc) continue
      cont = substr(line, len, 1) == "\\"
      inmacro = macro || line ~ /^[ \t]*#/
      macro = inmacro && cont
      # the scanner is needed only for a line with enough semicolons, one that may hold a one-line function, or
      # one where a comment or a continued string or comment starts or goes on
      t = line
      semis = gsub(/;/, ";", t)
      if (incom || q != "" || lcom || cont || index(line, "/*") || semis >= dense || (semis && !inmacro && index(line, "{"))) {
        st = scan(line)
        if (st >= dense || (!inmacro && onelinefn(code))) { dn++; if (!d1) d1 = n }
      }
      if (!cont) { q = ""; lcom = 0 }
    }
    close(f)
    if (r < 0) { printf "shape: cannot read %s\n", f > "/dev/stderr"; unreadable = 1; next }
    if (isgen) seengen[f] = 1
    print f "\t" n "\t" w "\t" w1 "\t" mx "\t" mxl "\t" dn "\t" d1 "\t" tr "\t" tr1 "\t" tb "\t" tb1 "\t" (1 - spdx) "\t" \
      isgen "\t" named "\t" (isgen ? gen[f] : "")
  }
  END {
    if (fatal || unreadable) exit 2
    for (p in gen) if (!(p in seengen)) { printf "shape: %s lists %s, which is not a checked file\n", genlist, p > "/dev/stderr"; exit 2 }
  }' "$tmp/files" > "$tmp/measured" || exit 2

case $mode in
  init) [ ! -e "$BASE" ] || die "$BASE exists; --init only creates a missing baseline"
    : > "$tmp/base";;
  *) [ -f "$BASE" ] || die "$BASE is missing; restore it from git, or create a first one with --init"
    cp "$BASE" "$tmp/base" || die "cannot read $BASE";;
esac

# ---------------------------------------------------------------------------------------------------------------
# Check, or update the baseline
# ---------------------------------------------------------------------------------------------------------------
awk -F '\t' -v mode="$mode" -v maxl="$MAX_LINES" -v maxlt="$MAX_LINES_T" -v wpct="$WIDE_PCT" -v wmin="$WIDE_MIN" \
  -v maxw="$MAX_LONGEST" -v dpct="$DENSE_PCT" -v dmin="$DENSE_MIN" -v slp="$SLACK_PCT" -v slm="$SLACK_MAX" \
  -v sla="$SLACK_ADD" -v widen="$WIDE" -v densen="$DENSE" -v spdxn="$SPDX_LINES" -v out="$tmp/newbase" \
  -v verbose="$verbose" "$AWKLIB"'
  function fail(f, at, what, have, limit, why, fix) {
    if (mode == "init") return
    printf "FAIL %s:%d: %s %d, limit %d%s. %s\n", f, at, what, have, limit, why, fix
    bad++
  }
  # why the limit is what it is: the baseline only where it raised the limit over the plain one
  function why(e, p, b, extra) { return e > p ? " (baseline " b extra ")" : "" }
  FILENAME == ARGV[1] { baserow("proto/t/shape.baseline", $0); next }
  {
    f = $1; n = $2 + 0; w = $3 + 0; w1 = $4 + 0; mx = $5 + 0; mxl = $6 + 0; dn = $7 + 0; d1 = $8 + 0
    tr = $9 + 0; tr1 = $10 + 0; tb = $11 + 0; tb1 = $12 + 0; nos = $13 + 0
    if ($14 + 0) {
      skipped++
      if (verbose) printf "skip %s: generated (%s)\n", f, $16
      if (!($15 + 0)) {
        printf "FAIL %s:1: listed in proto/t/shape.generated, but its first 5 lines do not name its generator as the list %s\n",
          f, "does. Name it, or take the file off the list if a person writes it"
        bad++
      }
      next
    }
    checked++
    have[f] = 1; cn[f] = n; cw[f] = w; cm[f] = mx; cd[f] = dn; ct[f] = tr; ci[f] = tb; cs[f] = nos
    isc = f ~ /\.[ch]$/
    pl = plain_lines(f); pw = pct(n, wpct, wmin); pm = maxw + 0; pd = pct(n, dpct, dmin)
    plain[f] = n <= pl && w <= pw && mx <= pm && (!isc || dn <= pd) && tr == 0 && tb == 0 && nos == 0
    el = pl; ew = pw; em = pm; ed = pd; et = ei = es = 0
    if (f in Bl) {
      inbase++
      el = max2(pl, Bl[f] + min2(int(Bl[f] * slp / 100), slm)); ew = max2(pw, Bw[f] + sla); em = max2(pm, Bm[f])
      ed = max2(pd, Bd[f] + sla); et = Bt[f]; ei = Bi[f]; es = Bs[f]
      # worth an --update: the file can leave the baseline, or a number over its plain limit went down
      if (plain[f] || (n < Bl[f] && Bl[f] > pl) || (w < Bw[f] && Bw[f] > pw) || (mx < Bm[f] && Bm[f] > pm) ||
          (isc && dn < Bd[f] && Bd[f] > pd) || tr < Bt[f] || tb < Bi[f] || nos < Bs[f]) lower++
    }
    nopack = "; never join or pack lines to get under a limit"
    if (n > el) fail(f, el + 1, "lines", n, el, why(el, pl, Bl[f], " + " min2(int(Bl[f] * slp / 100), slm) " slack"),
      "Split the file by topic (CODE-SHAPE.md)" nopack)
    if (w > ew) fail(f, w1, "lines over " widen " characters", w, ew,
      ew > pw ? why(ew, pw, Bw[f], " + " sla) : " (" wpct "% of " n " lines, at least " wmin ")",
      "Wrap the lines, or move trailing comments above them" nopack)
    if (mx > em) fail(f, mxl, "longest line", mx, em, why(em, pm, Bm[f], ""),
      "Wrap it, or split the data over several lines" nopack)
    if (isc && dn > ed) fail(f, d1, "dense lines (" densen "+ statements, or a function on one line)", dn, ed,
      ed > pd ? why(ed, pd, Bd[f], " + " sla) : " (" dpct "% of " n " lines, at least " dmin ")",
      "Put each statement and each function body on lines of its own" nopack)
    if (tr > et) fail(f, tr1, "lines ending in a space or tab", tr, et, why(et, 0, Bt[f], ""),
      "Delete the trailing whitespace")
    if (tb > ei) fail(f, tb1, "lines indented with a tab", tb, ei, why(ei, 0, Bi[f], ""), "Indent with spaces")
    if (nos > es) fail(f, 1, "SPDX-License-Identifier lines missing in the first " spdxn " lines", nos, es, "",
      "Add one in the first lines, as the other files have it (SPDX-License-Identifier: MIT for dialectsh'"'"'s own code)")
    all[++na] = f
  }
  function row(f, l, w, m, d, t, i, s) {
    if (t + i + s) printf "%s %d %d %d %d %d %d %d\n", f, l, w, m, d, t, i, s > out
    else printf "%s %d %d %d %d\n", f, l, w, m, d > out
  }
  END {
    if (fatal) exit 2
    if (mode == "init" || (mode == "update" && !bad)) {
      print "# proto/t/shape.baseline: the files over a code-shape limit when the gate began (CODE-SHAPE.md), with their" > out
      print "# numbers: lines, lines over " widen " characters, longest line, dense C lines (0 for other files), and when one" > out
      print "# is not 0: lines ending in a space or tab, tab-indented lines, 1 for a missing SPDX line. A file may shrink," > out
      print "# never grow. Written only by sh proto/t/shape.sh --update, which lowers numbers and never raises one." > out
      print "# format 2" > out
      kept = dropped = 0
      if (mode == "init") {
        for (i = 1; i <= na; i++) {
          f = all[i]
          if (plain[f]) continue
          if (f ~ /[ \t]/) { printf "shape: %s cannot go into the baseline: its name has a space; rename it\n", f > "/dev/stderr"; exit 2 }
          row(f, cn[f], cw[f], cm[f], cd[f], ct[f], ci[f], cs[f]); kept++
        }
      } else {
        for (i = 1; i <= Bn; i++) {
          f = Border[i]
          if (!(f in have) || plain[f]) { dropped++; printf "update: %s leaves the baseline (%s)\n", f, (f in have) ? "within the limits" : "gone"; continue }
          nl = min2(cn[f], Bl[f]); nw = min2(cw[f], Bw[f]); nm = min2(cm[f], Bm[f]); nd = min2(cd[f], Bd[f])
          nt = min2(ct[f], Bt[f]); ni = min2(ci[f], Bi[f]); ns = min2(cs[f], Bs[f])
          if (nl != Bl[f] || nw != Bw[f] || nm != Bm[f] || nd != Bd[f] || nt != Bt[f] || ni != Bi[f] || ns != Bs[f])
            printf "update: %s %d %d %d %d %d %d %d -> %d %d %d %d %d %d %d\n", f, Bl[f], Bw[f], Bm[f], Bd[f], Bt[f], Bi[f], Bs[f], nl, nw, nm, nd, nt, ni, ns
          row(f, nl, nw, nm, nd, nt, ni, ns); kept++
        }
      }
      close(out)
      printf "%s: %d files in the baseline%s\n", mode, kept, mode == "update" ? ", " dropped " dropped" : ""
    }
    if (bad) {
      printf "FAIL shape: %d broken rules in %d files checked. Split, never pack: see CODE-SHAPE.md%s\n", bad, checked,
        mode == "update" ? "; the baseline is unchanged" : ""
      exit 1
    }
    printf "ok shape: %d files checked, %d in the baseline, %d generated files skipped\n", checked, inbase + 0, skipped + 0
    if (lower && mode == "check")
      printf "note: %d baselined files can leave the baseline or lower a number over its plain limit: %s\n", lower,
        "run sh proto/t/shape.sh --update and commit the baseline"
  }' "$tmp/base" "$tmp/measured"
status=$?
[ $status = 2 ] && exit 2
if [ "$mode" != check ] && [ -f "$tmp/newbase" ] && { [ $status = 0 ] || [ "$mode" = init ]; }; then
  # write beside the baseline, then rename: a reader sees the old file or the new one, never half of one
  new="$BASE.new.$$"
  cp "$tmp/newbase" "$new" && mv -f "$new" "$BASE" || { rm -f "$new"; die "could not write $BASE"; }
fi
[ "$mode" = init ] && exit 0
[ $status = 0 ] || exit $status

# ---------------------------------------------------------------------------------------------------------------
# --against REF: the baseline only goes down
# ---------------------------------------------------------------------------------------------------------------
[ -n "$against" ] || exit 0
[ $src = git ] || die "--against needs a git work tree"
git rev-parse --verify --quiet "$against^{commit}" > /dev/null || die "--against $against: no such commit"
if ! git cat-file -e "$against:$BASE" 2>/dev/null; then
  echo "ok against: no baseline at $against, nothing to compare"
  exit 0
fi
git show "$against:$BASE" > "$tmp/ref" || die "cannot read $BASE at $against"
status=0
for which in HEAD worktree; do
  if [ $which = HEAD ]; then
    if ! git cat-file -e "HEAD:$BASE" 2>/dev/null; then
      echo "FAIL against: $BASE is missing at HEAD while $against has one"; status=1; continue
    fi
    git show "HEAD:$BASE" > "$tmp/cmp" || die "cannot read $BASE at HEAD"
  else
    [ -f "$BASE" ] || { echo "FAIL against: $BASE is missing from the work tree while $against has one"; status=1; continue; }
    cp "$BASE" "$tmp/cmp" || die "cannot read $BASE"
  fi
  # a baseline without the "# format 2" line knows only the first 4 numbers: against one, compare those, and
  # let a new row in only when its first 4 numbers are within the plain limits (it is there for the newer rules)
  awk -v ref="$against" -v which="$which" -v maxl="$MAX_LINES" -v maxlt="$MAX_LINES_T" -v wpct="$WIDE_PCT" \
    -v wmin="$WIDE_MIN" -v maxw="$MAX_LONGEST" -v dpct="$DENSE_PCT" -v dmin="$DENSE_MIN" "$AWKLIB"'
    FILENAME == ARGV[1] {
      if (baserow(ref ":proto/t/shape.baseline", $0) == 1) {
        f = Border[Bn]; l[f] = Bl[f]; w[f] = Bw[f]; m[f] = Bm[f]; d[f] = Bd[f]; t[f] = Bt[f]; i[f] = Bi[f]; s[f] = Bs[f]
      }
      reffmt = bfmt; next
    }
    FNR == 1 { split("", Bl); Bn = 0; bfmt = 0 }
    baserow(which " proto/t/shape.baseline", $0) != 1 { next }
    !($1 in l) {
      n = Bl[$1]
      if (reffmt != 2 && n <= plain_lines($1) && Bw[$1] <= pct(n, wpct, wmin) && Bm[$1] <= maxw + 0 &&
          ($1 !~ /\.[ch]$/ || Bd[$1] <= pct(n, dpct, dmin))) next
      printf "FAIL against: shape.baseline (%s) adds %s, which is not in the baseline at %s. %s\n", which, $1, ref,
        "A new or grown file must meet the limits: split it"
      bad++; next }
    { f = $1
      up = Bl[f] > l[f] || Bw[f] > w[f] || Bm[f] > m[f] || Bd[f] > d[f]
      if (reffmt == 2) up = up || Bt[f] > t[f] || Bi[f] > i[f] || Bs[f] > s[f]
      if (up) {
        printf "FAIL against: shape.baseline (%s) raises %s from %d %d %d %d %d %d %d to %d %d %d %d %d %d %d", which, f,
          l[f], w[f], m[f], d[f], t[f], i[f], s[f], Bl[f], Bw[f], Bm[f], Bd[f], Bt[f], Bi[f], Bs[f]
        printf " (lines wide longest dense trailing tabs spdx) over %s. Never raise the baseline: split the file\n", ref
        bad++ } }
    END { if (fatal) exit 2; if (!bad) printf "ok against: the baseline (%s) is no looser than at %s\n", which, ref; exit bad > 0 }' \
    "$tmp/ref" "$tmp/cmp"
  r=$?
  [ $r = 2 ] && exit 2
  [ $r = 0 ] || status=1
done
exit $status
