#!/bin/sh
# SPDX-License-Identifier: MIT
# Utilities of ours that start commands (xargs, find -exec, time; env, nice, nohup, stdbuf, timeout), wherever this program
# has become one of them: by exec, as the last command of a string, after ulimit, or where strands are processes
# (DSH_NOUNSHARE=1). t/become.sh [dsh]. What is expected is what bash gives with GNU's utilities. No C helper: it runs on
# every system. MIT
# Two faults: the first command a utility started replaced it (exec xargs -n1 CMD ran one line); and env, nice, nohup or
# stdbuf, started by a utility, replaced that one, not itself (xargs -n1 nice CMD ran one line, with status 0)
[ -n "${BECOME_CLEAN:-}" ] || exec env -i BECOME_CLEAN=1 PATH="$PATH" HOME=/ TMPDIR="${TMPDIR:-/tmp}" LC_ALL=C sh "$0" "$@"
H=$(cd "$(dirname "$0")" && pwd); D=${1:-$H/../build/dsh}; bad=0
D=$(cd "$(dirname "$D")" && pwd)/${D##*/}
T=$(realpath "$(mktemp -d)") && cd "$T" || exit 1
trap 'cd /; rm -rf "$T"' 0
ulimit -c 0
# bash and zsh require a PATH entry even for our time utility.
mkdir bin && ln -s "$D" bin/time || exit 1
PATH=$T/bin:$PATH

# ---- exec: the process becomes the utility, and what that starts is its child
printf '\177ELFjunk' > junk; chmod +x junk
printf 'a\nb\n' > in; printf 'a\nc\n' > in2; echo e > edit
# e NAME WANT SCRIPT: in bash and in sh; WANT's status last, P for the shell's process id where SCRIPT prints it first
e() {
  for d in bash sh; do
    case $1 in *stdbuf*) without $d "$1-$d" && continue;; esac
    got=$(DSH_POLICY=$POL TMPDIR=$T/tmp timeout 60 "$D" --dialect $d -c "$3" 2>&1 < /dev/null; echo "$?")
    p=$(printf '%s\n' "$got" | sed -n '1s/^\([0-9]\{3,\}\)$/\1/p'); [ -z "$p" ] || got=$(printf '%s\n' "$got" | sed "s/^$p\$/P/")
    if [ "$got" = "$2" ]; then echo "ok $1-$d"; else echo "BAD $1-$d: '$got', not '$2'"; bad=1; fi
  done
}
# without DIALECT NAME...: that shell has no stdbuf (bash and zsh, on a system without one, as Alpine): the cases are left out
without() {
  "$D" --dialect $1 -c 'command -v stdbuf' > /dev/null 2>&1 && return 1
  shift; for n; do echo "skip $n: no stdbuf"; done
}
# b NAME WANT SCRIPT: in bash only
b() {
  got=$(timeout 60 "$D" --dialect bash -c "$3" 2>&1 < /dev/null; echo "$?")
  if [ "$got" = "$2" ]; then echo "ok $1"; else echo "BAD $1: '$got', not '$2'"; bad=1; fi
}
POL=; mkdir tmp
e become-xargs 'y a
y b
0' 'exec xargs -n1 /bin/echo y < in; echo no'
e become-xargs-own 'a
b
0' 'exec xargs -n1 sh -c "echo \$0; :" < in'
e become-xargs-status 'a
b
123' "exec xargs -n1 /bin/sh -c 'echo \$0; exit 3' < in"
e become-xargs-pid 'P
P
P
0' "echo \$\$; exec xargs -n1 /bin/sh -c 'echo \$PPID' < in"
e become-xargs-traps 'y a
y b
0' 'trap "echo exit" EXIT; trap "echo term" TERM; exec xargs -n1 /bin/echo y < in'
e become-xargs-busy 'y a
y b
0' 'sleep 0.5 & exec xargs -n1 /bin/echo y < in'
e become-xargs-limit '77
77
0' "ulimit -n 77; exec xargs -n1 /bin/sh -c 'ulimit -n' < in"
e become-env-xargs 'y a
y b
0' 'exec env xargs -n1 /bin/echo y < in'
e become-nohup-xargs 'y a
y b
0' 'exec nohup xargs -n1 /bin/echo y < in 2>&1'
# these become their command: one process id
for u in env 'nice -n 3' nohup 'stdbuf -oL'; do
  e "become-pid-${u%% *}" 'P
P
0' "echo \$\$; exec $u /bin/sh -c 'echo \$\$'"
done
e become-time 'real
user
sys
0' "\"$D\" --dialect sh -c 'exec time -p /bin/sh -c :' 2>&1 | sed 's/ .*//'"
e become-sdiff '1
a
0' "(EDITOR=/bin/true; export EDITOR; \"$D\" --dialect sh -c 'exec sdiff -o merged in in2 < edit > /dev/null'; echo \$?); cat merged; ls tmp"
# (a command that cannot run is env's failure: the exec has worked, and nothing of the shell goes on)
b become-execfail 126 'shopt -s execfail; exec env ./junk 2> /dev/null; echo after'
b become-a '/bin/sh
0' "exec -a other env /bin/sh -c 'echo \$0'"
# the policy is asked for the utility, and for each command it starts
cat > ask.lua <<'L'
R.cooperative = true
R.hooks[1] = function(S, ev)
  if ev.kind == "exec" then
    vp.write(1, "ask " .. ev.name .. "\n")
    if ev.name == "rm" then return {deny = true} end
  end
