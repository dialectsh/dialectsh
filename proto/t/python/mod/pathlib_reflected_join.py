# SPDX-License-Identifier: MIT
import pathlib
import warnings

class Segment:
    def __rtruediv__(self, path):
        return str(path) + "/file"

class Local(pathlib.PosixPath):
    pass

with warnings.catch_warnings(record=True) as events:
    warnings.simplefilter("always")
    print(Local("home", legacy=True) / Segment())
    print(events[0].category.__name__)
