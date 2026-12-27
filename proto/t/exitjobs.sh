#!/bin/sh
# SPDX-License-Identifier: MIT
# t/exitjobs.sh [BINARY [leave|wait]]: what a sh or bash script that ends does with its & jobs (lib/rt/exitjobs.lua).
# Both values are asked for with DIALECTSH_EXIT_JOBS, so any build runs every case; the second argument also checks the
# value the binary was built with (DSH_EXIT_JOBS=... ./build.sh). A job here (hold) lives until the file go is made: a
# shell that must not wait for it returns while there is none, one that must wait is still there until there is.
# And the traps of a script that set -e ends, jobs that a signal to their group ends, and where a trap prints that comes
# due during a command with redirections.
D=$(realpath "${1:-$(dirname "$0")/../build/dsh}")
built=${2:-}
here=$(cd "$(dirname "$0")" && pwd)
. "$here/signals.sh"
T=$(mktemp -d) || exit 1
cd "$T" || exit 1
mkdir bin
for n in sh bash zsh make; do ln -s "$D" "bin/$n"; done
cat > hold <<'H'
#!/bin/sh
: > started
i=0
while [ ! -e go ] && [ $i -lt 600 ]; do sleep 0.05; i=$((i + 1)); done
echo job >> log
H
chmod +x hold
bad=0
ok() { echo "ok $1"; }
no() { echo "BAD $1: $2"; bad=1; }
fresh() { rm -f go started ended log out in; }
# until CONDITION...: waits for it, 20 seconds at most
until_() { k=0; until "$@"; do k=$((k + 1)); [ $k -lt 400 ] || return 1; sleep 0.05; done; }
jobdone() { : > go; until_ [ -s log ]; }

# returns NAME VALUE WANT SHELL ARG...: the shell ends with status WANT while its job is held
returns() {
  n=$1 v=$2 want=$3 s=$4
  shift 4
  fresh
  DIALECTSH_EXIT_JOBS=$v timeout 15 "$T/bin/$s" "$@" > out 2>&1 < /dev/null
  st=$?
  if [ $st != "$want" ]; then no "$s $n ($v)" "status $st, not $want: $(cat out)"; else ok "$s $n ($v)"; fi
  until_ [ -e started ] || no "$s $n ($v)" "the job never started"
  # (not for a job the script killed)
  case $n in *kill*) ;; *) jobdone || no "$s $n ($v)" "the job was lost" ;; esac
}
# waits NAME WANT SHELL ARG...: with wait the shell is there until its job ends, then ends with WANT; the script makes
# ended as its last act (or in its EXIT trap)
waits() {
  n=$1 want=$2 s=$3
  shift 3
  fresh
  DIALECTSH_EXIT_JOBS=wait timeout 30 "$T/bin/$s" "$@" > out 2>&1 < /dev/null &
  p=$!
  until_ [ -e ended ] && until_ [ -e started ] || no "$s $n" "never came to its end: $(cat out)"
  sleep 0.2
  kill -0 $p 2>/dev/null || no "$s $n" "did not wait"
  : > go
  wait $p
  st=$?
  if [ $st != "$want" ] || [ ! -s log ]; then no "$s $n" "status $st, not $want; log: $(cat log)"; else ok "$s $n"; fi
}

