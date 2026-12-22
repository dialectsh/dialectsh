# SPDX-License-Identifier: MIT
import statistics
print(len(statistics.__all__), all(hasattr(statistics, name) for name in statistics.__all__))
