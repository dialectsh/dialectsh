# SPDX-License-Identifier: MIT
# What the program's own file is called; main_file.sh runs it by every kind of path.
import inspect
import os
import sys
import traceback
import warnings

base = os.environ["MAIN_FILE_BASE"]


def show(*items):
    print(*(str(item).replace(base, "D") for item in items))


def where():
    return inspect.currentframe().f_code.co_filename


names = globals()
show("file", names.get("__file__", "absent"), "argv", sys.argv, "path", repr(sys.path[0]))
show("main", names["__spec__"] and names["__spec__"].origin, names.get("__cached__", "absent") is None,
     repr(sys.modules["__main__"]) if __file__ != "<stdin>" and not __spec__ else "-")
show("code", where())
if __file__ != "<stdin>":
    show("inspect", inspect.getfile(where), inspect.getsourcefile(where), inspect.getabsfile(where))
try:
    1 / 0
except ZeroDivisionError:
    show("trace", traceback.format_exc().splitlines()[1].strip())
with warnings.catch_warnings(record=True) as caught:
    warnings.simplefilter("always")
    warnings.warn("here")
show("warning", caught[0].filename, caught[0].lineno)
os.chdir("/")
show("after chdir", os.path.exists(__file__))
