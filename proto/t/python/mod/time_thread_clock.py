# SPDX-License-Identifier: MIT
import time

info = time.get_clock_info("thread_time")
first = time.thread_time_ns()
print(info.monotonic, info.adjustable, isinstance(first, int))
print(time.thread_time_ns() >= first, time.thread_time() >= 0)
