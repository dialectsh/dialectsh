# SPDX-License-Identifier: MIT
import inspect, operator
for f in (object.__repr__, object.__eq__, operator.add, operator.neg):
    print(inspect.signature(f))
