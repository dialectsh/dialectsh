# SPDX-License-Identifier: MIT
from configparser import ConfigParser
p = ConfigParser({"a": 1})
v = p.values()
p["s"] = {"b": "two"}
print([s.name for s in v], list(p.keys()))
q = ConfigParser()
q.read_dict(p)
print(sorted(q["s"].values()))
