#!/bin/sh
# SPDX-License-Identifier: MIT
# t/exitjobs.sh [BINARY [leave|wait]]: what a sh or bash script that ends does with its & jobs (lib/rt/exitjobs.lua).
# Both values are asked for with DIALECTSH_EXIT_JOBS, so any build runs every case; the second argument also checks the
# value the binary was built with (DSH_EXIT_JOBS=... ./build.sh). A job here (hold) lives until the file go is made: a
# shell that must not wait for it returns while there is none, one that must wait is still there until there is.
D=$(realpath "${1:-$(dirname "$0")/../build/dsh}")
built=${2:-}
here=$(cd "$(dirname "$0")" && pwd)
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
fi
cd / && rm -rf "$T"
exit $bad
