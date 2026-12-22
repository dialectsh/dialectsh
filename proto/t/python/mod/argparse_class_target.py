# SPDX-License-Identifier: MIT
import argparse

class Options:
    path = "inherited"

p = argparse.ArgumentParser()
p.add_argument("--path")
p.add_argument("-v", action="store_true")
p.add_argument("name")
print(p.parse_args(["item"], namespace=Options) is Options)
print(Options.name, Options.path, Options.v)
