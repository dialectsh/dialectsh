# SPDX-License-Identifier: MIT
import calendar, time
print(calendar.LocaleTextCalendar(locale='C').formatweekday(0, 3))
print(calendar.LocaleHTMLCalendar(locale='C').formatweekday(0))
try:
    time.strptime(1)
except TypeError:
    print('invalid')
