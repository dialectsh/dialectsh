# SPDX-License-Identifier: MIT
from dataclasses import make_dataclass, field
Point = make_dataclass("Point", ["x", ("y", int, field(default=0))], module="points")
print(Point(4), Point.__module__)
