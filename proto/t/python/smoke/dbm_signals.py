# SPDX-License-Identifier: MIT
# Signals whose handler only counts come all the time while a dbm.dumb file is opened, written and closed: nothing fails
# and no change is lost, also where the index is written in place. Runs in an empty directory; argv: dialectsh.
import collections, dbm.dumb, os, signal, subprocess, sys, time

ticks = 0


def tick(*_):
    global ticks
    ticks += 1


signal.signal(signal.SIGUSR1, tick)
for place in "beside", "in place":
    os.mkdir(place)
    name = place + "/db"
    want = {b"key %d" % i: b"0" for i in range(20)}
    with dbm.dumb.open(name, "n") as db:
        for k, v in want.items():
            db[k] = v
    if place == "in place":
        os.chmod(place, 0o555)
    sender = subprocess.Popen([sys.argv[1], "--dialect", "sh", "-c",
                               "i=0; while [ $i -lt 2000000 ] && kill -USR1 %d 2>/dev/null; do i=$((i+1)); done"
                               % os.getpid()])
    seen, before = collections.Counter(), ticks
    turn, stop = 0, time.time() + 2
    while turn < 40 or ticks - before < 40 or time.time() < stop:
        turn += 1
        try:
            db = dbm.dumb.open(name, "w")
            db["key 7"] = want[b"key 7"] = b"%d " % turn * 300
            db["key 8"] = want[b"key 8"] = b"%d " % turn
            db.close()
            with dbm.dumb.open(name, "r") as db:
                seen["saved" if {k: db[k] for k in db.keys()} == want else "lost"] += 1
        except OSError as e:
            seen[repr(e)] += 1
    sender.kill()
    sender.wait()
    os.chmod(place, 0o755)
    print(place, {k: n if k != "saved" else n >= 40 for k, n in seen.items()})
