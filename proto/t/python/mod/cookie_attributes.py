# SPDX-License-Identifier: MIT
import pickle
from http.cookies import SimpleCookie

c = SimpleCookie("label=abc")
c.source = "file"
print(vars(c)["source"])
print(pickle.loads(pickle.dumps(c)).source)