for s in sh bash; do
  returns end leave 0 $s -c './hold &'
  returns exit leave 3 $s -c './hold & exit 3'
  returns function-job leave 3 $s -c 'f() { ./hold; :; }; f > /dev/null 2>&1 & exit 3'
  waits end 0 $s -c './hold & : > ended'
  waits exit 3 $s -c './hold & : > ended; exit 3'
  waits in-function 3 $s -c 'f() { ./hold & }; f; : > ended; exit 3'
  waits set-e 1 $s -c 'set -e; ./hold & : > ended; false; exit 3'
  echo './hold & : > ended; exit 4' > in.sh
  waits file 4 $s in.sh
  # the EXIT trap runs before the wait: it may kill the jobs, and what it prints comes first
  waits trap-first 3 $s -c 'trap ": > ended" EXIT; ./hold & exit 3'
  waits trap-starts-a-job 3 $s -c 'trap "./hold & : > ended" EXIT; exit 3'
  returns trap-kills wait 3 $s -c './hold & trap "kill $!" EXIT; while [ ! -e started ]; do sleep 0.02; done; exit 3'
  # not waited for: jobs that left the shell, and stopped ones
  returns nohup wait 3 $s -c 'nohup ./hold > /dev/null 2>&1 & exit 3'
  returns nohup-in-list wait 3 $s -c 'cd . && X=1 nohup ./hold > /dev/null 2>&1 & exit 3'
  returns nohup-in-group wait 3 $s -c '(cd .; nohup ./hold "a;b") > /dev/null 2>&1 & exit 3'
  returns nohup-by-name wait 3 $s -c 'c=nohup; $c ./hold > /dev/null 2>&1 & exit 3'
  returns setsid wait 3 $s -c 'setsid ./hold > /dev/null 2>&1 & exit 3'
  returns setsid-in-list wait 3 $s -c 'cd . && setsid ./hold > /dev/null 2>&1 & exit 3'
  returns disown wait 3 $s -c './hold & disown; exit 3'
  returns disown-pid wait 3 $s -c './hold & disown $!; exit 3'
  returns disown-h wait 3 $s -c './hold & disown -h; exit 3'
  returns subshell wait 3 $s -c '(./hold &); exit 3'
  waits nohup-as-argument 3 $s -c '{ : nohup; ./hold nohup; :; } & : > ended; exit 3'
  fresh
  DIALECTSH_EXIT_JOBS=wait timeout 15 "bin/$s" -c './hold & echo $! > in
    while [ ! -e started ]; do sleep 0.02; done; kill -STOP $!; exit 3'
  st=$?
  # (the system ends a stopped job once its group has lost its shell: SIGHUP, then SIGCONT)
  if [ $st = 3 ]; then ok "$s stopped"; else no "$s stopped" "status $st"; fi
  kill -CONT "$(cat in)" 2>/dev/null
  # only the shell itself waits, not its parts, nor a shell it starts
  returns substitution wait 3 $s -c 'x=$(./hold > /dev/null 2>&1 &); exit 3'
  returns stage wait 3 $s -c '{ ./hold > /dev/null 2>&1 & } | cat; exit 3'
  returns inner-sh wait 3 $s -c 'sh -c "./hold > /dev/null 2>&1 &"; exit 3'
  returns inner-job wait 3 $s -c 'sh -c "./hold & :" & exit 3'
  returns inner-bash-job wait 3 $s -c 'bash -c "./hold & :" & exit 3'
  returns inner-script-job wait 3 $s -c 'printf "#!/bin/sh\n./hold & :\n" > in; chmod +x in; ./in & exit 3'
  returns xargs wait 3 $s -c 'echo a | xargs sh -c "./hold > /dev/null 2>&1 &"; exit 3'
  returns exec wait 0 $s -c './hold & exec true'
  waits exec-sh 5 $s -c 'exec sh -c "./hold & : > ended; exit 5"'
  returns interactive wait 3 $s -ic './hold & exit 3'
  # the way out for a caller, and for a script
  returns assigned wait 3 $s -c 'DIALECTSH_EXIT_JOBS=leave; ./hold & exit 3'
  # a job that waits for the shell's end of a pipe: the shell lets go of it
  fresh
  DIALECTSH_EXIT_JOBS=wait timeout 15 "bin/$s" -c 'rm -f p; mkfifo p; cat < p > log & exec > p; echo line; exit 3'
  st=$?
  if [ "$st $(cat log)" = "3 line" ]; then ok "$s fifo-logger"; else no "$s fifo-logger" "$st $(cat log)"; fi

  # a signal while it waits ends the shell as ever; the job goes on. (kill -l N: whether INT is ignored in this run)
  for sig in "INT 130" "TERM 143" "HUP 129"; do
    want=${sig#* } sig=${sig% *}
    if [ $sig = INT ] && [ $((0x$(sed -n 's/^SigIgn:[^0-9a-f]*//p' /proc/$$/status) & 2)) != 0 ]; then
      echo "skip $s signal-INT: SIGINT is ignored here"
      continue
    fi
    returns "signal-$sig" wait "$want" $s -c './hold & trap ": > ended" EXIT
      (while [ ! -e ended ]; do sleep 0.02; done; sleep 0.1; kill -'$sig' $$) & exit 3'
    [ -e ended ] || no "$s signal-$sig" "no EXIT trap"
  done
  # a trapped one runs its trap each time, and the wait goes on; exit in the trap ends it
  fresh
  DIALECTSH_EXIT_JOBS=wait timeout 15 "bin/$s" -c 'n=0; trap "n=\$((n + 1)); echo \$n > n\$n" TERM; ./hold &
    (while [ ! -e started ]; do sleep 0.02; done; kill $$; while [ ! -e n1 ]; do sleep 0.02; done
     kill $$; while [ ! -e n2 ]; do sleep 0.02; done; : > go) & exit 3'
  st=$?
  if [ $st = 3 ] && [ -e n2 ] && [ -s log ]; then ok "$s trapped-twice"; else no "$s trapped-twice" "status $st"; fi
  rm -f n1 n2
  returns trap-exit wait 9 $s -c 'trap "exit 9" TERM; ./hold & (sleep 0.1; kill $$) & exit 3'
  # 200 jobs
  fresh
  DIALECTSH_EXIT_JOBS=wait timeout 30 "bin/$s" -c 'i=0; while [ $i -lt 200 ]; do
    (sleep 0.1; echo x >> log) & i=$((i + 1)); done; exit 3'
  st=$?
  if [ "$st $(wc -l < log)" = "3 200" ]; then ok "$s many"; else no "$s many" "$st $(wc -l < log)"; fi
done

fresh
: > started
DIALECTSH_EXIT_JOBS=wait timeout 15 bin/bash -c 'coproc cat; exit 3'
st=$?
if [ $st = 3 ]; then ok "bash coproc"; else no "bash coproc" "status $st"; fi
returns not-changed wait 3 zsh -c './hold & exit 3'
printf 'a:\n\t@./hold > /dev/null 2>&1 & :\n\t@sh -c "./hold > /dev/null 2>&1 &"\n' > mk
returns recipe wait 0 make -f mk

# ---- set -e ends the shell while the trap of a signal waits (for the substitution or the subshell the signal came in):
# that trap runs, exit in it gives the status, and the EXIT trap cleans up after it
mkdir trapped tmpdir
echo 'x=$(kill -s SIG $$; exit 3); echo on' > trapped/src
# e NAME SCRIPT [END]: SIG stands for the signal, END for how its trap ends the shell (exit)
e() {
  [ "$s $1" != "sh read" ] || return 0
  for n in 0 1; do
    got=
    for g in INT TERM; do
      sed "s/SIG/$g/g" trapped/src > trapped/$g
      c=$(printf '%s\n' "$2" | sed "s/SIG/$g/g")
      got="$got$g $(DSH_NOUNSHARE=$n TMPDIR=$T/tmpdir timeout 60 $test_signals "bin/$s" -c "trap 'echo clean' EXIT; trap 'echo trap; ${3:-exit} 7' $g; $c" 2>&1 < /dev/null; echo $?) "
    done
    got=$(echo $got)
    if [ "$got" = "INT trap clean 7 TERM trap clean 7" ]; then ok "$s trapped-$1-$n"; else no "$s trapped-$1-$n" "$got"; fi
  done
}
for s in sh bash zsh; do
  e plain 'set -e; x=$(kill -s SIG $$; exit 3); echo on'
  # (as Ctrl-C: the shell and the command it waits for get the signal)
  e both 'set -e; x=$(/bin/sh -c "kill -s SIG $$ \$\$"); echo on'
  # (bash, and zsh in every other form; zsh itself leaves out the EXIT trap in a function: we clean up there too)
  e function 'set -e; f() { x=$(kill -s SIG $$; exit 3); echo on; }; f; echo on'
  e loop 'set -e; for i in 1 2; do x=$(kill -s SIG $$; exit 3); done; echo on'
  e sourced 'set -e; . ./trapped/SIG; echo on'
  e pipefail 'set -e -o pipefail; (kill -s SIG $$; exit 3) | cat; echo on'
  e subshell 'set -e; (kill -s SIG $$; exit 3); echo on'
  # (the signal comes while read waits)
  e read 'set -e; read x < <(kill -s SIG $$; exec /bin/sleep 0.3); echo on'
  e no-errexit 'x=$(kill -s SIG $$; exit 3); echo on'
  # (in a function return is the end of the function, which set -e makes the end of the shell)
  [ $s = zsh ] || e return 'set -e; f() { x=$(kill -s SIG $$; exit 3); }; f; echo on' return
done

# ---- a signal to the process group of a job: all of the job ends with it. A command that it ended must not let the
# shell of the job, or a part of the job that is a thread of ours (a subshell, a stage, a substitution), go on with the next
# one before the signal has reached that too. INT is not among them: which of our threads were meant cannot be told
# (spec/03). First by chance (a few in a hundred rounds): many rounds, 24 at once, so that the processors have more to
# do than they can
cat > group.sh <<'G'
# (on: to standard error, a standard output may go with its buffer)
set -m
up="/bin/sh -c 'echo > \$0; exec /bin/sleep 30' $1.up"
case $2 in
  list) { eval "$up"; echo on >&2; } & ;;
  subshell) { (eval "$up"; echo on >&2); echo on >&2; } & ;;
  stage) { { eval "$up"; echo on >&2; } | { read x; echo on >&2; }; echo on >&2; } & ;;
  subst) { x=$(eval "$up"; echo on >&2); echo on >&2; } & ;;
