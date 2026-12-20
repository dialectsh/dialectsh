# SPDX-License-Identifier: MIT
from string import Formatter
class Upper(Formatter):
    def convert_field(self, value, conversion):
        if conversion == "u":
            return value.upper()
        return super().convert_field(value, conversion)
    def check_unused_args(self, used, args, kwargs):
        print(len(used))
print(Upper().format("{0[key]!u:>{width}}", {"key": "x"}, width=4))
