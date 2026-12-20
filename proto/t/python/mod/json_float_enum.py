# SPDX-License-Identifier: MIT
import json
from enum import Enum

class Level(float, Enum):
    LOW = 0.125
    HIGH = 2

print(json.dumps({Level.HIGH: [Level.LOW, Level.HIGH]}))
