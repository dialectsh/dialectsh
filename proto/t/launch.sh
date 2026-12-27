#!/bin/sh
# SPDX-License-Identifier: MIT
# How the launch of a process can end: t/launch.sh [dsh]. A signal that ends a new process before it has taken over its
# state is a job that died of it; one that ends by itself then is a refused launch; nothing of the script ever runs
# without its state. A failed exec leaves the shell as it was, its limits too, and a limit that cannot be set refuses the
# program. t/launch.c, preloaded, makes each of these happen at its moment, not by chance. Then failed calls that
# must end in a message: a read of a substitution, a descriptor that cannot be put in place. Last, the numbers of the
# shell's own descriptors under a low limit. Without a C compiler or glibc the cases are skipped. MIT
# (a case that fails shows what its commands printed, some of them their environment: not the caller's)
[ -n "${LAUNCH_CLEAN:-}" ] || exec env -i LAUNCH_CLEAN=1 PATH="$PATH" HOME=/ TMPDIR="${TMPDIR:-/tmp}" CC="${CC:-cc}" \
  LC_ALL=C sh "$0" "$@"
H=$(cd "$(dirname "$0")" && pwd); D=${1:-$H/../build/dsh}; bad=0
# (a link keeps its name: a release binary, reached through one named dsh, is called by it in messages)
D=$(cd "$(dirname "$D")" && pwd)/${D##*/}
T=$(realpath "$(mktemp -d)") && cd "$T" || exit 1
trap 'cd /; rm -rf "$T"' 0
$CC -O1 -shared -fPIC -o launch.so "$H/launch.c" 2>/dev/null || { echo "skip no C compiler, or not glibc"; exit 0; }
LAUNCH_HIT=$T/hit; export LAUNCH_HIT D
ulimit -c 0
# c NAME FAULT WANT ARG...: dialectsh ARG... with this fault (NAME@N: the N-th time; none: no fault) prints WANT, both
# streams, and its status last; the fault was reached. $RUN goes before it, $PRE before timeout too
RUN= PRE=
c() {
  name=$1 fault=${2%@*} nth=1 want=$3 why=; case $2 in *@*) nth=${2#*@};; esac; shift 3
  rm -f hit
  # shellcheck disable=SC2086
  got=$(LAUNCH_FAULT=$fault LAUNCH_NTH=$nth LD_PRELOAD=$T/launch.so $PRE timeout 60 $RUN "$D" "$@" 2>&1 < /dev/null; echo "$?")
  got=$(printf '%s\n' "$got" | sed -e "s,$D: \(1: \)*,sh: ," -e 's,^bash: line [0-9]*: ,bash: ,')
  [ "$fault" = none ] || [ -e hit ] || why="the fault was not reached; "
  [ "$got" = "$want" ] || why="$why'$got', not '$want'"
  if [ -z "$why" ]; then echo "ok $name"; else echo "BAD $name: $why"; bad=1; fi
}
bash="--dialect bash -c" sh="--dialect sh -c"

# ---- a new process that a signal ends, or that ends by itself, before it has its state
ENDED='cannot create strand: the new process ended before it took over its state'
# (stderr: a report of the death is bash's, and depends on when the job is looked at)
job='exec 2> /dev/null; (echo job) & wait $!; echo "st $?"; echo end'
for s in 15 9 1; do
  c job-exec-$s exec:$s "st $((128 + s))
end
0" $bash "$job"
  c job-start-$s start:$s "st $((128 + s))
end
0" $sh "$job"
done
c job-later exec:15@2 "job
st 0
st 143
end
0" $bash "exec 2> /dev/null; (echo job) & wait \$!; echo \"st \$?\"; ${job#*; }"
c job-leaves leave:3 "bash: $ENDED
2" $bash '(echo job) & wait $!; echo "st $?"'
c job-leaves-0 leave:0 "sh: $ENDED
2" $sh '(echo job) & wait $!; echo "st $?"'
# (its descriptors close a moment after the shell goes on: the state sent meanwhile made a job of it, status 0, now and then)
n=0; while [ $n -lt 100 ]; do
  rm -f hit; got=$(LAUNCH_FAULT=leave:0 LD_PRELOAD=$T/launch.so timeout 60 "$D" $sh '(echo job) & wait $!; echo "st $?"' 2>&1)
  case $got in *"$ENDED") n=$((n + 1));; *) break;; esac
