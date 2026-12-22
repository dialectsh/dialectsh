# SPDX-License-Identifier: MIT
# Run with sh t/bats-signals.sh build/dsh.
set -eu
d=${1:-build/dsh}
actual=$("$d" --dialect bash -c '
  trap "echo trapped" USR1
  kill -USR1 $$ $$
  kill -0 $$ 9999999 2>/dev/null
  echo "default=$?"
  set -o posix
  kill -0 $$ 9999999 2>/dev/null
  echo "posix=$?"
')
expected='trapped
default=0
posix=1'
if [ "$actual" != "$expected" ]; then
  printf '%s\n' "$actual" >&2
  exit 1
fi

echo 'ok Bash kill with several targets'

# (the bash mode answers ps from its own table of subshells, which are threads, in place of the system's ps; as bash,
# it knows no ps where the system has none, and ours by a link shows processes only)
if ! command -v ps > /dev/null; then
  echo 'skip Bash multi-target signals from a watchdog (the system has no ps: install procps)'
  exit 0
fi

# A timeout watchdog sends TERM to the parent, substitution and command
# in one invocation. The parent must receive TERM before sleep returns.
actual=$("$d" --dialect bash -c '
  trap "echo trapped; exit 0" TERM
  (
    for attempt in {1..20}; do
      while read -r sub; do
        [[ $sub = "$BASHPID" ]] && continue
        while read -r child cmd; do
          if [[ $cmd = "sleep 5" || $cmd = *" sleep 5" ]]; then
            kill -TERM $$ "$sub" "$child"
            exit
          fi
        done < <(ps --ppid "$sub" -o pid=,args=)
      done < <(ps --ppid $$ -o pid=)
      sleep 0.05
    done
    echo "watchdog missed sleep"
  ) &
  value=$(sleep 5; :)
  wait
' 2>&1)
if [ "$actual" != trapped ]; then
  printf '%s\n' "$actual" >&2
  exit 1
fi
echo 'ok Bash multi-target signals'