esac
j=$!
while [ ! -e "$1.up" ]; do sleep 0.01; done
# (the launch is over by then)
rm -f "$1.up"
# (a stop before it: the end came where the stop was announced)
kill -s STOP -- -$j; sleep 0.03; kill -s CONT -- -$j
kill -s "$3" -- -$j; wait $j; echo "end $?"
G
mkdir group
# g NAME NOUNSHARE FORM: 240 rounds, over the shells and signals
g() {
  r=0
  while [ $r -lt 240 ]; do
    case $((r % 3)) in 0) s=bash ;; 1) s=sh ;; *) s=zsh ;; esac
    case $((r / 3 % 2)) in 0) x=TERM ;; *) x=HUP ;; esac
    DSH_NOUNSHARE=$2 timeout 60 $test_signals "bin/$s" group.sh group/$r $3 $x > group/$r.out 2> group/$r.err < /dev/null &
    r=$((r + 1))
    [ $((r % 24)) != 0 ] || wait
  done
  on=$(cat group/*.out group/*.err | grep -c '^on') end=$(cat group/*.out | grep -c '^end 1[2-4]')
  if [ "$on $end" = "0 240" ]; then ok "group $1"; else no "group $1" "$on went on, $end of 240 ended by the signal"; fi
}
g list 0 list
g list-processes 1 list
g subshell 0 subshell
g stage 0 stage
g subst 0 subst
# And for certain, without load: a development build sleeps 2 s at a step on the way of the signal (DSH_TESTSLOW): before
# its handler counts it, before the handler passes it on, before the thread that hands it on does, and before the main
# thread takes any. (The older code waited 0.4 s at most.) TERM, and plain: a shell without a job of its own, where the
# signal has its default action
printf '#!/bin/sh\necho > "$1"\nexec /bin/sleep 30\n' > upsleep
chmod +x upsleep
cat > plain.sh <<'P'
set -m
case $2 in
  subshell) b='(./upsleep $u; echo on); echo on' ;;
  stage) b='{ ./upsleep $u; echo on >&2; } | { read x; echo on >&2; }; echo on' ;;
esac
u=$1.up DSH_TESTSLOW=main "$4" -c "$b" & j=$!
while [ ! -e "$1.up" ]; do sleep 0.01; done
kill -s STOP -- -$j; sleep 0.03; kill -s CONT -- -$j
kill -s "$3" -- -$j; wait $j; echo "end $?"
P
rel=$("$D" --dialect lua -c 'io.write(tostring(vp.libembedded()))' 2>&1)
slow="count pass post main"
if [ "$rel" = true ]; then
  for w in $slow plain; do echo "skip group slow-$w: a release build has no such step"; done
else
  for w in $slow; do for f in list subshell stage subst; do
    DSH_TESTSLOW=$w timeout 60 $test_signals bin/bash group.sh group/$w.$f $f TERM > group/$w.$f.log 2>&1 < /dev/null &
  done; done
  for f in subshell stage; do
    timeout 60 $test_signals bash plain.sh group/plain.$f $f TERM "$T/bin/bash" > group/plain.$f.log 2>&1 < /dev/null &
  done
  wait
  for w in $slow plain; do for f in list subshell stage subst; do
    case $w.$f in plain.list | plain.subst) continue ;; esac
    if [ "$(grep '^on\|^end' group/$w.$f.log)" = "end 143" ]; then ok "group slow-$w $f"
    else no "group slow-$w $f" "$(cat group/$w.$f.log)"; fi
  done; done
  # a command that a stage starts after the signal came, before it is posted, has it from the end of the stage, or is never
  # started: none lives on after the shell
  printf '#!/bin/sh\necho $$ > "$1"\nexec /bin/sleep 30\n' > pidsleep
  for s in bash zsh; do
    DSH_TESTSLOW=post timeout 60 $test_signals bash -c 'set -m; "$1" -c "$2" & j=$!; while [ ! -s $3 ]; do sleep 0.01; done; sleep 0.05
      kill -s TERM -- -$j; sleep 0.3; : > $4; wait $j' x "$T/bin/$s" "trap '/bin/sleep 0.3' EXIT; { until [ -e $s.go ]; do :; done
      /bin/sh pidsleep $s.late; :; } | { /bin/sh pidsleep $s.first; :; }" $s.first $s.go 2> /dev/null
    sleep 0.1
    if [ -s $s.late ] && kill -s KILL "$(cat $s.late)" 2> /dev/null; then no "group slow-post, a late command ($s)" "it lives on"
    else ok "group slow-post, a late command ($s)"; fi
  done
fi

# ---- and what was not signalled goes on: the signal is for the shell alone, whose trap passes it on to one child (the
# script that starts a container), and what the trap starts is no part of it; or it comes to the shell, and later to
# one child of a stage
# alone NAME WANT SIGNAL TEXT: TEXT makes the file up, with the process that is to have it 0.1 s later, if any
alone() {
  for s in bash sh zsh; do
    rm -f up up.new
    timeout 20 $test_signals bin/$s -c 'echo $$ > pid; '"$4" > out 2> err < /dev/null &
    p=$!
    until_ [ -s up ] || no "alone $s $1" "it never started"
    kill -s $3 "$(cat pid)"
    if [ $3 = HUP ]; then sleep 0.1; kill -s $3 "$(cat up)"; fi
    wait $p
    got="$(grep -v Hangup out | tr '\n' '|')$?"
    if [ "$got" = "$2" ]; then ok "alone $s $1"; else no "alone $s $1" "$got, not $2; $(cat err)"; fi
  done
}
job='/bin/sleep 20 & c=$!; echo 0 > up.new; mv up.new up; wait $c; echo "after $?"'
alone command 'cleanup 0|9' TERM "trap 'kill -TERM \$c; /bin/sleep 0.3; echo \"cleanup \$?\"; exit 9' TERM; $job"
alone subshell 'sub|cleanup 0|9' TERM "trap 'kill -TERM \$c; (/bin/sleep 0.3; echo sub); echo \"cleanup \$?\"; exit 9' TERM; $job"
alone pipeline 'saved|cleanup 0|9' TERM "trap 'kill -TERM \$c; { /bin/sleep 0.3; echo saved; } | cat; echo \"cleanup \$?\"; exit 9' TERM; $job"
alone subst 'cleanup 0 val|9' TERM "trap 'kill -TERM \$c; x=\$(/bin/sleep 0.3; echo val); echo \"cleanup \$? \$x\"; exit 9' TERM; $job"
alone job 'notified|notify 0|9' TERM "trap '/bin/sh -c \"sleep 0.4; echo notified\" & n=\$!; sleep 0.1; kill -TERM \$c; wait \$n; echo \"notify \$?\"; exit 9' TERM; $job"
alone stages 'got worker 129|reader-end|end 0|0' HUP 'trap "echo reload >&2" HUP
{ /bin/sh -c "echo \$\$ > up.new; mv up.new up; exec /bin/sleep 20"; echo "worker $?"; } | { while read l; do echo "got $l"; done; /bin/sleep 0.2; echo reader-end; }
echo "end $?"'

# ---- TERM to the group of a shell with a trap on EXIT: the trap runs, and no other part of the shell goes on meanwhile
# (sh runs no such trap then, as dash). exittrap NAME TEXT: 12 rounds; TEXT makes the file up
exittrap() {
  r=0 bad_=
  while [ $r -lt 12 ]; do
    rm -f up
    timeout 20 $test_signals bash -c 'set -m; "$1" -c "$2" & j=$!; while [ ! -e up ]; do sleep 0.01; done; sleep 0.03
      kill -s TERM -- -$j; wait $j; echo "$?"' x "$T/bin/bash" "$2" > out 2> err < /dev/null
    got=$(tr '\n' '|' < out)
    [ "$got" = "clean|143|" ] || bad_=$got
    r=$((r + 1))
  done
  if [ -z "$bad_" ]; then ok "EXIT trap $1"; else no "EXIT trap $1" "$bad_"; fi
}
exittrap subshell "trap '/bin/sleep 0.2; echo clean' EXIT; (./upsleep up; echo on); echo on"
exittrap stage "trap '/bin/sleep 0.2; echo clean' EXIT; { ./upsleep up; echo on; } | { read x; echo on; }; echo on"
exittrap wait "trap 'wait; echo clean' EXIT; (./upsleep up; echo on); echo on"
exittrap reads "exec 3< <(./upsleep up; echo on); trap '/bin/cat <&3; echo clean' EXIT; /bin/sleep 30; echo on"

# ---- TERM to a frontend ends it at once: it ends its commands itself and waits for them, and must have their end; so must
# what a trap on EXIT starts. (Both were held back for 2 s.) The best of three, for a busy machine
# quick COMMAND...: best is the time in ms from TERM to the end of the command, which makes the file up; its output is in
# front.log
quick() {
  r=0 best=9999
  while [ $r -lt 3 ] && [ $best -ge 1500 ]; do
    rm -f up out
    # (no timeout in the group: it would pass the signal on, a second one)
    ms=$(timeout 60 $test_signals bash -c 'set -m; "$@" > front.log 2>&1 < /dev/null & j=$!
      while [ ! -e up ]; do sleep 0.01; done; sleep 0.03
      a=$(date +%s%N); kill -s TERM -- -$j; wait $j; echo $((($(date +%s%N) - a) / 1000000))' x "$@" 2> /dev/null)
    [ "${ms:-9999}" -ge $best ] || best=$ms
    r=$((r + 1))
  done
}
printf 'out:\n\t@(echo part > out; ./upsleep up; echo on); echo on\n' > Makefile
printf 'rule r\n command = (./upsleep up; echo on); echo on\nbuild out1: r\n' > build.ninja
printf 'default:\n  @(./upsleep up; echo on); echo on\n' > justfile
printf 'sh { (./upsleep up; echo on); echo on }\nprintln("on")\n' > s.dsh
printf 'onExit { sh { (timeout 0.1 /bin/sleep 5 || echo t124) } }\nsh { (./upsleep up; echo on); echo on }\n' > exit.dsh
for n in ninja just dsh; do ln -s "$D" "bin/$n"; done
for n in make ninja just dsh; do
  case $n in dsh) quick "$T/bin/dsh" s.dsh ;; *) quick "$T/bin/$n" ;; esac
  if [ $best -lt 1500 ] && ! grep -q '^on' front.log; then ok "TERM ends $n"; else no "TERM ends $n" "$best ms; $(cat front.log)"; fi
  [ $n != make ] || if [ ! -e out ]; then ok "TERM ends make: no half-written target"; else no "TERM ends make" "out is there"; fi
done
# own NAME WANT COMMAND...: the trap's own commands, one of which ends of TERM as well
own() {
  n=$1 want=$2
  shift 2
  quick "$@"
  if [ $best -lt 1500 ] && [ "$(grep '^[tw][0-9]\|^on' front.log)" = "$want" ]; then ok "EXIT trap's own $n"
  else no "EXIT trap's own $n" "$best ms; $(cat front.log)"; fi
}
job='(./upsleep up; echo on); echo on'
own subshell t124 "$T/bin/bash" -c "trap '(timeout 0.1 /bin/sleep 5; echo t\$?)' EXIT; $job"
own subst w143 "$T/bin/bash" -c "trap 'x=\$(/bin/sleep 5 & kill \$!; wait \$!; echo w\$?); echo \$x' EXIT; $job"
own stage w143 "$T/bin/bash" -c "trap '{ /bin/sleep 5 & kill \$!; wait \$!; echo w\$?; } | cat' EXIT; $job"
own onExit t124 "$T/bin/dsh" exit.dsh

# ---- the trap on EXIT of a recipe's own shell runs to its end when a signal to the group ends make, ninja or just: what
# they pass on to the recipe then is the same event, no second signal. TERM, HUP and INT with kill, and Ctrl-C typed at a
# terminal. (Of 12 recipes one may lose it: the signal can meet the shell between two commands.) For the typed ones a
# development build passes the signal on 0.3 s late (DSH_TESTSLOW), as on a crowded machine: the recipe's command is dead
# long before its shell hears of the Ctrl-C, whose trap must not have begun by then. status: the same in a script that
# traps INT and goes on, whose subshell died of that INT. second: typed while the trap runs it does end the trap, also
# when a command of the recipe has died of INT before (a builtin after the command that died may still run: /bin/true)
if command -v python3 > /dev/null; then
  cat > recipe.py <<'P'
import fcntl, os, pty, signal as S, subprocess, sys, tempfile, termios, time
prog, how = sys.argv[1:]
up = "/bin/sh -c 'echo 1 > up; exec /bin/sleep 5'; :"
line = "trap 'echo in >> log; /bin/sleep 0.1; echo out >> log' EXIT; " + up
want, args, env = "in out", [prog], dict(os.environ)
sig = {"TERM": S.SIGTERM, "HUP": S.SIGHUP, "INT": S.SIGINT}.get(how)
if not sig and how != "second":
    env["DSH_TESTSLOW"] = "post:300"
    line = line.replace("0.1", "0.6")
if how == "status":
    want = "in out got st 130"
    args += ["-c", "trap 'echo got >> log' INT; (" + line + "); echo st $? >> log"]
if how == "second":
    want = "in"
    line = "trap 'echo in >> log; echo 1 > up; /bin/sleep 4; /bin/true; echo out >> log' EXIT; /bin/sh -c 'kill -INT $$$$'; :"
    if prog.endswith("just"): line = line.replace("$$$$", "$$")
class Run:
    def __init__(self):
        self.d = tempfile.mkdtemp(dir=".")
        for f, t in (("Makefile", "a:\n\t@"), ("justfile", "a:\n  @"), ("build.ninja", "rule r\n command = ")):
            with open(self.d + "/" + f, "w") as o: o.write(t + line + "\n" + ("build a: r\n" if f == "build.ninja" else ""))
        self.m, tty = pty.openpty()
        def pre():
            os.setsid()
            for s in (S.SIGHUP, S.SIGINT, S.SIGQUIT, S.SIGTERM): S.signal(s, S.SIG_DFL)
            if not sig: fcntl.ioctl(tty, termios.TIOCSCTTY, 0)
        i = tty if not sig else subprocess.DEVNULL
        self.p = subprocess.Popen(args, env=env, cwd=self.d, stdin=i, stdout=i, stderr=i, preexec_fn=pre, pass_fds=(tty,))
        os.close(tty)
    def end(self):
        t = time.time()
        while not os.path.exists(self.d + "/up") and time.time() - t < 20: time.sleep(0.005)
        time.sleep(0.05)
        if sig: os.killpg(self.p.pid, sig)
        else: os.write(self.m, b"\x03")
    def ran(self):
        try: self.p.wait(10)
        except subprocess.TimeoutExpired: self.p.kill(); self.p.wait(); return False
        os.close(self.m)
        try:
            with open(self.d + "/log") as f: return f.read().split() == want.split()
        except OSError: return False
n = 0
for _ in range(3):
    l = [Run() for _ in range(4)]
    for r in l: r.end()
    n += sum(r.ran() for r in l)
print(n)
P
  recipe() {
    r=$(timeout 100 python3 -I recipe.py "$T/bin/$1" $2 2>&1)
    if [ "$r" -ge 11 ] 2> /dev/null; then ok "$1's recipe, $2: its trap"; else no "$1's recipe, $2: its trap" "$r of 12"; fi
  }
  for n in make ninja just; do for w in TERM HUP INT typed second; do recipe $n $w; done; done
  recipe bash status
else echo "skip recipes: no python3"; fi
# a typed Ctrl-C that ends a subshell or a stage ends the shell too, which holds it until then: the command after it does
# not run, and a trap on INT runs before it. (The strand had left the command it was starting to the shell, which held the
# signal for that one and went on.) 16 at once. random: at any moment of a loop of commands. As in bash, one that comes as a
# command ends by itself may do nothing: it is typed again. late: once, and passed on 0.3 s later, just when a command
# starts: trap is the one that fails without fgkids' rule for what was left behind; the other two watch that the strand
# waits for it and ends. start: once, in a loop whose starts take 20 ms each: a signal that comes in such a start is the
# strand's (launchtake), or the short command ends and one of six is lost. In a loop that starts jobs and waits for them
# one is enough: the shell ignores none while it starts a job, which does
if command -v python3 > /dev/null; then
  cat > typed.py <<'P'
import os, pty, random, signal as S, subprocess, sys, tempfile, termios, fcntl, time
prog, form, when, count = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
late = when == "late"
work = "while :; do /bin/true; done"
if late: work = "e=$((${EPOCHREALTIME/./}+150000)); while [ ${EPOCHREALTIME/./} -lt $e ]; do :; done; /bin/sleep 2" # (ends by itself only where it had no signal)
text, want = {"subshell": ("echo 1 > up; (%s); echo after >> log", ""), "stage": ("echo 1 > up; { %s; } | cat; echo after >> log", ""),
              "trap": ("trap 'echo trap >> log' INT; echo 1 > up; (%s); echo after >> log", "trap after"),
              "jobs": ("echo 1 > up; (%s); echo after >> log", ""),
              "jobtrap": ("trap 'echo trap >> log; exit' INT; echo 1 > up; %s", "trap")}[form]
once = when != "random" or form[:3] == "job" # (nothing in front that may take it: one is enough)
if form[:3] == "job": work = "while :; do /bin/true & wait; done"
env = {"PATH": "/usr/bin:/bin", "HOME": "/", "TERM": "dumb"}
# (delays of a development build. launch: in each start, where most of the signals fall then; without it one in a hundred)
env["DSH_TESTSLOW"] = {"random": "launch:5", "late": "post:300", "start": "launch:20"}[when]
class Run:
    def __init__(self):
        self.d = tempfile.mkdtemp(dir=".")
        self.m, tty = pty.openpty()
        def pre():
            os.setsid()
            for s in (S.SIGHUP, S.SIGINT, S.SIGQUIT, S.SIGTERM): S.signal(s, S.SIG_DFL)
            fcntl.ioctl(tty, termios.TIOCSCTTY, 0)
        self.p = subprocess.Popen([prog, "-c", text % work], env=env, cwd=self.d, stdin=tty, stdout=tty,
                                  stderr=tty, preexec_fn=pre, pass_fds=(tty,))
        os.close(tty)
        self.t, self.end = 0, time.time() + 60
    def step(self): # over?
        if self.p.poll() is not None: return True
        if not self.t and os.path.exists(self.d + "/up"): # (each has its own clock: a slow one does not hold up the others)
            self.t = time.time() + (0.05 if late else 0.05 + random.random() * 0.1)
            self.end = time.time() + (10 if once and not late else 20)
        if time.time() > self.end: self.p.kill(); self.p.wait(); self.d = None; return True
        if self.t and time.time() >= self.t:
            os.write(self.m, b"\x03")
            self.t = time.time() + (20 if once else 0.4)
        return False
    def log(self):
        os.close(self.m)
        try:
            with open(self.d + "/log") as f: return " ".join(f.read().split())
        except OSError: return ""
        except TypeError: return "it did not end"
wrong = []
for _ in range(count):
    l = [Run() for _ in range(16)]
    left = l
    while left:
        left = [r for r in left if not r.step()]
        time.sleep(0.001)
    wrong += [x for x in (r.log() for r in l) if x != want]
if when == "start" and len(wrong) < 5: wrong = [] # (a command that ended just before the signal: 3 or 4 of 64 under load)
print("%d of %d: '%s'" % (len(wrong), 16 * count, wrong[0]) if wrong else "right")
P
  for w in random late; do
    [ $w = late ] && n=2 || n=8
    for f in subshell stage trap; do
      r=$(timeout 200 python3 -I typed.py "$T/bin/bash" $f $w $n 2>&1)
      if [ "$r" = right ]; then ok "typed, $f, $w"; else no "typed, $f, $w" "$r"; fi
    done
  done
  for f in subshell stage; do
    if [ "$rel" = true ]; then echo "skip typed, $f, start: a release build has no such step"; continue; fi
    r=$(timeout 200 python3 -I typed.py "$T/bin/bash" $f start 4 2>&1)
    if [ "$r" = right ]; then ok "typed, $f, start"; else no "typed, $f, start" "$r"; fi
  done
  for f in jobs jobtrap; do
    r=$(timeout 200 python3 -I typed.py "$T/bin/bash" $f random 6 2>&1)
    if [ "$r" = right ]; then ok "typed, $f"; else no "typed, $f" "$r"; fi
  done
  # at the prompt: such a Ctrl-C ends the subshell and no more. (It came between the start of a command, which has the
  # terminal, and the wait for it: the terminal stayed with the command, and the shell read an error: the end of its input)
  cat > prompt.py <<'P'
import os, pty, random, select, signal as S, sys, time
def one():
    pid, m = pty.fork()
    if not pid:
        for s in (S.SIGHUP, S.SIGINT, S.SIGQUIT, S.SIGTERM): S.signal(s, S.SIG_DFL)
        a = [sys.argv[1], "--norc", "--noprofile", "-i"]
        os.execve(a[0], a, {"PATH": "/usr/bin:/bin", "HOME": os.getcwd(), "HISTFILE": "/dev/null", "TERM": "dumb", "PS1": "P> "})
    seen = b""
    def until(what, t):
        nonlocal seen
        t += time.time()
        while time.time() < t and what not in seen:
            if select.select([m], [], [], 0.05)[0]:
                try: seen += os.read(m, 4096)
                except OSError: return False
        return what in seen
    if not until(b"P> ", 60): return "it did not start" # (before that a Ctrl-C ends it, as bash)
    os.write(m, b"( while :; do /bin/true; done )\n")
    time.sleep(0.2 + random.random() * 0.1)
    r = "no prompt: %r"
    for _ in range(20):
        try: os.write(m, b"\x03"); time.sleep(0.1); os.write(m, b"echo al''ive\n")
        except OSError: break
        if until(b"alive\r", 1): r = "right"; break
    if r != "right": r %= seen[-80:]
    try: os.write(m, b"exit\n")
    except OSError: pass
    until(b"never", 0.5)
    os.close(m) # (a hangup for what is left)
    os.waitpid(pid, 0)
    return r
kids = []
for i in range(12):
    r, w = os.pipe()
    if not os.fork():
        l = [x for x in (one() for _ in range(5)) if x != "right"]
        os.write(w, (l[0] if l else "").encode()); os._exit(0)
    os.close(w); kids.append(r)
bad = [x for x in (os.read(r, 4096).decode() for r in kids) if x]
print("%d of 12: %s" % (len(bad), bad[0]) if bad else "right")
P
  r=$(timeout 200 python3 -I prompt.py "$T/bin/bash" 2>&1)
  if [ "$r" = right ]; then ok "typed at the prompt"; else no "typed at the prompt" "$r"; fi
  # the terminal is with a group that is gone, while the shell waits at its prompt: it takes it back and reads on
  # (bash ends there)
  cat > gone.py <<'P'
import os, pty, select, signal as S, sys, time
HELP = """import os, signal, time
if not os.fork():
    g = os.fork()
    if not g:
        os.setpgid(0, 0); signal.signal(signal.SIGTTOU, signal.SIG_IGN); time.sleep(0.3); os.tcsetpgrp(0, os.getpgrp()); os._exit(0)
    os.waitpid(g, 0); open("gone", "w").close()
"""
with open("give.py", "w") as f: f.write(HELP)
pid, m = pty.fork()
if not pid:
    a = [sys.argv[1], "--norc", "--noprofile", "-i"]
    os.execve(a[0], a, {"PATH": "/usr/bin:/bin", "HOME": os.getcwd(), "HISTFILE": "/dev/null", "TERM": "dumb", "PS1": "P> "})
seen, end = b"", time.time() + 30
def until(what):
    global seen
    while time.time() < end and what not in seen:
        if select.select([m], [], [], 0.05)[0]:
            try: seen += os.read(m, 4096)
            except OSError: return
until(b"P> ")
os.write(m, b"python3 -I give.py\n")
until(b"\nP> ")
while time.time() < end and not os.path.exists("gone"): time.sleep(0.01)
time.sleep(0.1)
os.write(m, b"echo al''ive\n")
until(b"alive\r\n")
print("right" if b"\r\nalive\r\n" in seen else repr(seen[-120:])) # (no second prompt before it: the read itself goes on)
os.close(m)
os.kill(pid, S.SIGKILL); os.waitpid(pid, 0)
P
  r=$(timeout 60 python3 -I gone.py "$T/bin/bash" 2>&1)
  if [ "$r" = right ]; then ok "the terminal of a group that is gone"; else no "the terminal of a group that is gone" "$r"; fi
else echo "skip typed: no python3"; fi
# an interactive shell, INT at any moment, and the terminal (t/promptint.py)
if command -v python3 > /dev/null; then
  timeout 300 python3 -I "$here/promptint.py" "$T/bin" > promptint.log 2>&1 < /dev/null
  while read -r r n; do case $r in ok) ok "$n";; *) no "$n";; esac; done < promptint.log
  [ "$(grep -c '^ok\|^BAD' promptint.log)" = 10 ] || no promptint "$(tail -n 1 promptint.log)"
else echo "skip prompts: no python3"; fi
# a read that fails for any other reason says that one
r=$("$T/bin/just" -f . x 2>&1)
case $r in *"Is a directory"*) ok "a read of a directory";; *) no "a read of a directory" "$r";; esac
# a signal that is meant for a strand is taken although a command of it has died of the same one before: at its end, where
# the trap runs once, and in the trap, which it ends
for s in TERM HUP INT; do
  r=$($test_signals bin/bash -c "(trap 'echo x' EXIT; /bin/sh -c 'kill -$s \$\$'; kill -$s \$BASHPID; echo no); echo \$?" 2> /dev/null)
  case $s.$(echo $r) in "TERM.x 143" | "HUP.x 129" | "INT.x 130") ok "meant, at the end ($s)" ;; *) no "meant, at the end ($s)" "$r" ;; esac
done
for s in TERM HUP; do
  rm -f up log
  r=$(timeout 30 bin/bash -c "(trap 'echo in >> log; echo \$BASHPID > up; /bin/sleep 9; echo out >> log' EXIT; /bin/sh -c 'kill -$s \$\$'; :) |
    { until [ -s up ]; do /bin/sleep 0.02; done; /bin/sleep 0.05; kill -$s \$(cat up); }; echo \${PIPESTATUS[0]}" 2> /dev/null)
  case "$s.$r $(cat log)" in "TERM.143 in" | "HUP.129 in") ok "meant, in the trap ($s)" ;; *) no "meant, in the trap ($s)" "$r $(cat log)" ;; esac
done

# ---- what a strand still owes when its command dies of the TERM that ends the shell, whose trap on EXIT goes on for 0.5 s:
# its own traps run. (Its end was kept back until the process was gone, and with it the trap.) And what the shell's trap
# ends itself, a server by its pid file, is no command that the signal ended: its shell goes on
# owes NAME WANT GROUP SHELL SCRIPT: WANT are the words in the log, sorted; GROUP "--" sends to the group, "" to the shell,
# "up" to the shell and to the process whose pid is in the file up
owes() {
  export L="$T/owes.log"
  rm -f "$L" up
  $test_signals bash -c 'set -m; "$1" -c "$2" > /dev/null 2>&1 < /dev/null & j=$!; while [ ! -s up ]; do sleep 0.01; done; sleep 0.05
    case $3 in --) kill -s TERM -- -$j ;; up) kill -s TERM $j "$(cat up)" ;; *) kill -s TERM $j ;; esac; wait $j' x "$T/bin/$4" "$5" "$3" 2> /dev/null
  got=$(sort "$L" | tr '\n' ' ')
  if [ "$got" = "$2 " ]; then ok "owed: $1 ($4)"; else no "owed: $1 ($4)" "$got"; fi
}
# (the system's sh, not a script by its name, which our own shell would run)
server="/bin/sh -c 'echo \$\$ > up; exec /bin/sleep 30'"
last="trap '/bin/sleep 0.5; echo last >> \$L' EXIT; "
ends="trap 'kill \$(cat up); /bin/sleep 0.5; echo last >> \$L' EXIT; "
for s in bash zsh; do
  owes subshell "last next own" -- $s "$last(trap 'echo own >> \$L' EXIT; $server; echo next >> \$L)"
  owes stage "last next own" -- $s "$last{ trap 'echo own >> \$L' EXIT; $server; echo next >> \$L; } | cat"
  owes subst "last next own" -- $s "${last}x=\$(trap 'echo own >> \$L' EXIT; $server; echo next >> \$L)"
  owes "the one above" "last next own" -- $s "$last(trap 'echo own >> \$L' EXIT; ($server; echo next >> \$L))"
  owes "a trap on TERM" "last next" -- $s "$last(trap 'exit 3' TERM; $server; echo next >> \$L)"
  owes nothing last -- $s "$last($server; echo next >> \$L); echo next >> \$L"
  owes "server, subshell" "last next" "" $s "$ends($server; echo next >> \$L); echo no >> \$L"
  owes "server, stage" "last next" "" $s "$ends{ $server; echo next >> \$L; } | cat; echo no >> \$L"
  owes "server, its job" "last next" "" $s "$ends($server & wait \$!; echo next >> \$L); echo no >> \$L"
  # (the shell runs the last stage itself, and waits for the others first)
  lp=
  [ $s = zsh ] || lp='shopt -s lastpipe; '
  owes "stage, the last one here" "last next own" -- $s "$lp$last{ trap 'echo own >> \$L' EXIT; $server; echo next >> \$L; } | read x"
  owes "stage that goes on" "last next own" "" $s "$lp$last{ trap 'echo own >> \$L' EXIT; echo 1 > up; /bin/sleep 0.5; echo next >> \$L; } |
    read x"
  # (the stage in the middle has no command that the signal ended: it reads until the first one is gone. The first was
  # held for 2 s, and then went on)
  owes "nothing, a middle stage waits" last -- $s "$lp$last{ $server; echo next >> \$L; } | cat | while read x; do :; done"
done
# what is not ended with the strands of the group, when the other stage's command shows that the group had the signal:
# a strand above one that owes something (its end passed the signal on, into the middle of that one's trap); a server that
# has had the signal and is about to finish its work (it had a second one); a command that has left the group (setsid, and
# timeout's). And a job of the shell itself, ended by its pid, shows nothing
printf '#!/bin/sh\necho 1 > up\n/bin/sleep 0.4\necho saved >> $L\n' > work
chmod +x work
printf '%s\n' "trap 'echo sig >> \$L' TERM" 'echo 1 > up; i=0; while [ $i -lt 8 ]; do /bin/sleep 0.05; i=$((i + 1)); done; echo saved >> $L' > finish
beside="{ /bin/sh -c 'exec /bin/sleep 30'; :; }"
long="trap '/bin/sleep 1.5; echo last >> \$L' EXIT; "
keeps="trap '/bin/sleep 0.2; echo own >> \$L' EXIT; $server"
for s in bash zsh; do
  owes "below one that owes nothing" "last next own" -- $s "$long{ ($keeps); echo next >> \$L; } | $beside"
  owes "a subst below one" "last next own" -- $s "$long{ x=\$($keeps); echo next >> \$L; } | $beside"
  owes "a stage below one" "last next own" -- $s "$long{ { $keeps; } | cat; echo next >> \$L; } | $beside"
  owes "nothing: a server finishes" "last saved sig" -- $s "$long{ /bin/sh finish; :; } | $beside"
  owes "nothing: setsid" "last saved" -- $s "$long{ setsid ./work; :; } | $beside"
  owes "nothing: timeout" "last saved" -- $s "$long{ timeout 20 ./work; :; } | $beside"
  owes "nothing: a job of the shell" "last next" up $s "$long/bin/sleep 30 & (echo \$! > up; /bin/sleep 0.5; echo next >> \$L); :"
done
# (nor does it go on in a trap that takes longer than that)
owes "nothing, a long trap" last -- bash "trap '/bin/sleep 2.5; echo last >> \$L' EXIT; ($server; echo next >> \$L)"
# (a utility among the strands ends without a word, as its process in bash: sed told of an interrupted system call)
quick "$T/bin/bash" -c "trap '/bin/sleep 0.2' EXIT; { ./upsleep up; :; } | sed s/a/b/"
if [ $best -lt 1500 ] && [ ! -s front.log ]; then ok "a utility ends without a word"; else no "a utility ends without a word" "$best ms; $(cat front.log)"; fi
# a launch that fails or is cut short ends the strand it made and no other: not a job that the trap on EXIT starts at that
# moment, nor the job started before
r=0 n=0
while [ $r -lt 5 ]; do
  rm -f job up
  $test_signals bash -c '"$1" -c "$2" > /dev/null 2>&1 < /dev/null & j=$!; while [ ! -s up ]; do sleep 0.002; done; kill -s TERM $j; wait $j' \
    x "$T/bin/bash" "trap '(/bin/sleep 0.2; echo > job) &' EXIT; echo up > up; { /bin/sleep 1; } | { /bin/sleep 1; }" 2> /dev/null
  sleep 0.5
  [ ! -e job ] || n=$((n + 1))
  r=$((r + 1))
done
if [ $n = 5 ]; then ok "a job of the EXIT trap outlives the pipeline"; else no "a job of the EXIT trap outlives the pipeline" "$n of 5"; fi
rm -f job
(ulimit -n 64; exec timeout 20 bin/bash -c '(/bin/sleep 0.4; echo > job) & i=10; while eval "exec $i< /dev/null"; do i=$((i + 1)); done
  { echo a; } | { read x; }') > /dev/null 2>&1 < /dev/null
sleep 0.8
if [ -e job ]; then ok "a pipeline without a pipe ends no job"; else no "a pipeline without a pipe ends no job" "it did"; fi
# commands that a signal ends, while the shell runs the last stage itself: not 20 ms each
best=9999
for r in 1 2 3; do
  a=$(date +%s%N)
  timeout 60 bin/zsh -c '{ i=0; while [ $i -lt 60 ]; do for s in 9 13 15 1; do /bin/sh -c "kill -$s \$\$"; done; i=$((i + 1)); done; echo; } |
    while ! read -t 0; do :; done' > /dev/null 2>&1
  ms=$((($(date +%s%N) - a) / 1000000))
  [ $ms -ge $best ] || best=$ms
done
if [ $best -lt 1500 ]; then ok "commands killed under a busy stage"; else no "commands killed under a busy stage" "$best ms"; fi

# ---- a signal that comes at the very end of a builtin is taken there and acted on: one in 30 was lost in a busy loop.
# 400 signals, each sent once the trap has answered the one before
rm -f up
mkfifo answers
timeout 60 $test_signals bin/bash -c 'exec 7<> answers; trap "echo >&7" USR1; echo $$ > up; while :; do :; done' 2> /dev/null &
p=$!
until_ [ -s up ]
r=$(bin/bash -c 'exec 7<> answers; r=0; while [ $r -lt 400 ] && kill -s USR1 $1 && read -t 5 x <&7; do r=$((r + 1)); done; echo $r' x "$(cat up)")
kill -s KILL "$(cat up)"
wait $p 2> /dev/null
if [ $r = 400 ]; then ok "a signal at the end of a builtin"; else no "a signal at the end of a builtin" "number $r was lost"; fi

# ---- a signal that is blocked in us from the start never comes through, and one that is ignored is none: no command
# waits for it. 200 commands under each, with such signals sent to the shell first: not the 0.2 s each that a wait costs
if command -v python3 > /dev/null; then
  for w in blocked ignored both; do
    if timeout 60 python3 -I - "$T/bin/bash" $w <<'P'; then ok "commands $w"; else no "commands $w" "took 20 s or failed"; fi
import signal as S, subprocess, sys, time
sigs, how = [S.SIGTERM, S.SIGINT, S.SIGHUP, S.SIGCHLD, S.SIGTSTP], sys.argv[2]
def pre():
    if how != "ignored": S.pthread_sigmask(S.SIG_BLOCK, sigs)
    if how != "blocked":
        for s in sigs: S.signal(s, S.SIG_IGN)
t = time.time()
r = subprocess.run([sys.argv[1], "-c", "kill -TERM $$; kill -INT $$; kill -HUP $$; kill -TSTP $$; i=0; while [ $i -lt 200 ]; do "
    "/bin/true; i=$((i+1)); done; echo $i"], preexec_fn=pre, stdout=subprocess.PIPE)
sys.exit(r.stdout != b"200\n" or time.time() - t >= 20)
P
  done
else echo "skip commands: no python3"; fi

# The trap of a signal that comes while a command runs waits for the end of the whole command, its redirections undone:
# what it prints is not part of the command's file. It ran inside for the utilities that run themselves or others again
# (grep, sed, cp, hexdump; env, xargs, time, sh -c), after `command` and for a ( ). In a function, a group and eval the
# commands are the shell's own, and the trap prints into the file, once. As in bash. The one that writes ff opens it
# when the command under test does, so the signal comes while that runs
mkfifo ff
trapfile() { # NAME WANT-OUT WANT-REST COMMAND
  for s in sh bash zsh; do
    fresh
    { timeout 20 "$T/bin/$s" -c 'trap "echo TRAP" USR1; f() { grep l ff; }
      { kill -USR1 $$; sleep 0.1; echo line; } > ff &
      '"$4"'
      echo "status $?"; wait'; } > rest 2> err < /dev/null
    got="$(tr '\n' ' ' < out)|$(tr '\n' ' ' < rest)"
    if [ "$got" = "$2|$3" ]; then ok "$s trap-file $1"; else no "$s trap-file $1" "$got $(cat err)"; fi
  done
}
after="TRAP status 0 "
trapfile grep "line " "$after" 'grep "" ff > out'
trapfile grep-status "" "TRAP status 1 " 'grep zz ff > out'
trapfile sed "line line " "$after" 'sed p ff > out'
trapfile cat "line " "$after" 'cat ff > out'
trapfile command "line " "$after" 'command cat ff > out'
trapfile command-grep "line " "$after" 'command grep l ff > out'
trapfile env "line " "$after" 'env grep l ff > out'
trapfile nice "line " "$after" 'nice cat ff > out'
trapfile sh-c "line x " "$after" 'sh -c "cat ff; echo x" > out'
trapfile xargs "line " "$after" 'echo ff > lst; xargs -a lst cat > out'
trapfile hexdump "l i n e \\n " "$after" 'hexdump -v -e "/1 \"%_c \"" ff > out'
trapfile jq '"line" ' "$after" 'jq -R . ff > out'
trapfile tac "line " "$after" 'tac ff > out'
trapfile cp "'ff' -> 'cpd' " "$after" 'rm -f cpd; cp -v ff cpd > out'
trapfile subshell "line " "$after" '( grep l ff ) > out'
trapfile and "line " "$after" 'grep l ff > out && true'
trapfile read-file "line " "$after" 'x=$(cat ff); echo "$x" > out'
trapfile function "line TRAP " "status 0 " 'f > out'
trapfile group "line TRAP x " "status 0 " '{ grep l ff; echo x; } > out'
trapfile eval "line TRAP x " "status 0 " 'eval "grep l ff; echo x" > out'

# the value it was built with, and one nobody knows, which counts as none
case $built in
  leave)
    unset DIALECTSH_EXIT_JOBS
    for s in sh bash; do returns built nonsense 3 $s -c './hold & exit 3'; done ;;
  wait)
    fresh
    (unset DIALECTSH_EXIT_JOBS; exec timeout 20 bin/sh -c './hold & (sleep 0.3; : > go) & exit 3')
    if [ "$? $(cat log)" = "3 job" ]; then ok "built (wait)"; else no "built (wait)" "$(cat log)"; fi ;;
esac
# the build refuses any other value, before it does anything
if [ -f "$here/../build.sh" ]; then
  for v in "" both; do
    if e=$(DSH_EXIT_JOBS=$v sh "$here/../build.sh" 2>&1); then no "build '$v'" "accepted"
    elif [ "$e" = "build: DSH_EXIT_JOBS must be leave or wait" ]; then ok "build '$v'"
    else no "build '$v'" "$e"; fi
  done
else echo "skip build: no build.sh above t"; fi
cd / && rm -rf "$T"
exit $bad
