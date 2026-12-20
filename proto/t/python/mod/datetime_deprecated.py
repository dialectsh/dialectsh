# SPDX-License-Identifier: MIT
import warnings
from datetime import datetime
with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter("always")
    print(datetime.utcnow().tzinfo, datetime.utcfromtimestamp(0))
    print([x.category.__name__ for x in seen])
