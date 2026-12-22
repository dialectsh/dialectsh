# SPDX-License-Identifier: MIT
import os
print(all(name in os.__all__ for name in ('walk', 'open', 'path', 'times')))
print('_Environ' in os.__all__)
