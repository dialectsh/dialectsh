# SPDX-License-Identifier: MIT
import dbm, dbm.dumb, tempfile
with tempfile.TemporaryDirectory() as d:
    name = d + "/store"
    with dbm.dumb.open(name, "n") as f:
        f["α"] = "value"
        f[b"\xff\n"] = b"\x00"
        f.sync()
    print(dbm.whichdb(name))
    with dbm.open(name) as f:
        print(len(f), f["α"], f[b"\xff\n"], "α" in f)
        try:
            f["x"] = b""
        except OSError:
            print("readonly")
