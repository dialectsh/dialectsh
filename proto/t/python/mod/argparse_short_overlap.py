# SPDX-License-Identifier: MIT
import argparse

for enabled in (True, False):
    parser = argparse.ArgumentParser(exit_on_error=False, allow_abbrev=enabled)
    parser.add_argument("-i")
    parser.add_argument("-input")
    for args in (["-inp"], ["-ix"], ["-input", "a"], ["-i=n"]):
        try:
            print(parser.parse_args(args))
        except argparse.ArgumentError as exc:
            print(exc)