done
if [ $n = 100 ]; then echo "ok job-leaves-always"; else echo "BAD job-leaves-always: '$got' after $n runs"; bad=1; fi
# (raised by its own code or a sandbox: it could not become the job)
for s in 11 31; do
  c job-fault-$s exec:$s "bash: $ENDED
2" $bash '(echo job) & wait $!; echo "st $?"'
done
c job-unsent send 'bash: cannot create strand: No buffer space available
2' $bash '(echo job) & wait $!; echo "st $?"'
c job-stopped stop 'job
st 0
0' $bash '(echo job) & wait $!; echo "st $?"'
# the whole group has the signal, the shell a trap for it: the trap runs, then the script goes on, the EXIT trap last
if command -v setsid > /dev/null; then
  RUN=setsid
  for d in bash sh; do for n in 0 1; do
    export DSH_NOUNSHARE=$n
    c group-$d-$n group:15 'trap
st 143
end
exit
0' --dialect $d -c 'exec 2> /dev/null; trap "echo exit" EXIT; trap "echo trap" TERM
      (echo job) & p=$!; : ; wait $p; wait $p; echo "st $?"; echo end'
  done; done
  RUN=
else for n in bash-0 bash-1 sh-0 sh-1; do echo "skip group-$n: no setsid"; done; fi
unset DSH_NOUNSHARE
# strands as processes: every kind of them
export DSH_NOUNSHARE=1
for d in bash sh; do
  c subst-$d exec:15 'x= 143
end
0' --dialect $d -c 'x=$(echo in); echo "x=$x $?"; echo end'
  c subshell-$d exec:9 '137
end
0' --dialect $d -c 'exec 2> /dev/null; (echo in); echo $?; echo end'
  c pipe-first-$d exec:15 '0
0' --dialect $d -c '(echo in) | (cat); echo $?'
  c pipe-last-$d exec:15@2 '143
0' --dialect $d -c 'exec 2> /dev/null; (:) | (cat); echo $?'
  c pipe-leaves-$d leave:0@2 "$d: $ENDED
2" --dialect $d -c '(:) | (cat); echo $?'
done
# the policy: what it denies does not run, however the launch ends
cat > p.lua <<'L'
R.cooperative = true
R.hooks[1] = function(S, ev)
  if ev.kind == "exec" and ev.name == "rm" then return {deny = true} end
end
L
export DSH_POLICY=$T/p.lua
for f in none exec:15 start:15 leave:0 exec:31 send stop; do
  : > victim; rm -f hit
  LAUNCH_FAULT=$f LD_PRELOAD=$T/launch.so timeout 60 "$D" $sh '(rm victim) & wait $!; (rm victim); echo x | rm victim' \
    > out 2>&1 < /dev/null; st=$?
  if [ -e victim ] && [ $st != 0 ] && [ $st != 124 ] && { [ $f = none ] || [ -e hit ]; }; then echo "ok policy-$f"
  else echo "BAD policy-$f: status $st: $(ls victim hit 2>&1) $(head -c 300 out)"; bad=1; fi
done
unset DSH_POLICY DSH_NOUNSHARE

# ---- exec: a failed one leaves the shell as it was, and what is started has every limit
printf '\177ELFjunk' > junk; printf '#!/no/such/interpreter\n' > lost; chmod +x junk lost
lim='l() { while read -r a b c d r; do [ "$a $b $c" != "Max file size" ] || echo "$d ${r%% *}"; done < /proc/$$/limits; }; a=$(l)
  same() { [ "$(l)" = "$a" ] && echo same || echo "$(l), not $a"; }; shopt -s execfail; ulimit -f 100;'
