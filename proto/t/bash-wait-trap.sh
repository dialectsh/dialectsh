# SPDX-License-Identifier: MIT
# A signal interrupts a wait for one job after another was killed.
# The report must come before the trap, once, and wait can read the status.
# A known race of ours (CHANGELOG.md, "New known issues" of 0.1.2): on a busy machine the job that sends the signal can be seen
# to have ended first, and then wait gives 0 and the report is missing (6 of 96 runs, 12 at a time on 2 CPUs; 1 of 200 on
# an idle one; GNU bash never). So on a CI runner ($CI is set) the case is tried up to three times and fails there only when it always
# fails; each failed try is printed. Everywhere else the first failure counts.
set -eu
bash=${1:-build/bash}
try() {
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
    *) printf 'missing job report\n%s\n' "$result"; return 1 ;;
  esac
  rest=$(printf '%s\n' "$result" | sed '1d')
  [ "$rest" = 'trapped
interrupted=143
status=137' ] || { printf 'unexpected wait report\n%s\n' "$result"; return 1; }
}
tries=1
[ -z "${CI:-}" ] || tries=3
until try; do
  tries=$((tries - 1))
  [ "$tries" -gt 0 ] || exit 1
  echo "note: trying again, $tries left"
done
echo 'ok interrupted wait reports killed job once'
