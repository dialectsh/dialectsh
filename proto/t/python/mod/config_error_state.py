# SPDX-License-Identifier: MIT
import configparser as c, pickle
e = c.ParsingError("input")
e.append(7, "bad")
for x in [e, c.NoSectionError("foo"), c.InterpolationMissingOptionError("k", "s", "%(x)s", "x")]:
    y = pickle.loads(pickle.dumps(x))
    print(y.args, y.message, repr(y) == repr(x))