KEPT="bash: exec: it failed, and the limits of ulimit are now the shell's own"
printf '#include <sys/ptrace.h>\nint main(void) { return ptrace(PTRACE_TRACEME, 0, 0, 0) != 0; }\n' > traced.c
if [ "$(id -u)" = 0 ] || [ "$(ulimit -Hf)" != unlimited ] || ! $CC -o traced traced.c || ! ./traced; then
  for n in limits limits-chld untraced changed unlimited; do
    echo "skip exec-$n: it needs a user, no file size limit and a process that can be traced"
  done
else
  c exec-limits none 'bash: ./junk: Exec format error
126 same
200
0' $bash "$lim exec ./junk; echo \$? \$(same); exec /bin/sh -c 'ulimit -Hf'"
  # (no trap hears of the child that tried)
  c exec-limits-chld none 'bash: ./junk: Exec format error
126
0' $bash "ulimit -f 100; trap 'echo chld' CHLD; shopt -s execfail; exec ./junk; echo \$?"
  # what cannot be tried, or changes after that, is told
  c exec-untraced ptrace "$KEPT
bash: ./junk: Exec format error
126 102400 102400
0" $bash "$lim exec ./junk; echo \$? \$(l)"
  c exec-changed change:/bin/sh "$KEPT
bash: /bin/sh: Text file busy
126 102400 102400
0" $bash "$lim exec /bin/sh; echo \$? \$(l)"
  # (1: RLIMIT_FSIZE; the first call is ulimit's own)
  c exec-unlimited limit:1@2 'bash: /bin/sh: Operation not permitted
126 same
0' $bash "$lim exec /bin/sh; echo \$? \$(same)"
fi
# (the program runs once, whatever the trial says or cannot say: not twice where ptrace only pretends)
if [ "$(id -u)" != 0 ] && [ "$(ulimit -Hf)" = unlimited ]; then
  c exec-pretended traceme 'ran 200
0' $bash "$lim exec /bin/sh -c 'echo ran \$(ulimit -Hf)'"
  c exec-denied-traced denied:/bin/sh 'ran 200
