# SPDX-License-Identifier: MIT
import sys

print(sys.__stdin__ is sys.stdin, sys.__stdout__ is sys.stdout, sys.__stderr__ is sys.stderr)
def trace(frame, event, arg):
    return trace

saved = sys.gettrace()
sys.settrace(trace)
print(sys.gettrace() is trace)
sys.settrace(saved)
print(sys.gettrace() is saved)
