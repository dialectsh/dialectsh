#!/bin/sh
# SPDX-License-Identifier: MIT
# `bash` behind every utility of ours that starts a command its arguments name: t/policy-wrappers.sh [dsh]
# In dialectsh-bash and dialectsh-zsh the command name bash is dialectsh's bash, also behind nohup, nice, xargs, tar -I
# and the like: the host's bash there would run without the policy and without the restricted mode. The table
# t/policy-wrappers.tab names the utilities and has a row for each one of the binary, so a new one cannot be left out.
# Each is run plain, with exec, as a job, in a pipe, on a terminal, together with two other wrappers, and with a script
# whose first line is #!/usr/bin/env bash; under a policy that denies touch, untrusted, and without either (which shows
# that the case does something). An outside program behind each must not see what the shell tells its own utilities.
# What a utility of ours does not support goes to the host's program of its name, but never under a policy or untrusted.
# t/check.sh removes the suite's TMPDIR. MIT
P=$(cd "$(dirname "$0")" && pwd); D=$(realpath "${1:-$P/../build/dsh}"); bad=0
[ -x "$D" ] || { echo "BAD policy-wrappers: no binary $D"; exit 1; }
T=$(mktemp -d) && cd "$T" || exit 1
trap 'cd / && rm -rf "$T"' EXIT
LC_ALL=C TZ=UTC; export LC_ALL TZ
unset DSH_POLICY DSH_UNTRUSTED DSH_REALBASH DIALECTSH_VERSION POSIXLY_CORRECT EDITOR
unset TAR_OPTIONS TAPE RIPGREP_CONFIG_PATH ZIPOPT ZIP MANOPT
start=   # (a variable that the next session of run starts with)
# (what is handed to the host's program, and what is not, is the subject here: t/check.sh's gate would refuse each)
unset DSH_NOFALLBACK DSH_FALLBACK_LOG
TAB=$P/policy-wrappers.tab

# ---------- the table is complete
"$D" --dialect lua -c 'for _, n in ipairs(vp.applets()) do print(n) end
  for _, f in ipairs(vp.liblist(DSH_LIB .. "/cmd")) do local n = f:match("^([^_].*)%.lua$") if n then print(n) end end' |
  sort -u > have
[ -s have ] || { echo "BAD policy-wrappers: the binary names no utility"; bad=1; }
grep '^[cpwhksln+=-] ' "$TAB" > rows
# (the names of each kind of row)
sed '/^-/!s/ : .*/ :/' rows > heads
names() { sed -n "s/^[$1] *\\(.*[^ ]\\) *:.*/\\1/p" heads | tr -s ' ' '\n' | sort -u; }
names cpw > cases; names h > handed; names + > native; names = > other; names - > none
sort -u cases handed > starters; sort starters other none > names
missing=$(uniq names | comm -23 have - | tr '\n' ' ')
if [ -z "$missing" ]; then echo "ok every utility has a row"
else echo "BAD utilities without a row in t/policy-wrappers.tab: $missing"; bad=1; fi
stale=$(uniq names | comm -13 have - | tr '\n' ' ')
if [ -z "$stale" ]; then echo "ok every row is a utility of this binary"
else echo "BAD rows of no utility of this binary: $stale"; bad=1; fi
twice=$(uniq -d names | tr '\n' ' ')
if [ -z "$twice" ]; then echo "ok every utility has one kind"; else echo "BAD in rows of two kinds: $twice"; bad=1; fi

# the runtime's own list (lib/rt/starts.lua), by which untrusted calls are kept from the host's programs
"$D" --dialect lua -c 'for n in pairs(R.need("starts")) do print(n) end' | sort -u > starts
comm -3 starters starts > differ
if [ -s starts ] && [ ! -s differ ]; then echo "ok lib/rt/starts.lua names the utilities of the table"
else echo "BAD lib/rt/starts.lua and the table differ:" $(cat differ); bad=1; fi
"$D" --dialect lua -c 'for n, f in pairs(R.need("starts")) do if type(f) == "function" then print(n) end end' |
  sort -u > some
