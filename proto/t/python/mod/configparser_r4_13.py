# SPDX-License-Identifier: MIT
import configparser as cp
p = cp.ConfigParser()
p.read_string("[s]\nx=first\n\n  last")
print(repr(p.get("s","x")))
