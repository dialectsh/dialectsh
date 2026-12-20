# SPDX-License-Identifier: MIT
from datetime import datetime
import warnings
with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter("always")
    datetime.strptime("10-12", "%m-%d")
    datetime.strptime("10-12-24", "%m-%d-%y")
    print([x.category.__name__ for x in seen])
