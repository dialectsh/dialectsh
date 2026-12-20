# SPDX-License-Identifier: MIT
class Scope(dict):
    def keys(self):
        yield "second"
        yield "first"

print(eval("dir()", {}, Scope()))