0' $bash "$lim exec /bin/sh -c 'echo ran \$(ulimit -Hf)'"
else for n in pretended denied-traced; do echo "skip exec-$n: it needs a user and no file size limit"; done; fi
# (a shell that ends when its exec fails tries nothing first)
rm -f hit; got=$(LAUNCH_FAULT=ptrace LD_PRELOAD=$T/launch.so "$D" $sh "ulimit -f 100; exec /bin/sh -c 'echo ran'" 2>&1)
if [ "$got" = ran ] && [ ! -e hit ]; then echo "ok exec-untried"; else echo "BAD exec-untried: '$got' $(ls hit 2>&1)"; bad=1; fi
c limit-command limit:1@2 'sh: /bin/sh: Operation not permitted
126
0' $sh 'ulimit -f 100; /bin/sh -c "echo ran"; echo $?'
c limit-utility limit:1@2 'ls: cannot set the limits it was given: Operation not permitted
126
0' $sh 'ulimit -f 100; ls junk; echo $?'
c exec-interpreter none "bash: ./lost: /no/such/interpreter: bad interpreter: No such file or directory
126
0" $bash 'shopt -s execfail; exec ./lost; echo $?'
c exec-interpreter-ends none "bash: ./lost: /no/such/interpreter: bad interpreter: No such file or directory
126" $bash 'exec ./lost; echo $?'
got=$(printf 'exec ./lost\necho "after $?"\nexit 3\n' | "$D" --dialect bash --norc -i 2> /dev/null; echo "$?")
if [ "$got" = "after 126
3" ]; then echo "ok exec-interpreter-interactive"; else echo "BAD exec-interpreter-interactive: '$got'"; bad=1; fi

# ---- signals at the start and at the end
# Both this signal and the writer in subst-read need the default even under a runner that ignores PIPE.
# (before timeout: that of Ubuntu 26.04, with PIPE ignored, gives 13 for a command that PIPE ended)
$CC -x c -o dflpipe - <<'E' || bad=1
#include <signal.h>
#include <unistd.h>
int main(int n, char **a) { signal(SIGPIPE, SIG_DFL); return n < 2 || execvp(a[1], a + 1); }
E
PRE=./dflpipe
c start-pipe pipe 141 $sh 'echo ran'
# (the trap waits for the substitution, and the command it is in ends the shell)
c trap-before-exit none 'bash: y: bad
trap
exit
127' $bash 'trap "echo exit" EXIT; trap "echo trap" TERM; x=$(kill -TERM $$)${y?bad}'
# (exit in it gives the status; bash leaves out the EXIT trap here, but not under set -e: t/exitjobs.sh)
c trap-exits none 'bash: y: bad
trap
exit
5' $bash 'trap "echo exit" EXIT; trap "echo trap; exit 5" TERM; x=$(kill -TERM $$)${y?bad}'

# ---- calls that fail
# (it asked again for ever, and grew)
LOST='command substitution: its output cannot be read: Input/output error'
(ulimit -v 4000000 2> /dev/null; c subst-read read "bash: $LOST
2" $bash 'x=$(echo a); echo "x=$x"'; exit $bad) || bad=1
PRE=
# (16 EBUSY, which passes; 24 EMFILE)
c place-again dup2:16 'in 0
0' $bash 'x=$(echo in); echo "$x $?"'
c place-refused dup2:24 'bash: descriptor 1 cannot be set: Too many open files
2' $bash 'x=$(echo in); echo "$x $?"'
c place-refused-stage dup2:24@3 'bash: descriptor 0 cannot be set: Too many open files
2' $bash 'echo in | cat | (cat); echo $?'

# ---- the shell's own descriptors under a low limit: from its middle up they have numbers a script may name
# low NAME LIMIT FIRST WANT DIALECT SCRIPT: SCRIPT, with $1 each of 6 numbers from FIRST on, prints WANT, its lines joined
low() {
  name=$1-$2 lim=$2 first=$3 want=$4 dial=$5 script=$6 k=0 why=; unset LAUNCH_FAULT
  while [ $k -lt 6 ]; do
    num=$((first + k)) k=$((k + 1))
    got=$(ulimit -n "$lim"; exec timeout 20 "$D" --dialect "$dial" -c "$script" "$dial" $num 2>&1 < /dev/null)
    got=$(printf '%s\n' "$got" | tr '\n' '|')
    [ "$got" = "$want" ] || why="$why$num: '$got', not '$want'; "
  done
  if [ -z "$why" ]; then echo "ok $name"; else echo "BAD $name: $why"; bad=1; fi
}
# what is put aside for a redirection: of a group, a function, a loop. The script's file had the shell's output afterwards,
# and status 0. To the script the number is closed until it takes it
aside='echo old >af; { eval "exec $1>>af"; echo in; } >ao; echo out; echo mine >&$1; echo $(cat ao af); eval "exec $1>&-"
g() { { eval "exec $1<af"; echo a; } >ao; echo b; }; g $1 >ap; read -r x <&$1; echo $x $(cat ao ap); eval "exec $1>&-"
echo x >af; while read -r x; do eval "exec $1>>af"; echo $x; done <af >ao; echo $(cat ao); eval "exec $1>&-"
{ { echo no >&$1; } 2>/dev/null; echo $?; } >ao; echo $(cat ao)'
# the same of a descriptor moved, the input before lastpipe, the file of ${ }, and a script that is read from a pipe
more='exec 3>af; { eval "exec $1>&3-"; echo in; } >ao; echo to >&$1; echo $(cat ao af); eval "exec $1>&-"
shopt -s lastpipe; echo old >af; exec <af
echo a | while read -r x; do eval "exec $1>>af"; echo $x; done; read -r x; echo $x; eval "exec $1>&-"
x=${ eval "exec $1>>af"; echo in; }; echo mine >&$1; echo $x $(cat af); eval "exec $1>&-"'
# the same while the redirections are still being made: a later one's word, a trap while it waits, a prefix assignment; and
# when that one fails. For a group, a function, a builtin and exec. (bash loses its own output in the second)
making='for c in "{ echo in; }" f "echo in"; do
  echo old >af; eval "$c >ao 5<\${ eval \"exec $1>>af\"; echo af; }"; echo out; echo mine >&$1; echo $(cat ao af); eval "exec $1>&-"
done; f() { echo in; }
echo old >af; { echo in; } >ao 5<${ eval "exec $1>>af"; echo nosuch; }; echo $?; echo mine >&$1; echo $(cat ao af); eval "exec $1>&-"
echo old >af; x=${ eval "exec $1>>af"; } f >ao; echo out; echo mine >&$1; echo $(cat ao af); eval "exec $1>&-"
echo old >af; (exec >ao 5<${ eval "exec $1>>af"; echo af; }; echo in; echo mine >&$1); echo $(cat ao af)'
making="f() { echo in; }; $making"
# (the reader can be gone before "go" is written: that error, under a runner that ignores PIPE, is right and not the case)
waiting='[ -p ff ] || mkfifo ff; echo old >af; trap "exec $1>>af" USR1; (sleep 0.2; kill -s USR1 $$; sleep 0.2; echo go 2>/dev/null >ff) &
{ echo in; } >ao 5<ff; echo out; wait; echo mine >&$1; echo $(cat ao af)'
m='out|in old mine|'
for l in 20 64 256 512; do
  low aside-making $l $((l / 2)) "$m$m${m}bash: line 4: nosuch: No such file or directory|1|old mine|${m}in old mine|" bash "$making"
  for s in sh bash; do low "aside-waiting-$s" $l $((l / 2)) "$m" $s "$waiting"; done
  for s in sh bash; do low "aside-$s" $l $((l / 2)) 'out|in old mine|old a b|x|1|' $s "$aside"; done
  low aside-more $l $((l / 2)) 'in to|a|old|in old mine|' bash "$more"
  low script-pipe $l $((l / 2)) 'l1|l2|0|' sh 'printf "%s\n" "exec $1>>af" "echo l1" "echo l2" | "$D" --dialect bash /dev/stdin; echo $?'
done
# a process substitution is number 63 as soon as the limit has one: it was 3, which exec 3< <( ) replaces
low substitution 64 10 '1 /dev/fd/63|' bash 'exec 3< <(echo 1); read -r x <&3; echo $x <(:)'
# with no other number free the redirection is refused, and what was put aside comes back
# If unshare(CLONE_FILES) failed, the strand count starts at 10 and moves to 19 as we fill the table.
low aside-full 20 12 'bash: line 2: 12: Too many open files|out in|' bash 'last=19; [[ -e /proc/self/fd/10 ]] && last=; echo old >af
{ for i in 10 11 13 14 15 16 17 18 $last; do eval "exec $i<af"; done; eval "exec 12<af"; echo in; } >ao
for i in 10 11 13 14 15 16 17 18 $last; do eval "exec $i<&-"; done; echo out $(cat ao)'
# the channel by which a job tells that it runs: the start of the next job closed what the script had there
for l in 24 64; do
  low start-channel $l $((l / 2 - 1)) '1|' sh 'echo 1 >af; { sleep 0.2; :; } & eval "exec $1<af"
sleep 0.4; { :; } & wait; read -r x <&$1; echo $x'
done
exit $bad
