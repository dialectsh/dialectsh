# SPDX-License-Identifier: MIT
from datetime import date, time, datetime, timedelta

class Day(date):
    def __new__(cls, year):
        return super().__new__(cls, year, 1, 1)

class Clock(time): pass
class Stamp(datetime): pass
class Span(timedelta): pass

for x in (Day(2020), Clock(hour=2), Stamp(2020, 3, 4, 5), Span(hours=1)):
    print(type(x).__name__, str(x), x.__reduce__()[0] is type(x))
print(type(Clock().replace(hour=3)).__name__, (Stamp(2020, 3, 4) + Span(1)).day)
print(Clock(2) == time(2), Stamp(2020, 3, 4) - datetime(2020, 3, 4))
