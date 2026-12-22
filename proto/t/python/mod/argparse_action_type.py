# SPDX-License-Identifier: MIT
import argparse

p = argparse.ArgumentParser(exit_on_error=False)
action = p.add_argument("-a")
action.type = int
print(p.parse_args(["-a", "007"]))
action.type = 0
try:
    p.parse_args(["-a", "2"])
except argparse.ArgumentError as exc:
    print(exc)
