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