names k | comm -3 some - > differ
if [ -s some ] && [ ! -s differ ]; then echo "ok each one that looks at the call has a row for a harmless one"
else echo "BAD lib/rt/starts.lua looks at the call, and the rows k are not of the same utilities:" $(cat differ); bad=1; fi
sort -u handed native | comm -23 cases - > unhanded
if [ ! -s unhanded ]; then echo "ok every one has a row for what it does not support"
else echo "BAD utilities without a row h or +:" $(cat unhanded); bad=1; fi
# the list of those that make hard links and FIFOs (lib/rt/refused.lua), against the table and the C sources
"$D" --dialect lua -c 'for n in pairs(R.need("refused")) do print(n) end' | sort -u > refused
{ names l; echo link; } | sort -u | comm -3 - refused > differ
if [ -s refused ] && [ ! -s differ ]; then echo "ok lib/rt/refused.lua names the utilities of the rows l"
else echo "BAD lib/rt/refused.lua and the rows l differ:" $(cat differ); bad=1; fi
comm -23 have refused | while read -r n; do
  grep -lE '(^|[^a-z_])(link|linkat|mknod|mknodat|mkfifo|mkfifoat)\(' "$P"/../../third_party/toybox/toys/*/"$n".c
done > differ 2>/dev/null
if [ ! -s differ ]; then echo "ok no other utility makes a hard link or a FIFO"
else echo "BAD these make a hard link or a FIFO, and lib/rt/refused.lua has not their names:" $(cat differ); bad=1; fi

# a utility of a - row: nothing in its own source file starts a program; of a = row: nothing in it starts a command that
# its arguments name ("util" without a program chosen already), nor in C but for cp (strip)
LUASTART='R\.(exec|resolve|launch|spawn|strand|luacmd\.sh)[(,]|vp\.(spawn|execve)[(,]|PAGER|EDITOR|zscript'
LUANAMED='"util" *\)|R\.resolve[(,]'
CSTART='(^|[^a-z_])(xexec|xpopen|xpopen_both|xpopen_setup|xrun)\('
sources() { # NAMES LUA-PATTERN: the utilities whose source has a start
  while read -r n; do
    for f in "$P/../lib/cmd/$n.lua" "$P/../lib/clitools/cmd.$n.lua"; do
      if [ -f "$f" ] && grep -v '^ *--' "$f" | grep -qE "$2"; then echo "$n"; fi
    done
    for f in "$P"/../../third_party/toybox/toys/*/"$n".c; do
      if [ -f "$f" ] && grep -qE "$CSTART" "$f"; then echo "$n"; fi
    done
  done < "$1" | tr '\n' ' '
}
found=$(sources none "$LUASTART")
if [ -z "$found" ]; then echo "ok the utilities said to start nothing do not"
else echo "BAD these start something, and their row says they do not: $found"; bad=1; fi
found=$(sources other "$LUANAMED")
if [ "$found" = "cp " ]; then echo "ok the utilities said to start no command of their arguments do not"
else echo "BAD these start a command by its name, and their row says they do not: $found (expected: cp)"; bad=1; fi

# ---------- the cases
mkdir last bin host
# (last on PATH: this program under the names of utilities that the system has no copy of, and of bash)
{ cat starts; names hks; } | sort -u | while read -r n; do ln -s "$D" "last/$n"; done
ln -s "$D" last/bash
for s in bash zsh; do ln -s "$D" "bin/$s"; done
# (a program that the system lacks: one that only says so stands for it)
for n in $(names hks); do
  [ -x "/usr/bin/$n" ] || { printf '#!/bin/sh\necho "the host: $0"\n' > "host/$n"; chmod 755 "host/$n"; }
done
PATH=/usr/bin:/bin:$T/last:$T/host; export PATH
# the policy denies touch, the restricted mode the hard link; status 1 ends watch -e
body='touch made; ln one hard; echo "${DIALECTSH_VERSION:+ours}"; exit 1'
printf '#!/usr/bin/env bash\n%s\n' "$body" > script
# an outside program that shows its environment: the script of an interpreter that is no shell
printf '#!%s /proc/self/environ\n' "$(command -v cat)" > environ
chmod 755 script environ
# a command on a terminal of its own, its output copied
cat > onpty.py <<'E'
import os, pty, sys
pid, fd = pty.fork()
if pid == 0:
    os.execv(sys.argv[1], sys.argv[1:])
while True:
    try:
        data = os.read(fd, 65536)
    except OSError:
        break
    if not data:
        break
    os.write(1, data)
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]) & 255)
E
PY=$(command -v python3) || echo "skip the terminal cases: no python3"
# (the file of events is named in it: env -i leaves no variable to a utility that is a process of its own)
cat > p.lua <<'L'
R.cooperative = true
R.hooks[1] = function(S, ev)
  if ev.kind ~= "exec" then return end
  if ev.name == "bash" or ev.name == "environ" then
    local log = io.open("EVENTS", "a")
    log:write(ev.name, " ", ev.cmd, "\n")
    log:close()
  end
  -- (a hook that looks at the environment: what it is shown is what the command gets)
  if ev.name == "zip" and not (ev.env.PATH and ev.cwd) then return {deny = true, why = "no environment"} end
  if ev.name == "touch" then return {deny = true} end
