# SPDX-License-Identifier: MIT
# the CHLD trap runs once for each child bash would have had; ${#s}, ${s:o:l}, case changes follow the script's
# locale; jobs in $( ) sees a job that had ended as Done
trap 'echo chld' CHLD
/bin/true
(exit 0)
x=$(echo)
echo | cat
true & wait
true & true & wait
env /bin/true
printenv HOME >/dev/null
bash -c :
f() { /bin/true; }; f
echo fn
true & sleep 0.3 & wait; echo "wait st=$?"
sleep 0.3 & true & wait $!; echo "wait st=$?"; wait
trap - CHLD
# A command run by the handler must not recursively trigger the handler.
"$BASH" -c 'trap "date +stamp >>events" CHLD; /usr/bin/true; echo done'
wc -l <events
"$BASH" -c 'trap "/usr/bin/true; echo child" CHLD; /usr/bin/true | /usr/bin/true; echo done'
s=é
LC_ALL=C.UTF-8; echo "${#s} ${s^^}"
LC_ALL=C; echo "${#s} ${s^^}"; echo "${s:0:1}" | od -An -c
unset LC_ALL
true & sleep 0.2; x=$(jobs); echo "[$x]"; jobs
# The handler and the following command see the same foreground status.
trap 'echo finished:$?' CHLD
/usr/bin/test -f missing
echo result=$?
/usr/bin/test -f missing >/dev/null
echo redirected=$?
trap 'echo trap=$? raw=${PIPESTATUS[0]}' CHLD
if ! /usr/bin/test -f release.tar; then echo missing; fi
! /usr/bin/test -d . >/dev/null
echo redirected=$? raw=${PIPESTATUS[0]}
# A background completion can be noticed before wait or as it returns.
trap 'echo trap=$?' CHLD
for i in {1..50}; do true & ! wait "$!"; done
echo waited=$? raw=${PIPESTATUS[0]}
(sleep .1; exit 7) & false
if ! wait "$!"; then echo waited=$? raw=${PIPESTATUS[0]}; fi
