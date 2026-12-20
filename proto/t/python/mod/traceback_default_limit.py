# SPDX-License-Identifier: MIT
import sys
import traceback

def fail():
    raise RuntimeError

try:
    fail()
except RuntimeError as err:
    for sys.tracebacklimit in (1, 0, -1):
        print(len(traceback.extract_tb(err.__traceback__)))
    print(traceback.extract_tb(err.__traceback__, -1)[0].name)
