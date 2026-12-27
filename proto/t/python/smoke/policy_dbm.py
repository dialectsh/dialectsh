# SPDX-License-Identifier: MIT
# dbm.dumb under a policy that lets only .dat and .dir change (policy_dbm.lua): the index is asked about by its name.
import dbm.dumb, os


def load(name):
    with dbm.dumb.open(name, "r") as db:
        return {k: db[k] for k in db.keys()}


with dbm.dumb.open("rw", "c") as db:
    db["a"] = b"1"
with dbm.dumb.open("rw", "w") as db:
    db["a"] = b"2"
print(load("rw"), sorted(n for n in os.listdir(".") if n.startswith("rw")), flush=True)
try:
    with dbm.dumb.open("ro", "w") as db:
        db["a"] = b"2"
except PermissionError as e:
    print("PermissionError", e.filename)
print(load("ro"))
