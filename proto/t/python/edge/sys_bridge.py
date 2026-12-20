# SPDX-License-Identifier: MIT
import sys
print(sys.argv[0] == __file__, sys.modules["sys"] is sys)
print(sys.version_info[:2], sys.version_info.minor, sys.getdefaultencoding())
print(sys.exc_info())
try:
    sys.exit(7)
except SystemExit as e:
    kind, value, tb = sys.exc_info()
    print(kind is SystemExit, value is e, e.code, tb is e.__traceback__)
sys.setrecursionlimit(50)
def recurse():
    recurse()
try:
    recurse()
except RecursionError:
    print(sys.getrecursionlimit())
print(sys.stdout.write("é"))
for args in ((), (None,), (False,)):
    try:
        sys.exit(*args)
    except SystemExit as e:
        print(e.args, e.code)
