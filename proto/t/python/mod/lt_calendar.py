# SPDX-License-Identifier: MIT
import calendar as c
print(list(c.Calendar(6).itermonthdays4(2024, 2))[-1])
print(c.TextCalendar(1).formatweekheader(3))
print(c.HTMLCalendar().formatmonthname(2023, 5))
print(c.HTMLCalendar().formatyearpage(2020)[:30])
print(c.calendar(2023).splitlines()[2])
c.main(["2024", "2"])
