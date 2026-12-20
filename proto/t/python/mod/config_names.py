# SPDX-License-Identifier: MIT
import configparser

p = configparser.ConfigParser()
p.add_section("x")
for fn, args in [(p.add_section, (2,)), (p.set, ("x", 3, "v"))]:
    try:
        fn(*args)
    except TypeError as e:
        print(e)
print(p.sections(), p.options("x"))
