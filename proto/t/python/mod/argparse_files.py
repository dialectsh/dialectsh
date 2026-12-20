# SPDX-License-Identifier: MIT
import argparse, tempfile, os
class Words(argparse.ArgumentParser):
    def convert_arg_line_to_args(self, line):
        return line.split()
with tempfile.TemporaryDirectory() as folder:
    name = os.path.join(folder, "args")
    with open(name, "w") as f:
        f.write("one two\nthree\n")
    for cls in (argparse.ArgumentParser, Words):
        p = cls(fromfile_prefix_chars="@")
        p.add_argument("words", nargs="+")
        print(p.parse_args(["@" + name]).words)
