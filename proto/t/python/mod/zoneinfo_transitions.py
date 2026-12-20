# SPDX-License-Identifier: MIT
from datetime import datetime, UTC
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

try:
    z=ZoneInfo("America/New_York")
    print(z, repr(z), z.key, z is ZoneInfo(z.key))
    for stamp in (1704067200, 1719792000, 1730611800, 1730615400):
        x=datetime.fromtimestamp(stamp, z)
        print(x, x.fold, x.tzname(), x.dst(), x.timestamp(), x.astimezone(UTC))
        print(x==x.astimezone(UTC), hash(x)==hash(x.replace(fold=0)))
    for f in (0,1):
        x=datetime(2024,3,10,2,30,tzinfo=z,fold=f)
        print(x,x.timestamp())
    ZoneInfo("missing/Zone")
except ZoneInfoNotFoundError as e:
    print(e)
