# SPDX-License-Identifier: MIT
import fileinput
with fileinput.hook_encoded("utf-8")(__file__, "r") as f:
    print(f.readline().strip())