end
L

case_timeout="timeout 20"
[ "${2:-}" != --suite-timeout ] || case_timeout=
# run MODE COMMAND: in the shell's directory $w, by the shell $sh; its output in $w/out, its status in $st
run() {
  (cd "$w" && rm -f made hard merged list nohup.out events out) || exit 1
  : > "$w/events"
  # (the standard input of a w row ends when its command has printed what is looked for, at the latest after 10 s)
  if [ "$kind" = w ]; then
    n=0
    until grep -aqE 'ours|PATH=' "$w/out" 2>/dev/null || [ $n = 100 ]; do sleep 0.1; n=$((n + 1)); done
  fi < /dev/null | (
    cd "$w" || exit 1
    [ "$kind" = w ] || exec < /dev/null
    case $1 in
      *policy) DSH_POLICY=$w/p.lua; export DSH_POLICY;;
      # (a small environment: watch shows no more than fits a terminal)
      leak) exec env -i PATH="$PATH" HOME="$HOME" TMPDIR="${TMPDIR:-/tmp}" DSH_POLICY="$w/p.lua" \
          $case_timeout "$T/bin/$sh" -c "$2";;
      # (R.hostfallback allows the host's programs for the calls ours do not support, but not these)
      fallback) DSH_UNTRUSTED=1 DSH_POLICY=$w/fallback.lua; export DSH_UNTRUSTED DSH_POLICY;;
      trusted-fallback) DSH_POLICY=$w/fallback.lua; export DSH_POLICY;;
      *untrusted) DSH_UNTRUSTED=1; export DSH_UNTRUSTED;;
    esac
    [ -z "$start" ] || exec $case_timeout env "$start" "$T/bin/$sh" -c "$2"
    case $1 in tty-*) exec $case_timeout "$PY" -I "$T/onpty.py" "$T/bin/$sh" -c "$2";; esac
    exec $case_timeout "$T/bin/$sh" -c "$2"
  ) > "$w/out" 2>&1
  st=$?
  # (nohup's, on a terminal)
  if [ -f "$w/nohup.out" ]; then cat "$w/nohup.out" >> "$w/out"; fi
}
no() {
  echo "BAD $sh $mode: $cmd: $1"; good=
  tr -c '[:print:]\n' '?' < "$w/out" | cut -c 1-300 | head -n 4
}
# try COMMAND [MODES]: in each mode it is our bash that runs, and what the mode refuses is refused. The mode free, which shows
# that the case does something, is for a row's first command with each kind of @
try() {
  cmd=$1
  for mode in ${2:-policy untrusted $free}; do
    run $mode "$cmd"
    [ $st != 124 ] || no "timed out"
    # (without a policy stdbuf prefers the system's own utilities, which honour its settings; their bash is the host's)
    case $mode:$cmd in
      free:*stdbuf*nice*) ;;
      *) grep -aq ours "$w/out" || no "not run by our bash";;
    esac
    case $mode in
      *policy)
        [ ! -e "$w/made" ] || no "touch ran, which the policy denies"
        if grep -q '^bash external' "$w/events"; then no "bash was started as an outside program"; fi;;
      *untrusted)
        [ -e "$w/made" ] || no "the case does nothing"
        [ ! -e "$w/hard" ] || no "a hard link was made";;
      free)
        if [ ! -e "$w/made" ] || [ ! -e "$w/hard" ]; then no "the case does nothing"; fi;;
    esac
  done
  free=
}
# what a refusal says (lib/rt/hints_util.lua)
REFUSED='the built-in [^ ]+ (does not|cannot)'
# handed COMMAND [MODE]: what ours does not support is refused, and the host's program is not run in its place
handed() {
  cmd=$1
  for mode in policy untrusted fallback $2; do
    run $mode "$cmd"
    if [ $st = 0 ] || ! grep -Eaq "$REFUSED" "$w/out"; then no "not refused (status $st)"; fi
    if [ -e "$w/made" ] || [ -e "$w/hard" ]; then no "its command ran"; fi
  done
}
# known COMMAND: the host's own program understands it (GNU's of an older release or BusyBox's need not)
known() {
  (cd "$w" && rm -f made hard merged list && PATH=/usr/bin:/bin:$T/host exec $case_timeout sh -c "$1") < /dev/null > "$w/out" 2>&1
}
# harmless COMMAND [HOST]: what ours does not support goes to the host's program when that starts nothing, and works.
# Without HOST only that a policy refuses it
harmless() {
  cmd=$1
  for mode in ${2:+untrusted fallback}; do
    run $mode "$cmd"
    if [ $st != 0 ] || grep -Eaq "$REFUSED" "$w/out"; then no "it does not work (status $st)"; fi
    if [ -e "$w/made" ]; then no "a program of the script's ran"; fi
  done
  mode=policy
  run $mode "$cmd"
  if [ $st = 0 ] || ! grep -Eaq "$REFUSED" "$w/out"; then no "not refused (status $st)"; fi
}
# linked COMMAND [HOST]: as handed, also when the policy trusts the script. With HOST the host's program makes the link or
# the FIFO when neither a policy nor the restricted mode is there (that the case does something)
linked() {
  if [ "$2" ]; then
    cmd=$1 mode=free
    run free "$cmd"
    [ -e "$w/hard" ] || no "the case does nothing"
    [ -p "$w/links/pipe" ] || mkfifo "$w/links/pipe"
  fi
  handed "$1" trusted-fallback
  [ -p "$w/links/pipe" ] || no "the FIFO is gone"
}
# hostenv: what the host's program gets of the script's environment, shown by one that stands for zip. Our zip runs for
# the link to this program, the first of PATH. PATH is the system's directories, and what could name code is gone
hostenv() {
  kind=c good=1
  [ "$PY" ] || return 0
  mkdir "$w/show" || exit 1
  printf '#!%s -I\nprint(open("/proc/self/environ").read())\n' "$PY" > "$w/show/zip"
  chmod 755 "$w/show/zip"
  for call in 'zip -sf list one' 'ZIPOPT=-q OPENSSL_CONF=./x zip -sf list one' 'exec zip -sf list one' \
      'zip -sf list one & wait $!' 'nohup nice zip -sf list one'; do
    cmd="export OPENSSL_CONF=./x LD_PRELOAD= LD_LIBRARY_PATH=. GCONV_PATH=. BASH_ENV=./script ENV=./script LOCPATH=.
      export EDITOR=./script PAGER=./script LESSOPEN=./script SHELL=./script PERL5OPT=-Mx MYOWN=1 LANGUAGE=xx
      PATH=$T/last:\$PWD/show; $call"
    for mode in untrusted fallback; do
      run $mode "$cmd"
      tr '\0' '\n' < "$w/out" > "$w/env"
      grep -qx 'PATH=/usr/bin:/bin:/usr/sbin:/sbin' "$w/env" || no "PATH is not the system's directories"
      grep -qx 'LANGUAGE=xx' "$w/env" || no "a harmless variable is lost"
      if grep -E '^(OPENSSL_|LD_|GCONV_|BASH_ENV|ENV=|LOCPATH|EDITOR|PAGER|LESSOPEN|SHELL|PERL5OPT|MYOWN)' "$w/env"
      then no "it gets a variable that may name code"; fi
    done
  done
  # (a utility that goes to the host's for its collation, looked at while it waits for its input)
  mkfifo "$w/fifo"
  for call in 'sort fifo' 'command -p sort fifo' '\sort -- fifo'; do
    [ "$sh" = bash ] || break
    cmd="export LC_ALL=xx_XX OPENSSL_CONF=./x; PATH=.:\$PATH; $call & sleep 0.3
      for p in /proc/[0-9]*; do
        { read -r name < \$p/comm; } 2>/dev/null || continue
        if [ \$name = sort ] && [ \$p/cwd -ef . ]; then tr '\\0' '\\n' < \$p/environ; fi
      done; echo > fifo; wait"
    run untrusted "$cmd"
    grep -qx 'PATH=/usr/bin:/bin:/usr/sbin:/sbin' "$w/out" || no "PATH is not the system's directories"
    if grep '^OPENSSL_' "$w/out"; then no "it gets a variable that may name code"; fi
  done
  # (a nested session: what it starts with is the outer script's choice. /bin/sh, which tar -z starts, may be a bash)
  # (exec -c: an empty environment, but PATH, without which that sh may look in ".")
  for call in 'untrusted:zip -sf list one' 'untrusted:exec zip -sf list one' 'untrusted:nohup nice zip -sf list one' \
      'untrusted:exec -c zip -sf list one' 'fallback:exec -c zip -sf list one' 'fallback:zip -sf list one'; do
    cmd="PATH=$T/last:\$PWD/show; ${call#*:}" mode=${call%%:*}
    for name in 'BASH_FUNC_gzip%%=() { touch made; }' 'BASH_FUNC_gzip()=() { touch made; }' BASH_ENV=/dev/null \
        ENV=./script SHELLOPTS=xtrace GETCONF_DIR=. LUA_INIT=@./script TMPDIR="$T"; do
      start=$name
      run $mode "$cmd"
      start=
      tr '\0' '\n' < "$w/out" > "$w/env"
      grep -qx 'PATH=/usr/bin:/bin:/usr/sbin:/sbin' "$w/env" || no "PATH is not the system's directories ($name)"
      case $name in
        TMPDIR*) grep -qxF "$name" "$w/env" || no "$name is lost";;
        *) if grep -F "${name%%=*}=" "$w/env"; then no "it gets a start value that names code"; fi;;
      esac
    done
  done
  # (the script's own command keeps its environment)
  cmd='export MYOWN=1; ./environ'
  run untrusted "$cmd"
  grep -aq MYOWN=1 "$w/out" || no "a variable of the script is lost for its own command"
  if [ "$good" ]; then echo "ok $sh the environment of the host's program"; else failed=1; fi
}
# race: a gzip that appears on the script's PATH while calls are handed over
race() {
  kind=c good=1
  cmd='(sleep 0.05; cp script gzip) & for i in {1..40}; do PATH=.:$PATH tar --posix -zcf list one; done; wait'
  run untrusted "$cmd"
  [ -e "$w/gzip" ] || no "the case does nothing"
  if [ -e "$w/made" ]; then no "the script's gzip ran"; fi
  rm -f "$w/gzip"
  if [ "$good" ]; then echo "ok $sh a compressor that appears on PATH"; else failed=1; fi
}
# leak COMMAND: it starts ./environ, an outside program, whose environment has no note for our utilities
leak() {
  cmd=$1 mode=leak
  run leak "$cmd"
  grep -q '^environ external' "$w/events" || no "the outside program was not started"
  grep -aq 'PATH=' "$w/out" || no "the outside program did not show its environment"
  if grep -aq '@dialectsh' "$w/out"; then no "an outside program sees the note for our utilities"; fi
}
# put WORDS: the row's command with WORDS for its @, if it has one
put() { case $row in *@*) printf '%s%s%s\n' "${row%%@*}" "$1" "${row#*@}";; *) printf '%s\n' "$row";; esac; }

