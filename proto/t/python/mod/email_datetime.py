# SPDX-License-Identifier: MIT
from datetime import datetime, UTC
from email.utils import format_datetime, localtime

t = datetime(2024, 1, 2, 3, 4)
print(format_datetime(t))
print(format_datetime(t.replace(tzinfo=UTC), usegmt=[1]))
print(localtime(t).tzinfo is not None)
