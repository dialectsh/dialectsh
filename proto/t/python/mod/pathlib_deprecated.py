# SPDX-License-Identifier: MIT
import warnings
from pathlib import PureWindowsPath, PurePath
with warnings.catch_warnings(record=True) as caught:
    warnings.simplefilter("always")
    p = PurePath("a/b/c")
    print(p.relative_to("a", "b"), p.is_relative_to("a", "c"))
    print(p.is_reserved(), PureWindowsPath("COM1.txt").is_reserved())
    print(len(caught))
