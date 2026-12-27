# SPDX-License-Identifier: MIT
# Exercise both first-use directions, half-closes, and multiple coprocesses.
set -eu
dsh=${1:-build/dsh}
actual=$(timeout 15 "$dsh" --dialect sh -c 'awk "$1"' dsh '
BEGIN {
    cmd = "sort"
    echo = "echo ready; cat; exit 7"
    print "b" |& cmd
    echo |& getline reply
    print reply
    print "a" |& cmd
    print close(cmd, "to")
    while ((cmd |& getline value) > 0) print value
    print close(cmd)
    printf "héllo\n" |& echo
    echo |& getline
    print $0
    print close(echo, "to"), close(echo)
    single = "echo x; exit 3"
    single |& getline reply
    print reply, close(single, "from"), close(single)
    print "again" |& cmd
    close (cmd, "to")
    PROCINFO[cmd, "NONFATAL"] = 1
    print "closed" |& cmd
    print (ERRNO != "")
    cmd |& getline reply
    print reply, close(cmd)
}')
test "$actual" = 'ready
0
a
b
0
héllo
0 7
x 3 3
1
again 0' || {
    printf 'unexpected coprocess result\n%s\n' "$actual" >&2
    exit 1
}

# The child needs our reply to complete its second record. No sleep or
# timing assumptions about process startup are needed.
actual=$(timeout 15 "$dsh" --dialect sh -c 'awk "$1"' dsh '
BEGIN {
    cmd = "echo start; printf ab; read answer; echo $answer"
    cmd |& getline reply
    print reply
    PROCINFO[cmd, "READ_TIMEOUT"] = 50
    PROCINFO[cmd, "RETRY"]
    print (cmd |& getline reply), (ERRNO != ""), (PROCINFO["errno"] != 0), reply
    print "c" |& cmd
    PROCINFO[cmd, "READ_TIMEOUT"] = 3000
    print (cmd |& getline reply), reply
    print close(cmd)
    cmd = "read answer"
    PROCINFO[cmd, "READ_TIMEOUT"] = 50
    print (cmd |& getline reply), (cmd |& getline reply)
    close(cmd)
}')
test "$actual" = 'start
-2 1 1 start
1 abc
0
-1 0' || {
    printf 'unexpected timeout result\n%s\n' "$actual" >&2
    exit 1
}
echo 'ok awk coprocess exchange, close and timeout retry'

# Piped getline contributes its numeric return code to arithmetic.
# Explicitly parenthesized signed terms still concatenate.
actual=$("$dsh" --dialect sh -c 'awk "$1"' dsh '
BEGIN {
    cmd = "echo x"
    print (cmd | getline v + 2 * 4), v
    close(cmd)
    print (cmd | getline v - 2)
    close(cmd)
    print (cmd | getline v (-2))
    print (getline < "/dev/null" ".end")
}')
test "$actual" = '9 x
-1
1-2
0.end'
echo 'ok awk getline arithmetic and redirection precedence'

# ENVIRON is the environment of the commands (t/cli/gnu/awk.cases compares that with GNU awk). Names that no shell
# variable can have go through too, and a number as its text.
actual=$("$dsh" --dialect sh -c 'awk "$1"' dsh '
BEGIN {
    ENVIRON["a b"] = "v w"
    ENVIRON["1x"] = 0.1 + 0.2
    system("env | grep -E \"^(a b|1x)=\" | sort")
    ENVIRON["@dialectsh:bash-path"]
    delete ENVIRON["a b"]
    system("env | grep -E \"^(a b|1x|@.*)=\"")
}')
test "$actual" = '1x=0.3
a b=v w
1x=0.3' || {
    printf 'unexpected environment\n%s\n' "$actual" >&2
    exit 1
}
echo 'ok awk ENVIRON names and numbers for a command'

# Four awks at once in one process, each with its own values. Nothing of them stays in the shell or in awk itself (its
# time zone), and an awk of a pipeline has nothing of its neighbour's.
loop='
BEGIN {
    for (i = 0; i < 100; i++) {
        ENVIRON["V"] = ENVIRON["ONLY" n] = v = n "." i
        c = "echo $V ${ONLY1-}${ONLY2-}${ONLY3-}${ONLY4-}"
        c | getline got
        close(c)
        if (got != v " " v)
            bad++
    }
    print n, bad + 0
}'
left='BEGIN { ENVIRON["V"] = "left"; system("echo $V"); system("sleep 0.1") }'
right='{ ENVIRON["R"] = "right"; system("echo " $1 " $V $R") }'
zone='BEGIN { ENVIRON["TZ"] = "UTC-5"; system(""); print strftime("%H", 0) }'
actual=$(env -u ONLY1 -u ONLY2 -u ONLY3 -u ONLY4 -u R V=shell TZ=UTC timeout 60 "$dsh" --dialect sh -c '
for n in 1 2 3 4; do awk -v n=$n "$1" & done | sort
awk "$2" | awk "$3"
awk "$4"
echo "$V ${ONLY1-none} ${R-none}"' dsh "$loop" "$left" "$right" "$zone")
test "$actual" = '1 0
2 0
3 0
4 0
left shell right
00
shell none none' || {
    printf 'an awk changed the environment of another\n%s\n' "$actual" >&2
    exit 1
}
actual=$(DSH_TEST_LUA=1 V=shell "$dsh" --dialect lua -c '
local before = table.concat(vp.environ(), "\n")
R.exec(R.cur, {"awk", [[BEGIN { ENVIRON["LEAK"] = "x"; delete ENVIRON["V"]; system("echo $LEAK [$V]") }]]})
print(before == table.concat(vp.environ(), "\n") and "kept" or "changed")')
test "$actual" = 'x []
kept' || {
    printf "awk changed the process's environment\n%s\n" "$actual" >&2
    exit 1
}
echo 'ok awk ENVIRON of several awks, of the shell and of the process apart'

# A command that is all in a variable (gawk's iolint test): an empty one ends before it is written to.
actual=$("$dsh" --dialect sh -c 'awk "$1"' dsh '
BEGIN {
    cmd = "eval $RUN"
    for (i = 0; i < 100; i++) {
        ENVIRON["RUN"] = "echo hello"
        cmd | getline word
        ENVIRON["RUN"] = "read word; exit 3"
        print word | cmd
        bad += close(cmd) != 0
        bad += close(cmd) != 3
    }
    print word, bad + 0
}')
test "$actual" = 'hello 0' || {
    printf 'unexpected result of a command in a variable\n%s\n' "$actual" >&2
    exit 1
}
echo 'ok awk command given in ENVIRON'

# The shell of a command starts as sh -c does: its parent is awk, and without PATH it has the default, not exported.
actual=$("$dsh" --dialect sh -c 'awk "$1"; unset PATH; sh -c "echo \"\$PATH\""' dsh '
BEGIN {
    ENVIRON["PPID"] = 5
    cmd = "echo $PPID; env | grep -c ^PPID="
    cmd | getline parent
    cmd | getline exported
    print parent == PROCINFO["pid"], exported
    delete ENVIRON["PATH"]
    system("env | grep -c ^PATH=; ls -d /; echo \"$PATH\"")
}')
expected=$(printf '%s\n' "$actual" | tail -n 1)
test -n "$expected"
test "$actual" = "1 0
0
/
$expected
$expected" || {
    printf 'unexpected PPID or PATH of a command\n%s\n' "$actual" >&2
    exit 1
}
echo 'ok awk PPID and default PATH of a command'
