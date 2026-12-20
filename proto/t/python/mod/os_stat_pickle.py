# SPDX-License-Identifier: MIT
import os, pickle
st = os.stat(__file__)
print(type(st).__module__, pickle.loads(pickle.dumps(st)) == st)
s = os.stat_result(range(10), {"st_mtime_ns": 1024})
print(s.st_atime, s.st_mtime_ns, s.st_rdev)