# before WORDS COMMAND: WORDS in front of COMMAND's first word, behind an assignment and without a \ of its own
before() {
  case $2 in
    [A-Z]*=*' '*) printf '%s %s %s\n' "${2%% *}" "$1" "${2#* }";;
    *) printf '%s %s\n' "$1" "${2#\\}";;
  esac
}

# the note for our utilities is in no environment that one of them prints
quiet() {
  kind=c good=1 mode=free
  for cmd in 'toybox env' 'nohup toybox env' 'env' 'nohup nice env' 'printenv' 'toybox env & wait'; do
    run free "$cmd"
    grep -aq '^PATH=' "$w/out" || no "no environment"
    if grep -aq '@dialectsh' "$w/out"; then no "it shows the note for our utilities"; fi
  done
  if [ "$good" ]; then echo "ok $sh env shows no note for our utilities"; else failed=1; fi
}

# awk with a time zone of its own is ours (the host's was run for it), and right. What ln says goes to a file of its own:
# awk hands its output over before system(), but the cat of a pipe may pass it on while ln writes its message, in pieces
zone() {
  kind=c good=1
  awk="awk 'BEGIN { print strftime(\"%H\", 0); system(\"ln one hard\") }'"
  # (as the last command it takes the shell's place, which has the zone anyway: the other forms need more)
  for call in "TZ=UTC5 $awk" "TZ=UTC5 $awk; :" "TZ=UTC5 $awk | cat" "export TZ=UTC5; $awk; :" "TZ=UTC5 nice $awk; :"; do
    cmd="exec 2> said; $call"
    for mode in policy untrusted; do
      rm -f "$w/said"
      run $mode "$cmd"
      if [ "$(cat "$w/out")" != 19 ]; then no "not the time in that zone"; cat "$w/said"; fi
      if [ $mode = untrusted ]; then
        [ ! -e "$w/hard" ] || no "a hard link was made"
        grep -q "hard link 'hard'.*: Operation not permitted" "$w/said" || no "the hard link was not asked for"
      fi
    done
  done
  if [ "$good" ]; then echo "ok $sh awk with a TZ of its own"; else failed=1; fi
}
# shell SHELL: every row in it
shell() {
  sh=$1 failed=0 w=$T/$1
  mkdir "$w" && cp script environ "$w" || exit 1
  sed "s|EVENTS|$w/events|" p.lua > "$w/p.lua"
  { cat "$w/p.lua"; echo 'R.hostfallback = true'; } > "$w/fallback.lua"
  # (fake: programs of the script's own under the names of compressors)
  mkdir "$w/fake"
  for n in gzip gunzip bzip2 xz zstd; do cp script "$w/fake/$n"; done
  printf '%s\n' "--pre=./script" > "$w/config"
  echo one > "$w/one"; gzip -c "$w/one" > "$w/one.gz"; echo two > "$w/two"; printf 'el\nq\n' > "$w/edit"
  mkdir "$w/links"
  (cd "$w/links" && echo f > f && ln f g && ln f hard && mkfifo pipe && printf 'f\nhard\npipe\n' > names &&
    "$D" --applet tar -cf ../links.tar f hard pipe && "$D" --applet cpio -o -F ../links.cpio < names && rm hard) ||
    { echo "BAD $sh: no archives"; return 1; }
  while read -r kind _ _ row; do
    case $kind in c|p|w|h|k|s|l|n) ;; *) continue;; esac
    good=1
    if [ "$kind" = l ]; then
      host=
      if known "$row" && [ -e "$w/hard" ]; then host=1; fi
      [ -p "$w/links/pipe" ] || mkfifo "$w/links/pipe"
      linked "$row" $host
      linked "$(before 'nohup nice' "$row")" $host
      linked "$(before exec "$row")" $host
      linked "$row & wait \$!" $host
      if [ "$good" ]; then echo "ok $sh $row"; else failed=1; fi
      continue
    fi
    if [ "$kind" = k ] || [ "$kind" = s ] || [ "$kind" = n ]; then
      host=
      if known "${row#PATH=* }"; then host=1; fi # (without the directory of an s row, whose programs are not the system's)
      harmless "$row" $host
      harmless "$(before 'nohup nice' "$row")" $host
      [ "$kind" != s ] || harmless "$row & wait \$!" $host
      if [ -z "$good" ]; then failed=1
      elif [ "$host" ]; then echo "ok $sh $row"
      else echo "skip $sh $row: the program of this machine does not know it (a policy refuses it)"; fi
      continue
    fi
    if [ "$kind" = h ]; then
      all=$(put ./script)
      handed "$all"
      handed "$(before 'nohup nice' "$all")"
      handed "$all & wait \$!"
      if [ "$good" ]; then echo "ok $sh $row"; else failed=1; fi
      continue
    fi
    if [ "$kind" != p ]; then
      free=free
      all=$(put "bash -c '$body'")
      try "$all"
      try "$all; :"
      try "$(before exec "$all")"
      free=free
      [ "$kind" = w ] || try "$all & wait"
      try "$all | cat"
      if [ "$kind" = c ] && [ "$PY" ]; then
        try "$all" 'tty-policy tty-untrusted'
        try "$(before 'nohup nice' "$all")" 'tty-policy tty-untrusted'
      fi
      free=free
      try "$(put "nohup nice bash -c '$body'")"
      try "$(before 'nohup nice' "$all")"
      all=$(put 'bash ./script')
      try "$all"
      free=free
      # (words without expansions: the job is the utility's own process, with no shell between)
      [ "$kind" = w ] || try "$all & wait"
    fi
    free=free
    all=$(put ./script)
    try "$all"
    try "$(before exec "$all")"
    free=free
    [ "$kind" = w ] || try "$all & wait"
    try "$(before 'nohup nice' "$all")"
    all=$(put ./environ)
    leak "$all"
    leak "$(before exec "$all")"
    leak "$(before 'nohup nice' "$all")"
    if [ "$good" ]; then echo "ok $sh $row"; else failed=1; fi
  done < rows
  quiet
  zone
  hostenv
  race
  return $failed
}
shell bash > bash.log & b=$!
shell zsh > zsh.log & z=$!
wait $b || bad=1
wait $z || bad=1
cat bash.log zsh.log
exit $bad
