# SPDX-License-Identifier: MIT
import pickle
from http.cookies import SimpleCookie, Morsel

m = Morsel()
m.set("x", "abc", '"abc"')
m["path"] = "/"
c = SimpleCookie()
c["x"] = m
print(c["x"] is m)
for protocol in (2, 5):
    other = pickle.loads(pickle.dumps(c, protocol))
    print(other["x"].value, other["x"].coded_value, other["x"]["path"])
