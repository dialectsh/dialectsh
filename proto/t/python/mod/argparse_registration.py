# SPDX-License-Identifier: MIT
import argparse

class Double(argparse.Action):
    def __call__(self, parser, namespace, values, option_string=None):
        setattr(namespace, self.dest, values * 2)

p = argparse.ArgumentParser()
p.register("action", "twice", Double)
p.register("type", "number", int)
a = p.add_argument("x", type="number", action="twice")
print(a.type, p.parse_args(["3"]))
p.register("type", "number", float)
print(p.parse_args(["1.5"]))
