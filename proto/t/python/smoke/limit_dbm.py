# SPDX-License-Identifier: MIT
# Under a file size limit, with SIGXFSZ ignored: a dbm.dumb file whose new values or whose new index cannot be written
# still has its old ones (CPython can leave a cut index).
import dbm.dumb, os
name = "store"
def state():
    with dbm.dumb.open(name) as db:
        print(len(db), sorted((k, len(db[k]), db[k][:2]) for k in db.keys())[:5])
def change(what, values):
    db = dbm.dumb.open(name)
    try:
        for k, v in values.items():
            db[k] = v
        db.close()
        print(what, "written")
    except OSError as e:
        print(what, e.errno)
with dbm.dumb.open("store", "n") as db:
    for i in range(5):
        db["k%d" % i] = b"v%d" % i * 1000
state()
change("values", {"k%d" % i: b"w%d" % i * 20000 for i in range(5)})
state()
change("index", {"a long name of a key, for an index that is longer than the limit %d" % i: b"" for i in range(5000)})
state()
change("small", {"k1": b"w1" * 1000})
state()
# in a directory that takes no new file, where the index is written in place
os.makedirs("fixed", exist_ok=True)
name = "fixed/store"
with dbm.dumb.open(name, "n") as db:
    db["a"] = b"old"
os.chmod("fixed", 0o555)
change("index in place", {"a long name of a key, for an index that is longer than the limit %d" % i: b"" for i in range(5000)})
state()
change("small in place", {"b": b"new"})
state()
os.chmod("fixed", 0o755)
