# SPDX-License-Identifier: MIT
import time
print(time.get_clock_info('time').adjustable, time.get_clock_info('monotonic').monotonic)
print(time.strftime('%Y %m %d %w %j', (2000,0,0,0,0,0,0,0,-1)))
try:
    time.asctime((2000,13,1,0,0,0,0,1,-1))
except ValueError:
    print('invalid')
