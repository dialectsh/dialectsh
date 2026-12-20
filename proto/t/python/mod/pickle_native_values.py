# SPDX-License-Identifier: MIT
import pickle
from decimal import Decimal
from datetime import datetime, timezone, timedelta
for v in [Decimal('1.23'), datetime(2020, 1, 2, tzinfo=timezone(timedelta(hours=2)))]:
    print(pickle.loads(pickle.dumps(v)) == v)
