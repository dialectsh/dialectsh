# SPDX-License-Identifier: MIT
# A dbm.dumb file through many changes, each state read again by a new object.
import dbm.dumb, os, random, tempfile
with tempfile.TemporaryDirectory() as d:
    name, want = d + "/store", {}
    random.seed(7)
    db = dbm.dumb.open(name, "c")
    for step in range(300):
        k = b"k%d" % random.randrange(12)
        if random.random() < .25 and k in want:
            del want[k], db[k]
        else:
            want[k] = db[k] = random.choice((b"", b"x")) * random.randrange(2000) + b"%d" % step * random.randrange(2)
        if random.random() < .3:
            db.sync()
        if random.random() < .1:
            db.close()
            db = dbm.dumb.open(name, random.choice("cw"))
            if {k: db[k] for k in db.keys()} != want:
                print("changed at", step)
    db.close()
    print(sorted(os.listdir(d)))
    with dbm.dumb.open(name, "r") as db:
        print({k: db[k] for k in db.keys()} == want, len(want))
    # names that are not UTF-8, and paths
    os.mkdir(d + "/names")
    for name in (os.fsencode(d) + b"/names/\xff\xfe", d + "/names/é"):
        for k in "ab":
            with dbm.dumb.open(name, "c") as db:
                db[k] = b"1"
        with dbm.dumb.open(name, "r") as db:
            print(sorted(db.keys()))
    print(sorted(os.listdir(os.fsencode(d) + b"/names")))
