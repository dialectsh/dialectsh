# SPDX-License-Identifier: MIT
import time as t
x = t.gmtime(0)
print(tuple(x), x.tm_year, x.tm_zone, t.strftime("%Y-%m-%d %H:%M:%S", x))
print(tuple(t.strptime("2024-02-29", "%Y-%m-%d")))
a = t.monotonic()
t.sleep(0)
print(t.monotonic() >= a, t.time_ns() > 0, t.mktime(t.localtime(123456)) == 123456)
assert repr(x).startswith("time.struct_time(tm_year=1970,")
assert t.strptime("Mar 4 2024 11:10 PM","%b %d %Y %I:%M %p").tm_hour == 23
assert t.strptime("2020-03-01 +0100","%Y-%m-%d %z").tm_gmtoff == 3600
assert t.struct_time(tuple(x)).tm_year == 1970
assert t.process_time() >= 0 and t.perf_counter() > 0
