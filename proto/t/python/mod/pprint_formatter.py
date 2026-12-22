# SPDX-License-Identifier: MIT
import pprint
class Tags(pprint.PrettyPrinter):
    def format(self, obj, context, maxlevels, level):
        if isinstance(obj, str):
            return obj.upper(), False, False
        return super().format(obj, context, maxlevels, level)
print(Tags().pformat({'key': ['a', 'b']}))
print(Tags(width=10).pformat({'alpha': 'red', 'beta': 'blue'}))
print(pprint.PrettyPrinter().format([1], {}, None, 0))
