# SPDX-License-Identifier: MIT
import pickle
from decimal import Decimal
print(bool(pickle.loads(pickle.dumps(Decimal("0")))))
