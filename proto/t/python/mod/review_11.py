# SPDX-License-Identifier: MIT
from datetime import datetime
print(datetime.strptime('2024-00-1','%Y-%W-%w'))
print(datetime.strptime('2023-00-0','%Y-%U-%w'))
