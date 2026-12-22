# SPDX-License-Identifier: MIT
from datetime import datetime, timezone
from io import BytesIO
from zoneinfo import ZoneInfo

def zone(rule):
    block = b"TZif3" + bytes(39)
    stream = BytesIO(2 * block + b"\n" + rule + b"\n")
    value = ZoneInfo.from_file(stream, key="example")
    print(value.key, str(value), value.tzname(None), stream.closed)
    return value

for rule in [b"<-03>3", b"EST5EDT,M3.2.0,M11.1.0", b"AEST-10AEDT,M10.1.0,M4.1.0/3"]:
    z = zone(rule)
    for month, day in [(1, 1), (3, 10), (7, 1), (11, 3)]:
        for fold in [0, 1]:
            dt = datetime(2024, month, day, 1, 30, tzinfo=z, fold=fold)
            print(dt.tzname(), dt.utcoffset(), dt.dst(), dt.astimezone(timezone.utc))
try:
    zone(b"<>0")
except ValueError:
    print("invalid")
