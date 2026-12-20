# SPDX-License-Identifier: MIT
import time, warnings
print(time.mktime(time.localtime(-1)))
with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter("always")
    print(time.strptime("04/15", "%m/%d").tm_mday)
    print(seen[0].category.__name__)
try:
    time.strptime("x", "%")
except ValueError as exc:
    print(exc.__suppress_context__)
