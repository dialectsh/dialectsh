# SPDX-License-Identifier: MIT
import calendar as c
print(c.isleap(1900), c.isleap(2000), c.leapdays(1899, 2001))
print(c.monthrange(2024, 2), c.weekday(-1, 1, 1))
print(c.month_name[12], list(c.day_name), c.month_abbr[2])
print(c.month(2024, 2), end="")
c.setfirstweekday(c.SUNDAY)
print(c.monthcalendar(2021, 2))
print(c.month(2000, 1, w=3), end="")
print(c.timegm((1969, 12, 31, 23, 59, 59)))
try:
    c.monthrange(2000, 13)
except c.IllegalMonthError as e:
    print(e)