end
L
POL=$T/ask.lua
e become-policy 'ask exec
ask xargs
ask rm
xargs: rm: denied by policy
ask rm
xargs: rm: denied by policy
123' 'exec xargs -n1 rm < in'
unset POL
if [ -e in ]; then echo "ok become-policy-kept"; else echo "BAD become-policy-kept: a file is gone"; bad=1; fi

# ---- a utility starts another one, which starts the command: each line of the input reaches it, in every way there is to
# start the first. A case is one pair in one shell, with threads or processes for strands
case_timeout="timeout 60"
[ "${2:-}" != --suite-timeout ] || case_timeout=
# lines WANT SCRIPT: SCRIPT, its input the file in, prints WANT; else the case is bad, and says which
lines() {
  got=$(DSH_NOUNSHARE=$ns $case_timeout "$D" --dialect $sh -c "$2" 2>&1 < in | tr '\n' ' ')
  [ "$got" = "$1" ] || why="$why; $2: '$got', not '$1'"
}
told() { if [ -z "$why" ]; then echo "ok $1-$sh-$ns"; else echo "BAD $1-$sh-$ns: ${why#; }"; bad=1; fi; }
ways() { # NAME COMMAND: COMMAND prints a and b, from its input
  why=
  lines 'a b ' "$2"
  lines 'a b end ' "$2 < in; echo end"
  lines 'a b ' "exec $2 < in; echo no"
  lines 'a b end ' "ulimit -n 90; $2 < in; echo end"
  lines 'a b ' "ulimit -n 90; exec $2 < in; echo no"
  lines 'a b 0 ' "$2 < in & wait \$!; echo \$?"
  lines 'a b end ' "cat in | $2 | cat; echo end"
  lines 'a b end ' "x=\$($2 < in); echo \"\$x\"; echo end"
  lines 'a b end ' "(exec $2 < in); echo end"
  told "$1"
}
report() { # NAME ARGUMENTS: time tells its times once for t, however it is started (command: the utility, no keyword)
  why=
  c="command time $2" x="exec time $2"
  for s in "$c" "$c; echo end" "$x" "ulimit -n 90; $c; echo end" "ulimit -n 90; $x" "$c & wait" "x=\$($c); echo \"\$x\"" "($x)"; do
    got=$(DSH_NOUNSHARE=$ns $case_timeout "$D" --dialect $sh -c "$s" 2>&1 < /dev/null | sed -n 's/^\(t\)$/\1/p; s/^\(real\).*/\1/p' | sort | tr '\n' ' ')
    [ "$got" = "real t " ] || why="$why; $s: '$got'"
  done
  told "$1"
}
mkdir d; : > d/a; : > d/b
for ns in 0 1; do
  for sh in sh bash zsh; do
    for u in nice 'stdbuf -oL' env nohup 'timeout 9'; do
      n=${u%% *}
      [ $n != stdbuf ] || ! without $sh xargs-$n-$sh-$ns find-$n-$sh-$ns time-$n-$sh-$ns || continue
      ways "xargs-$n" "xargs -n1 $u /bin/echo"
      # (find's own order is the directory's)
      ways "find-$n" "find d/a d/b -exec $u /bin/sh -c 'echo \${0#d/}' {} \;"
      report "time-$n" "-p $u /bin/echo t"
    done
  done
  sh=sh
  # the same utility again further down: a name does not tell them apart
  ways env-xargs-env 'env xargs -n1 env /bin/echo'
  ways nice-xargs-nice 'nice xargs -n1 nice /bin/echo'
  ways nohup-xargs-nohup 'nohup xargs -n1 nohup /bin/echo'
  ways xargs-xargs 'xargs -n1 xargs -n1 /bin/echo'
  ways xargs-nice-nice 'xargs -n1 nice nice /bin/echo'
  ways xargs-env-own 'xargs -n1 env echo'
  ways xargs-env-S "xargs -n1 env -S 'nice -n 1' /bin/echo"
  ways xargs-sh-exec "xargs -n1 sh -c 'exec env /bin/echo \$0'"
  ways xargs-time "xargs -n1 sh -c 'command time -p env /bin/echo \$0 2> /dev/null'"
  ways timeout-xargs 'timeout 9 xargs -n1 env /bin/echo'
  sh=dsh; why=; lines 'a b ' 'run { xargs -n1 env echo }'; lines 'a b ' 'run { xargs -n1 nice echo < in }'; told xargs-env
done
# (a shell that a signal ends is the command's end: time tells its times)
e time-signal 'real
user
sys
143
143' "exec 3>&1; { command time -p sh -c 'kill -TERM \$\$' 2>&1 >&3; echo \$?; } | sed 's/ .*//'; exit 143"

# ---- an exec that the kernel ends half-way (too little address space): it is over, for the shell too, or it fails; it does
# not wait for ever
for s in 'ulimit -v 100; exec /bin/sh -c :' 'shopt -s execfail; ulimit -v 100; exec /bin/sh -c :; exit 126' \
  'shopt -s execfail; ulimit -d 4; ulimit -v 4000; exec /bin/sh -c :; exit 126'; do
  (timeout -s KILL 20 "$D" --dialect bash -c "$s"; exit $?) > /dev/null 2>&1; st=$?
  if [ $st != 137 ] && [ $st != 124 ]; then echo "ok exec-ends"; else echo "BAD exec-ends: $s: status $st"; bad=1; fi
done
exit $bad
