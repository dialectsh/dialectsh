# SPDX-License-Identifier: MIT
import pickle
from datetime import date

v = pickle.loads(pickle.dumps(date(2024, 12, 31).isocalendar()))
print(type(v), v)
