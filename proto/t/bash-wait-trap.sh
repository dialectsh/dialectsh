# SPDX-License-Identifier: MIT
# A signal interrupts a wait for one job after another was killed.
# The report must come before the trap, once, and wait can read the status.
# The job that sends the signal ends at once, so its end and the signal are seen together: the signal goes first, as in
# GNU bash, for wait PID and for wait -n.
set -eu
bash=${1:-build/bash}
result=$(LC_ALL=C timeout -k 2 5 "$bash" -c '
  trap "echo trapped" TERM
  (sleep 0.5; kill -TERM $$) &
  sender=$!
  set -m
  /bin/sh -c "sleep 0.1; kill -KILL \$\$" &
  other=$!
  wait "$sender"
  echo interrupted=$?
  wait "$other"
  echo status=$?
' 2>&1) || :
case "$result" in
  *"Killed"*"kill -KILL"*) ;;
  *) printf 'missing job report\n%s\n' "$result"; exit 1 ;;
esac
rest=$(printf '%s\n' "$result" | sed '1d')
[ "$rest" = 'trapped
interrupted=143
status=137' ] || { printf 'unexpected wait report\n%s\n' "$result"; exit 1; }
echo 'ok interrupted wait reports killed job once'
result=$(LC_ALL=C timeout -k 2 5 "$bash" -c '
  trap "echo trapped" TERM
  (sleep 0.2; kill -TERM $$; exit 4) &
  wait -n
  echo interrupted=$?
  wait -n
  echo status=$?
' 2>&1) || :
[ "$result" = 'trapped
interrupted=143
status=4' ] || { printf 'unexpected wait -n report\n%s\n' "$result"; exit 1; }
echo 'ok interrupted wait -n leaves the job for the next one'
# with CHLD trapped too, the job's own end queues a second trap: the status is still the number of the signal that ended
# the wait, never CHLD's (145). When the CHLD trap runs is not compared: GNU bash often ends before it does
for w in 'wait $!' 'wait -n' 'wait'; do
  result=$(LC_ALL=C timeout -k 2 5 "$bash" -c '
    trap "echo trapped" TERM; trap "echo child" CHLD
    (sleep 0.2; kill -TERM $$; exit 3) &
    '"$w"'
    echo interrupted=$?
  ' 2>&1) || :
  [ "$(printf '%s\n' "$result" | grep -v '^child$')" = 'trapped
interrupted=143' ] || { printf 'unexpected report of %s with CHLD trapped\n%s\n' "$w" "$result"; exit 1; }
done
echo 'ok a CHLD trap does not change the status of an interrupted wait'
