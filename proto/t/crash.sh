#!/bin/sh
# SPDX-License-Identifier: MIT
# The crash report (core/vp_crash.c): a fault in a builtin, an in-process applet or the shell itself ends the session
# as before (the signal's status, 128+n, and its core), after one line on standard error that names what ran. The same
# signal sent by kill(2) is no crash: no line, and the script's trap or ignore still applies. Any build checks the
# second part; the first needs the test applets (DSH_TESTAPPLETS=1 ./build.sh: xcrash, xcrasht and the builtin
# xcrashb), else it is skipped. usage: t/crash.sh [dsh]
H=$(realpath "$(dirname "$0")/.."); D=$(realpath "${1:-$H/build/dsh}"); T=$(mktemp -d) || exit 1
trap 'cd /; rm -rf "$T"' EXIT
cd "$T" || exit 1
ulimit -v "${VLIMIT:-4000000}"; { ulimit -u 9000 2>/dev/null || ulimit -p 9000; }
ulimit -c 0 # no core files, nor coredump entries, for the crashes made on purpose
bad=0
# run NAME WANTSTATUS WANTERR CODE [DIALECT]: WANTERR is a grep -E pattern the stderr must match, "" for empty stderr
run() {
  # (in a subshell whose stderr is dropped: its own "Segmentation fault" line is the host shell's, not the binary's)
  # BusyBox ash writes that line where the command's stderr went: it is dropped from err, as only it can be
  st=$( ("$D" --dialect "${5:-sh}" -c "$4" > out 2> err0; echo $?) 2> /dev/null)
  grep -Ev '^(Segmentation fault|Aborted|Bus error|Floating point exception|Arithmetic exception|Illegal instruction)( \(core dumped\))?$' err0 > err
  if [ "$st" != "$2" ]; then printf 'BAD\t%s: status %s, want %s; stderr: %s\n' "$1" "$st" "$2" "$(head -c 300 err)"; bad=$((bad + 1)); return; fi
  if [ -z "$3" ] && [ -s err ]; then printf 'BAD\t%s: stderr %s\n' "$1" "$(head -c 300 err)"; bad=$((bad + 1)); return; fi
  if [ -n "$3" ] && ! grep -Eq "$3" err; then printf 'BAD\t%s: stderr %s, want /%s/\n' "$1" "$(head -c 300 err)" "$3"; bad=$((bad + 1)); return; fi
  if [ -n "$3" ] && [ "$(wc -l < err)" != 1 ]; then printf 'BAD\t%s: more than one line: %s\n' "$1" "$(head -c 300 err)"; bad=$((bad + 1)); return; fi
  printf 'ok\t%s\n' "$1"
}
# any build: a signal sent by kill is the script's to handle, as before
run kill-default 139 "" 'kill -SEGV $$; echo survived'
run kill-abrt 134 "" 'kill -ABRT $$; echo survived'
run kill-trap 0 "" 'trap "echo trapped" SEGV; kill -SEGV $$; echo survived'
[ "$(cat out)" = "trapped
survived" ] || { printf 'BAD\tkill-trap output: %s\n' "$(cat out)"; bad=$((bad + 1)); }
run kill-ignore 0 "" 'trap "" BUS FPE ILL; kill -BUS $$; kill -FPE $$; kill -ILL $$; echo survived'
run kill-reset 136 "" 'trap "echo t" FPE; trap - FPE; kill -FPE $$; echo survived'
run kill-child-ignore 0 "" 'trap "" SEGV; sh -c "kill -SEGV \$\$; echo child"'
[ "$(cat out)" = child ] || { printf 'BAD\tkill-child-ignore output: %s\n' "$(cat out)"; bad=$((bad + 1)); }
if "$D" -c 'command -v xcrasht' > /dev/null 2>&1; then
  M='; please report this bug$'
  run applet-thread 139 "^dialectsh: crash \(SIGSEGV\) in applet 'xcrasht' \(strand [0-9]+\)$M" 'xcrasht; echo survived'
  run applet-thread-pipe 139 "^dialectsh: crash \(SIGSEGV\) in applet 'xcrasht' \(strand [0-9]+\)$M" 'echo x | xcrasht | cat; echo survived'
  run applet-abort 134 "^dialectsh: crash \(SIGABRT\) in applet 'xcrasht'" 'xcrasht abort'
  run applet-bus 135 "^dialectsh: crash \(SIGBUS\) in applet 'xcrasht'" 'xcrasht bus'
  run applet-fpe 136 "^dialectsh: crash \(SIGFPE\) in applet 'xcrasht'" 'xcrasht fpe'
  run applet-ill 132 "^dialectsh: crash \(SIGILL\) in applet 'xcrasht'" 'xcrasht ill'
  # a stack overflow: the handler has a stack of its own
  run applet-stack 139 "^dialectsh: crash \(SIGSEGV\) in applet 'xcrasht'" 'xcrasht stack'
  # below that stack is a guard page: a handler that outgrows it faults, it never writes into the mapping below
  run applet-altguard 139 "^dialectsh: crash \(SIGSEGV\) in applet 'xcrasht'" 'xcrasht altguard; echo survived'
  run applet-altguard-pipe 139 "^dialectsh: crash \(SIGSEGV\) in applet 'xcrasht'" 'f() { xcrasht altguard; }; f | cat; echo survived'
  run main-altguard 139 "^dialectsh: crash \(SIGSEGV\) in the main strand$M" 'vp.xcrash("altguard"); print("survived")' lua
  # a fault is a crash even where the script ignores the signal (the kernel would end the process all the same)
  run applet-ignored 139 "^dialectsh: crash \(SIGSEGV\) in applet 'xcrasht'" 'trap "" SEGV; xcrasht'
  run applet-trapped 139 "^dialectsh: crash \(SIGSEGV\) in applet 'xcrasht'" 'trap "echo t" SEGV; xcrasht'
  # a child applet (stage child) is a process of its own: it says so too, and the shell goes on
  "$D" -c 'xcrash; echo "st=$?"' > out 2> err
  if [ "$(cat out)" = st=139 ] && grep -q "^dialectsh: crash (SIGSEGV) in applet 'xcrash' " err; then printf 'ok\tapplet-child\n'
  else printf 'BAD\tapplet-child: %s / %s\n' "$(cat out)" "$(head -c 300 err)"; bad=$((bad + 1)); fi
  run builtin-main 139 "^dialectsh: crash \(SIGSEGV\) in builtin 'xcrashb' \(the main strand\)$M" 'xcrashb; echo survived'
  run builtin-abort 134 "^dialectsh: crash \(SIGABRT\) in builtin 'xcrashb'" 'xcrashb abort'
  run builtin-subshell 139 "^dialectsh: crash \(SIGSEGV\) in builtin 'xcrashb' \(strand [0-9]+\)" 'f() { xcrashb; }; (f); echo survived'
  run builtin-bash 139 "^dialectsh: crash \(SIGSEGV\) in builtin 'xcrashb'" 'xcrashb' bash
  # after a builtin returns, its name is gone: a later fault names the strand alone
  run tag-cleared 139 "^dialectsh: crash \(SIGSEGV\) in the main strand$M" 'vp.crashtag("echo"); vp.crashtag(nil); vp.xcrash()' lua
else
  printf 'skip\tcrash cases: the test applets need a DSH_TESTAPPLETS=1 build\n'
fi
[ "$bad" = 0 ]
