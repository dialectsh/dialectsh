# SPDX-License-Identifier: MIT
import datetime as d
import io


class Birthday(d.date):
    pass


for value in (d.date(2000, 1, 1), d.datetime(2000, 1, 1), d.time(), d.timedelta(),
              d.timezone.utc, d.tzinfo(), Birthday(2000, 1, 1)):
    try:
        io.BytesIO().readlines(value)
    except TypeError as exc:
        print(exc)
