# SPDX-License-Identifier: MIT
from datetime import datetime
try: print(datetime.strptime('2024-99-1','%Y-%W-%w'))
except ValueError: print('rejected')
