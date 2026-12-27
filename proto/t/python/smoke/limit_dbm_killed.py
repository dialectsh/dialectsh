# SPDX-License-Identifier: MIT
# Under a file size limit whose signal ends the program in the middle of the new index: the old one is still there.
import dbm.dumb, signal, sys
if sys.argv[1] == "write":
    with dbm.dumb.open("killed", "n") as db:
        db["a"] = b"old"
    print(signal.getsignal(signal.SIGXFSZ) == signal.SIG_IGN, flush=True)
    signal.signal(signal.SIGXFSZ, signal.SIG_DFL)
    db = dbm.dumb.open("killed", "c")
    for i in range(5000):
        db["a long name of a key, for an index that is longer than the limit %d" % i] = b""
    db.close()
    print("not reached")
else:
    with dbm.dumb.open("killed", "r") as db:
        print({k: db[k] for k in db.keys()})
