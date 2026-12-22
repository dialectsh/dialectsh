# SPDX-License-Identifier: MIT
import gc
import inspect
import signal
from collections import Counter

for function in (gc.get_objects, signal.getitimer, signal.setitimer, Counter.fromkeys):
    print(inspect.signature(function))
