# SPDX-License-Identifier: MIT
from datetime import date, time, datetime, timedelta, timezone, tzinfo, UTC

for cls in (date, time, datetime, timedelta):
    print(cls.min, cls.max, cls.resolution, repr(cls.min), repr(cls.max))
for n in (1, 60, 365, 366, 730120, 738886, 3652059):
    d = date.fromordinal(n)
    print(d, d.ctime(), d.toordinal(), d.weekday(), d.isoweekday(), d.isocalendar())
    print(date.fromisocalendar(*d.isocalendar()) == d)
a = timedelta(days=-2, seconds=17, milliseconds=2.345, hours=3, weeks=1)
b = timedelta(microseconds=-3)
print(a, b, repr(a), repr(b), a.total_seconds(), bool(b), bool(timedelta()))
print(a+b, a-b, -a, +a, abs(b), 2*b, b*1.5, b/2, b//2, a//b, a%b, divmod(a,b), a/b)
print(date(2000, 3, 1) + b, a + date(2024, 1, 30))
for z in (UTC, timezone(timedelta(hours=-3, minutes=-30)), timezone(timedelta(0), "GMT")):
    print(z, repr(z), z.utcoffset(None), z.dst(None), z.tzname(None), isinstance(z,tzinfo))
    x = datetime.fromtimestamp(-0.25, z)
    print(x, repr(x), x.timestamp(), x.astimezone(UTC), x.timetuple(), x.utctimetuple())
    print(x.date(), x.time(), repr(x.timetz()), x.replace(fold=1, year=2020))
    print(x == datetime.combine(x.date(), x.timetz()), x+b, x-a, x-(x+a))
    print(x == x.astimezone(UTC), x - x.astimezone(UTC), x < x+a)
print(datetime.fromtimestamp(0).timestamp(), date.fromtimestamp(0)==datetime.fromtimestamp(0).date())
print(datetime.now(UTC).tzinfo is UTC, date.today()<=datetime.today().date()<=date.today())
print(datetime.fromtimestamp(0, UTC).astimezone().timestamp())
